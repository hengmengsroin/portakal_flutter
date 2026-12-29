import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:portakal_core/portakal_core.dart' hide Column;

/// Immutable, single-capture monochrome printer content.
///
/// The preview and protocol bytes use the same packed raster. Printer
/// calibration, paper feeding, thermal darkness and physical barcode scanning
/// remain hardware acceptance checks.
class PrintableWidgetJob {
  final MonochromeBitmap _bitmap;
  final int dpi;

  PrintableWidgetJob._(MonochromeBitmap bitmap, this.dpi)
      : _bitmap = MonochromeBitmap(
          data: Uint8List.fromList(bitmap.data).asUnmodifiableView(),
          width: bitmap.width,
          height: bitmap.height,
          bytesPerRow: bitmap.bytesPerRow,
        );

  int get widthDots => _bitmap.width;
  int get heightDots => _bitmap.height;

  /// Canonical MSB-first raster (one means black), with a read-only byte view.
  MonochromeBitmap get bitmap => _bitmap;

  /// Compile one job using the existing native protocol writers.
  ///
  /// ESC/POS and CPCL are banded without skipping or repeating rows.
  /// No cutter command, transport send, retry, or media calibration is
  /// initiated here. Set printer media/orientation separately as appropriate.
  /// [tsplBitmapInverted] must match the calibrated printer's polarity.
  Uint8List compile(
    PreviewByteProtocol protocol, {
    bool tsplBitmapInverted = false,
  }) {
    final rowBytes = _bitmap.bytesPerRow;
    switch (protocol) {
      case PreviewByteProtocol.escpos:
        final printer = EscPosPrinter()..initialize();
        for (var y = 0; y < heightDots; y += 256) {
          final rows = math.min(256, heightDots - y);
          printer.raster(
            data: Uint8List.sublistView(
                _bitmap.data, y * rowBytes, (y + rows) * rowBytes),
            bytesPerRow: rowBytes,
            height: rows,
          );
        }
        return printer.toBytes();
      case PreviewByteProtocol.tsc:
        final data = tsplBitmapInverted
            ? Uint8List.fromList(
                [for (final value in _bitmap.data) value ^ 255])
            : _bitmap.data;
        return (TscPrinter()
              ..sizeDots(widthDots, heightDots)
              ..clear()
              ..bitmap(
                x: 0,
                y: 0,
                data: data,
                bytesPerRow: rowBytes,
                height: heightDots,
              )
              ..print())
            .toBytes();
      case PreviewByteProtocol.cpcl:
        final printer = CpclPrinter()
          ..startPage(hDpi: dpi, vDpi: dpi, heightDots: heightDots)
          ..pageWidth(widthDots);
        for (var y = 0; y < heightDots; y += 256) {
          final rows = math.min(256, heightDots - y);
          printer.graphic(
            x: 0,
            y: y,
            data: Uint8List.sublistView(
                _bitmap.data, y * rowBytes, (y + rows) * rowBytes),
            bytesPerRow: rowBytes,
            height: rows,
          );
        }
        return (printer
              ..form()
              ..print())
            .toBytes();
      case PreviewByteProtocol.zpl:
        final printer = ZplPrinter(encoding: const ZplEncoding.legacy())
          ..startFormat()
          ..printWidth(widthDots)
          ..labelLength(heightDots)
          ..rawAscii('^LH0,0');
        for (var y = 0; y < heightDots; y += 256) {
          final rows = math.min(256, heightDots - y);
          printer.graphicField(
            x: 0,
            y: y,
            data: Uint8List.sublistView(
                _bitmap.data, y * rowBytes, (y + rows) * rowBytes),
            bytesPerRow: rowBytes,
            height: rows,
          );
        }
        return (printer
              ..printQuantity()
              ..endFormat())
            .toBytes();
    }
  }
}

