import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:portakal_flutter/portakal_flutter.dart';

import '../examples/example_case.dart';
import '../hardware/case_model.dart';
import '../hardware/sha256.dart';
import '../transport/hardware_printer_transport.dart';
import 'hardware_validation_page.dart';
import 'raw_print_lab_page.dart';

/// Generate and inspect a known raster. Only the explicit Physical Bench
/// action can reach a transport, and that bench still requires confirmation.
class CalibrationPage extends StatefulWidget {
  final HardwarePrinterTransport Function()? transportFactory;

  const CalibrationPage({super.key, this.transportFactory});

  @override
  State<CalibrationPage> createState() => _CalibrationPageState();
}

class _CalibrationPageState extends State<CalibrationPage> {
  int _dpi = 203;
  int _width = 576;
  PreviewByteProtocol _protocol = PreviewByteProtocol.escpos;
  bool _inverted = false;
  final _pitch = TextEditingController();
  final _horizontal = TextEditingController();
  final _vertical = TextEditingController();
  PrintCalibrationTarget? _target;
  Uint8List? _bytes;
  PrintPreflightReport? _report;
  PrinterProfile? _profile;
  String? _error;

  @override
  void initState() {
    super.initState();
    _generate();
  }

  @override
  void dispose() {
    _pitch.dispose();
    _horizontal.dispose();
    _vertical.dispose();
    super.dispose();
  }

  void _generate() {
    _target = null;
    _bytes = null;
    _report = null;
    _profile = null;
    _error = null;
    _horizontal.clear();
    _vertical.clear();
    try {
      final input = _pitch.text.trim();
      final pitch = input.isEmpty ? null : double.tryParse(input);
      if (input.isNotEmpty && pitch == null) {
        throw const FormatException('Enter a valid dot pitch.');
      }
      final target = createPrintCalibrationTarget(
        widthDots: _width,
        dpi: _dpi,
        dotsPerMm: pitch,
      );
      final bytes = target.compile(_protocol, tsplBitmapInverted: _inverted);
      final profile = PrinterProfile(
        name: 'Calibration target',
        vendor: 'Custom',
        language: _protocol.name,
        paperWidth: (_width / target.dotsPerMm).ceil(),
        dotsPerLine: _width,
        dpi: _dpi,
        dotsPerMm: target.dotsPerMm,
        paperHeightMm: _protocol == PreviewByteProtocol.escpos
            ? null
            : target.bitmap.height / target.dotsPerMm,
        tsplBitmapInverted: _inverted,
        features: const PrinterFeatures(),
      );
      _target = target;
      _bytes = bytes;
      _profile = profile;
      _report = preflightPrintJob(bytes,
          protocol: _protocol, printerProfile: profile);
    } catch (e) {
      _error = '$e';
    }
  }

