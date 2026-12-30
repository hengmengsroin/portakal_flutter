import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:portakal_flutter/portakal_flutter.dart';

import '../print_lab/lab_file_save.dart';
import '../examples/example_case.dart';
import 'raw_print_lab_page.dart';

/// Capture library-provided raster and export exactly the previewed job.
/// Physical transport stays in the separate Hardware Bench.
class PrintableWidgetPage extends StatefulWidget {
  const PrintableWidgetPage({super.key});

  @override
  State<PrintableWidgetPage> createState() => _PrintableWidgetPageState();
}

class _PrintableWidgetPageState extends State<PrintableWidgetPage> {
  final _boundary = GlobalKey();
  String _sample = 'Invoice';
  int _width = 576;
  int _dpi = 203;
  PreviewByteProtocol _protocol = PreviewByteProtocol.escpos;
  bool _inverted = false;
  bool _busy = false;
  PrintableWidgetJob? _job;
  String? _error;

  Future<void> _capture() async {
    setState(() {
      _busy = true;
      _job = null;
      _error = null;
    });
    try {
      await WidgetsBinding.instance.endOfFrame;
      final job = await capturePrintableWidget(
        _boundary,
        widthDots: _width,
        dpi: _dpi,
      );
      if (mounted) setState(() => _job = job);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export() async {
    final job = _job;
    if (job == null) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final bytes = job.compile(_protocol, tsplBitmapInverted: _inverted);
      final saved = await saveLabFile(
        'widget_${_protocol.name}.bin',
        bytes,
        'application/octet-stream',
      );
      if (mounted && saved != null) {
        messenger.showSnackBar(
            const SnackBar(content: Text('Print bytes exported')));
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  void _invalidate(VoidCallback change) => setState(() {
        change();
        _job = null;
        _error = null;
      });

  Widget _nativeSample() => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Align(
            alignment: Alignment.centerLeft,
            child: Text('Order 123',
                style: TextStyle(color: Colors.black, fontSize: 16)),
          ),
          const SizedBox(height: 8),
          SizedBox(
              height: 96,
              child: LabelPreview(
                showMeta: false,
                borderColor: Colors.white,
                backgroundColor: Colors.white,
                label: label(const LabelConfig(
                        width: 240, height: 96, unit: Unit.dot))
                    .barcode(
                        'ORDER-123',
                        const BarcodeOptions(
                          x: 120,
                          y: 10,
                          type: '128',
                          height: 64,
                          narrow: 1,
                          alignment: 2,
                        )),
              )),
        ],
      );

  PrinterProfile _nativeProfile(PrintableWidgetJob job) => PrinterProfile(
        name: 'Synthetic comparison',
        vendor: 'Virtual',
        language: _protocol.name,
        paperWidth: (job.widthDots * 25.4 / job.dpi).ceil(),
        dotsPerLine: job.widthDots,
        dpi: job.dpi,
        tsplBitmapInverted: _inverted,
        features: const PrinterFeatures(),
      );

  NativeRenderingPlan _compareNative(
          PrintableWidgetJob job, Uint8List raster) =>
      planNativeRendering(
        rasterBytes: raster,
        profile: _nativeProfile(job),
        protocol: _protocol,
        heightDots: job.heightDots,
        inspectUnverifiedCandidate: true,
        fields: [
          const NativePrintField.text('Order 123'),
          NativePrintField.code128('ORDER-123',
              y: _protocol == PreviewByteProtocol.escpos ? 0 : 100),
        ],
      );

  void _inspectNative(PrintableWidgetJob job, Uint8List candidate) {
    Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => RawPrintLabPage(
                  initialBytes: candidate,
                  initialProfile: _nativeProfile(job),
                  initialProtocol: ExampleProtocol.values
                      .firstWhere((p) => p.id == _protocol.name),
                  jobName: 'unverified_native_sample',
                )));
  }