/// Captures a mounted, painted [RepaintBoundary] at calibrated printer dots.
///
/// Supply [widthDots] from the actual printhead, not the screen DPR. Raster
/// protocols address whole bytes, so width must be a multiple of eight.
/// Allow the source widget to lay out and paint before invoking this function.
/// [heightDots] optionally pads media height with white (never crops content).
/// Rejects oversized jobs before allocating the capture; no transport is used.
Future<PrintableWidgetJob> capturePrintableWidget(
  GlobalKey boundaryKey, {
  required int widthDots,
  int dpi = 203,
  int? heightDots,
  int maxPixels = 2000000,
  MonochromeOptions options = const MonochromeOptions(),
}) async {
  if (widthDots <= 0 || widthDots > 2048 || widthDots % 8 != 0) {
    throw ArgumentError.value(widthDots, 'widthDots',
        'Must be a positive multiple of 8, at most 2048.');
  }
  if (dpi <= 0 || dpi > 1200) {
    throw ArgumentError.value(dpi, 'dpi', 'Must be in 1–1200.');
  }
  if (maxPixels <= 0 || maxPixels > 4000000) {
    throw ArgumentError.value(maxPixels, 'maxPixels', 'Must be in 1–4000000.');
  }
  final threshold = options.threshold ?? 128;
  if (threshold < 0 || threshold > 255) {
    throw ArgumentError.value(threshold, 'threshold', 'Must be in 0–255.');
  }
  if (!const {'threshold', 'floyd-steinberg', 'atkinson', 'ordered'}
      .contains(options.dither ?? 'threshold')) {
    throw ArgumentError.value(options.dither, 'dither', 'Unknown algorithm.');
  }
  final object = boundaryKey.currentContext?.findRenderObject();
  if (object is! RenderRepaintBoundary || !object.attached || !object.hasSize) {
    throw StateError('A mounted, laid-out RepaintBoundary is required.');
  }
  assert(() {
    if (object.debugNeedsPaint) {
      throw StateError('Wait until the RepaintBoundary has painted.');
    }
    return true;
  }());
  final size = object.size;
  if (!size.width.isFinite || !size.height.isFinite || size.isEmpty) {
    throw StateError('The printable widget must have finite positive size.');
  }

  // OffsetLayer.toImage rounds fractional output dimensions upward.
  // Keep floating-point noise from adding an unintended extra dot.
  final ratio = (widthDots - 1e-7) / size.width;
  final scaledHeight = size.height * ratio;
  if (!ratio.isFinite ||
      ratio <= 0 ||
      !scaledHeight.isFinite ||
      scaledHeight <= 0 ||
      scaledHeight > 8192) {
    throw StateError('Printable widget exceeds the supported raster height.');
  }
  final captureHeight = scaledHeight.ceil();
  final targetHeight = heightDots ?? captureHeight;
  if (targetHeight < captureHeight ||
      targetHeight > 8192 ||
      widthDots * targetHeight > maxPixels) {
    throw StateError('Printable widget exceeds the configured raster bounds.');
  }

  final image = await object.toImage(pixelRatio: ratio);
  try {
    if (image.width != widthDots || image.height != captureHeight) {
      throw StateError('Capture dimensions differ from the calibrated bounds.');
    }
    // Straight RGBA matters for translucent widgets: the Core conversion
    // composites alpha onto white exactly once.
    final raw =
        await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
    if (raw == null || raw.lengthInBytes != widthDots * captureHeight * 4) {
      throw StateError('Could not read printable widget pixels.');
    }
    final raster = imageToMonochrome(
      raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
      widthDots,
      captureHeight,
      options,
    );
    final data = Uint8List(widthDots ~/ 8 * targetHeight)
      ..setRange(0, raster.data.length, raster.data);
    return PrintableWidgetJob._(
      MonochromeBitmap(
          data: data,
          width: widthDots,
          height: targetHeight,
          bytesPerRow: widthDots ~/ 8),
      dpi,
    );
  } finally {
    image.dispose();
  }
}

/// Zoomable/scrollable callers can wrap this widget in their own
/// [InteractiveViewer]. The actual monochrome bitmap is rendered without
/// smoothing, and the snapshot never re-captures the source widget.
class PrintableWidgetPreview extends StatefulWidget {
  final PrintableWidgetJob job;

  const PrintableWidgetPreview({super.key, required this.job});

  @override
  State<PrintableWidgetPreview> createState() => _PrintableWidgetPreviewState();
}

class _PrintableWidgetPreviewState extends State<PrintableWidgetPreview> {
  ui.Image? _image;
  bool _failed = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant PrintableWidgetPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.job, widget.job)) {
      _image?.dispose();
      _image = null;
      _failed = false;
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final bitmap = widget.job.bitmap;
    try {
      final rgba = Uint8List(bitmap.width * bitmap.height * 4);
      for (var y = 0; y < bitmap.height; y++) {
        for (var x = 0; x < bitmap.width; x++) {
          final black = (bitmap.data[y * bitmap.bytesPerRow + x ~/ 8] &
                  (0x80 >> (x % 8))) !=
              0;
          final value = black ? 0 : 255;
          final offset = (y * bitmap.width + x) * 4;
          rgba[offset] = rgba[offset + 1] = rgba[offset + 2] = value;
          rgba[offset + 3] = 255;
        }
      }
      final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
      ui.ImageDescriptor? descriptor;
      ui.Codec? codec;
      ui.Image? image;
      try {
        descriptor = ui.ImageDescriptor.raw(buffer,
            width: bitmap.width,
            height: bitmap.height,
            pixelFormat: ui.PixelFormat.rgba8888);
        codec = await descriptor.instantiateCodec();
        image = (await codec.getNextFrame()).image;
        if (!mounted || generation != _generation) return;
        final ready = image;
        setState(() => _image = ready);
        image = null; // Ownership transferred to the state.
      } finally {
        image?.dispose();
        codec?.dispose();
        descriptor?.dispose();
        buffer.dispose();
      }
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _failed = true);
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final job = widget.job;
    return Semantics(
      image: true,
      label:
          'Monochrome print preview, ${job.widthDots} by ${job.heightDots} dots, ${job.dpi} DPI',
      child: _failed
          ? const Text('Preview unavailable')
          : LayoutBuilder(builder: (context, constraints) {
              final ratio = job.widthDots / job.heightDots;
              final width = constraints.hasBoundedWidth
                  ? constraints.maxWidth
                  : (constraints.hasBoundedHeight
                      ? constraints.maxHeight * ratio
                      : 320.0);
              final height = constraints.hasBoundedHeight
                  ? math.min(constraints.maxHeight, width / ratio)
                  : width / ratio;
              return Center(
                child: SizedBox(
                  width: math.min(width, height * ratio),
                  height: height,
                  child: RawImage(
                    image: _image,
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.none,
                  ),
                ),
              );
            }),
    );
  }
}