  void _inspect() {
    final bytes = _bytes;
    if (bytes == null) return;
    Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => RawPrintLabPage(
                  initialBytes: bytes,
                  initialProtocol: ExampleProtocol.values
                      .firstWhere((p) => p.id == _protocol.name),
                  initialProfile: _profile,
                  jobName: 'calibration_${_protocol.name}_${_dpi}_$_width',
                )));
  }

  void _physical() {
    final bytes = _bytes;
    final target = _target;
    if (bytes == null || target == null || widget.transportFactory == null) {
      return;
    }
    final protocol =
        ValidationProtocol.values.firstWhere((p) => p.id == _protocol.name);
    try {
      final transport = widget.transportFactory!();
      Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => HardwareValidationPage(
                    transport: transport,
                    initialProtocol: protocol,
                    customCase: HardwareValidationCase(
                      id: 'calibration_${protocol.id}_${_dpi}_$_width',
                      title: 'Calibration target',
                      description:
                          'Use at least 40 mm tall media with the chosen printable width. '
                          'Verify all edge marks, black/white polarity, fine lines, and both '
                          'rulers (${target.rulerSpanMm.toStringAsFixed(2)} mm endpoint spacing). '
                          'Scan QR AND Code 128; both must read ${target.scanPayload}. '
                          'Record both scans and physical measurements in notes.',
                      validationKind: ValidationKind.raster,
                      requiresScanner: true,
                      expectedPayload: target.scanPayload,
                      expectedSha256: calculateSha256(bytes),
                      generator: () => Uint8List.fromList(bytes),
                    ),
                  )));
    } catch (error) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Physical transport unavailable: $error')));
    }
  }

  String? _measurement(TextEditingController c) {
    if (c.text.trim().isEmpty) return null;
    final measured = double.tryParse(c.text);
    final target = _target;
    if (measured == null || target == null) return 'Enter a valid measurement.';
    try {
      return '${target.measuredDotsPerMm(measured).toStringAsFixed(3)} dots/mm';
    } catch (_) {
      return 'Enter a positive, finite measurement.';
    }
  }

  @override
  Widget build(BuildContext context) {
    final target = _target;
    final report = _report;
    final scene = report?.preview?.scene;
    return Scaffold(
      appBar: AppBar(title: const Text('Printer calibration')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text(
            'Calibrate with real paper. This preview does not measure a printer. '
            'Use at least 40 mm high media, match the actual printable width, and '
            'configure label sensors, orientation and media on the device first.'),
        const SizedBox(height: 16),
        DropdownButtonFormField<PreviewByteProtocol>(
          key: const Key('calibration_protocol'),
          initialValue: _protocol,
          decoration: const InputDecoration(labelText: 'Protocol'),
          items: [
            for (final p in PreviewByteProtocol.values)
              DropdownMenuItem(value: p, child: Text(p.name.toUpperCase()))
          ],
          onChanged: (p) {
            if (p != null) {
              setState(() {
                _protocol = p;
                _generate();
              });
            }
          },
        ),
        DropdownButtonFormField<int>(
          initialValue: _dpi,
          decoration: const InputDecoration(labelText: 'Printhead DPI'),
          items: const [
            DropdownMenuItem(value: 203, child: Text('203 DPI')),
            DropdownMenuItem(value: 300, child: Text('300 DPI')),
          ],
          onChanged: (dpi) {
            if (dpi != null) {
              setState(() {
                _dpi = dpi;
                _generate();
              });
            }
          },
        ),
        DropdownButtonFormField<int>(
          initialValue: _width,
          decoration:
              const InputDecoration(labelText: 'Printable width (dots)'),
          items: [
            for (final width in [384, 576, 640, 864, 960, 1272])
              DropdownMenuItem(value: width, child: Text('$width dots'))
          ],
          onChanged: (width) {
            if (width != null) {
              setState(() {
                _width = width;
                _generate();
              });
            }
          },
        ),
        TextField(
          key: const Key('calibration_pitch'),
          controller: _pitch,
          decoration: const InputDecoration(
              labelText: 'Custom dots/mm (optional)',
              hintText: '7–13; blank uses 8 or 12'),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => setState(_generate),
        ),
        if (_protocol == PreviewByteProtocol.tsc)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('TSPL inverse bitmap polarity'),
            value: _inverted,
            onChanged: (value) => setState(() {
              _inverted = value;
              _generate();
            }),
          ),
        if (_error != null)
          Text(_error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
        if (target != null) ...[
          const SizedBox(height: 16),
          Text('${target.bitmap.width} × ${target.bitmap.height} dots · '
              '${_bytes!.length} bytes'),
          if (scene != null)
            SizedBox(height: 280, child: LabelPreview.scene(scene: scene)),
          const Text(
              'Check the four edge marks, inset frame, fine lines, QR and Code 128.'),
          Text('Both codes: ${target.scanPayload}; ruler endpoint centers: '
              '${target.rulerSpanMm.toStringAsFixed(2)} mm.'),
          if (report?.preview?.fidelity != PreviewFidelity.complete)
            const Text(
                'Preview is simulated; check diagnostics and actual paper.'),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
                key: const Key('calibration_inspect'),
                onPressed: _inspect,
                icon: const Icon(Icons.biotech_outlined),
                label: const Text('Inspect / export bytes')),
            OutlinedButton.icon(
                key: const Key('calibration_physical'),
                onPressed: widget.transportFactory == null ? null : _physical,
                icon: const Icon(Icons.print_outlined),
                label: const Text('Open Physical Bench')),
          ]),
          const Divider(height: 32),
          Text('Measure the paper',
              style: Theme.of(context).textTheme.titleLarge),
          for (final entry in [
            ('Horizontal', _horizontal),
            ('Vertical', _vertical)
          ]) ...[
            TextField(
                controller: entry.$2,
                decoration: InputDecoration(labelText: '${entry.$1} span (mm)'),
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => setState(() {})),
            if (_measurement(entry.$2) case final String result) Text(result),
          ],
          const Text(
              'Different horizontal and vertical pitches indicate a feed '
              'or scaling issue. Measurements are advisory only; settings are not changed.'),
        ],
      ]),
    );
  }
}