  @override
  Widget build(BuildContext context) {
    final job = _job;
    final raster = job?.compile(_protocol, tsplBitmapInverted: _inverted);
    final comparison =
        job != null && raster != null && _sample == 'Native comparison'
            ? _compareNative(job, raster)
            : null;
    return Scaffold(
      appBar: AppBar(title: const Text('Printable widget')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Capture a Flutter layout once at printer dot width. '
              'Inspect the same black-and-white raster used to export native commands.'),
          const SizedBox(height: 12),
          Wrap(spacing: 16, runSpacing: 8, children: [
            DropdownButton<String>(
              key: const Key('printable_widget_sample'),
              value: _sample,
              items: [
                for (final sample in [
                  'Invoice',
                  'Delivery label',
                  'Prescription',
                  'Product label',
                  'Native comparison'
                ])
                  DropdownMenuItem(value: sample, child: Text(sample)),
              ],
              onChanged:
                  _busy ? null : (value) => _invalidate(() => _sample = value!),
            ),
            DropdownButton<int>(
              value: _width,
              items: [
                for (final width in [384, 576, 640, 864])
                  DropdownMenuItem(value: width, child: Text('$width dots')),
              ],
              onChanged:
                  _busy ? null : (value) => _invalidate(() => _width = value!),
            ),
            DropdownButton<int>(
              value: _dpi,
              items: [
                for (final dpi in [203, 300])
                  DropdownMenuItem(value: dpi, child: Text('$dpi DPI')),
              ],
              onChanged:
                  _busy ? null : (value) => _invalidate(() => _dpi = value!),
            ),
          ]),
          const SizedBox(height: 12),
          Text('Source widget', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Center(
            child: RepaintBoundary(
              key: _boundary,
              child: SizedBox(
                width: 240,
                child: ColoredBox(
                  color: Colors.white,
                  child: _sample == 'Native comparison'
                      ? _nativeSample()
                      : Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_sample.toUpperCase(),
                                  style: const TextStyle(
                                      color: Colors.black,
                                      fontSize: 19,
                                      fontWeight: FontWeight.bold)),
                              const Divider(color: Colors.black),
                              Text(
                                  _sample == 'Invoice'
                                      ? 'Order #2026-001\nItem 1   2 × \$3.00\nTotal    \$6.00'
                                      : _sample == 'Delivery label'
                                          ? 'Order #2026-001\nPhnom Penh\nDeliver to customer'
                                          : _sample == 'Prescription'
                                              ? 'Example medication\nTake as prescribed'
                                              : 'Example product\nSKU-2026-001\n\$3.00',
                                  style: const TextStyle(
                                      color: Colors.black, fontSize: 14)),
                              const SizedBox(height: 8),
                              SizedBox(
                                height: 88,
                                child: LabelPreview(
                                  showMeta: false,
                                  borderColor: Colors.white,
                                  backgroundColor: Colors.white,
                                  label: _sample == 'Invoice' ||
                                          _sample == 'Delivery label'
                                      ? label(const LabelConfig(
                                              width: 100,
                                              height: 88,
                                              unit: Unit.dot))
                                          .qrcode(
                                              'ORDER-2026-001',
                                              const QRCodeOptions(
                                                  x: 18, y: 8, cellWidth: 2))
                                      : label(const LabelConfig(
                                              width: 210,
                                              height: 88,
                                              unit: Unit.dot))
                                          .barcode(
                                              'SKU12345',
                                              const BarcodeOptions(
                                                  x: 105,
                                                  y: 10,
                                                  type: '128',
                                                  height: 60,
                                                  narrow: 1,
                                                  readable: 1,
                                                  alignment: 2)),
                                ),
                              ),
                              const SizedBox(height: 10),
                              const Text('PORTAKAL · SAMPLE',
                                  style: TextStyle(
                                      color: Colors.black, fontSize: 11)),
                            ],
                          ),
                        ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('capture_printable_widget'),
            onPressed: _busy ? null : _capture,
            icon: const Icon(Icons.camera_alt_outlined),
            label: Text(_busy ? 'Capturing…' : 'Capture preview'),
          ),
          if (_error != null)
            Text(_error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (job != null) ...[
            const SizedBox(height: 16),
            Text('Actual raster · ${job.widthDots} × ${job.heightDots} dots',
                style: Theme.of(context).textTheme.titleMedium),
            const Text('Pinch to zoom. Check physical output separately.'),
            SizedBox(
                height: 280,
                child: InteractiveViewer(
                  minScale: 1,
                  maxScale: 5,
                  child: PrintableWidgetPreview(job: job),
                )),
            DropdownButton<PreviewByteProtocol>(
              value: _protocol,
              items: [
                for (final protocol in PreviewByteProtocol.values)
                  DropdownMenuItem(
                      value: protocol,
                      child: Text(protocol.name.toUpperCase())),
              ],
              onChanged: (value) => setState(() => _protocol = value!),
            ),
            if (_protocol == PreviewByteProtocol.tsc)
              SwitchListTile(
                title: const Text('TSPL inverted bitmap polarity'),
                subtitle:
                    const Text('Enable only if calibrated for your printer'),
                value: _inverted,
                onChanged: (value) => setState(() => _inverted = value),
              ),
            Text('${raster!.length} bytes · local export only'),
            if (comparison != null) ...[
              const SizedBox(height: 12),
              const Text(
                  'Native candidate (trial only; raster remains selected)',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              if (comparison.nativeCandidateBytes != null) ...[
                Text('${comparison.rasterByteCount} raster bytes vs '
                    '${comparison.nativeByteCount} native bytes'),
                const Text(
                    'Identical semantic sample, different firmware layout. '
                    'Verify actual fonts, barcode scan and feed before enabling native output.'),
                OutlinedButton(
                    key: const Key('inspect_native_candidate'),
                    onPressed: () =>
                        _inspectNative(job, comparison.nativeCandidateBytes!),
                    child: const Text('Inspect unverified native bytes')),
              ] else
                Text(
                    'Native candidate unavailable: ${comparison.decision.name}. '
                    'Try a larger dot width.'),
            ],
            OutlinedButton.icon(
              onPressed: _export,
              icon: const Icon(Icons.save_alt),
              label: const Text('Export print bytes'),
            ),
          ],
        ],
      ),
    );
  }
}
