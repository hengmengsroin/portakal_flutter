import 'dart:typed_data';

import 'barcode_encoder.dart';
import 'print_bitmap.dart';
import 'preview_from_bytes.dart';
import 'qr_encoder.dart';
import 'types.dart';

/// A deterministic calibration target. No printer settings are changed or
/// inferred from simulated output; measure the physical result with a ruler.
class PrintCalibrationTarget {
  final MonochromeBitmap bitmap;
  final int dpi;
  final double dotsPerMm;
  final int rulerSpanDots;
  final String scanPayload;

  PrintCalibrationTarget._(
    this.bitmap,
    this.dpi,
    this.dotsPerMm,
    this.rulerSpanDots,
    this.scanPayload,
  );

  /// Expected distance between either ruler's two endpoint tick CENTERS.
  double get rulerSpanMm => rulerSpanDots / dotsPerMm;

  /// Measured physical pitch for one axis. Measure both rulers independently:
  /// differing values can indicate printer feed scaling or incorrect media.
  /// This is a suggestion only, not an automatically applied printer profile.
  double measuredDotsPerMm(double measuredMm) {
    if (!measuredMm.isFinite || measuredMm <= 0) {
      throw ArgumentError.value(measuredMm, 'measuredMm');
    }
    final pitch = rulerSpanDots / measuredMm;
    if (!pitch.isFinite) {
      throw ArgumentError.value(measuredMm, 'measuredMm');
    }
    return pitch;
  }

  Uint8List compile(
    PreviewByteProtocol protocol, {
    bool tsplBitmapInverted = false,
  }) =>
      compilePrintBitmap(bitmap, protocol,
          dpi: dpi, tsplBitmapInverted: tsplBitmapInverted);
}

/// Make a 40 mm high test target with edge marks, inset frame, horizontal and
/// vertical 20 mm rulers, alternating fine lines, QR and Code 128 (CAL-01).
/// The width is the actual printable dot width, NOT the paper width.
/// Supports common 203/300 DPI heads with explicit calibrated pitch. Select
/// media at least this large before printing; no cut or hardware send here.
PrintCalibrationTarget createPrintCalibrationTarget({
  required int widthDots,
  int dpi = 203,
  double? dotsPerMm,
}) {
  final pitch = dotsPerMm ?? (dpi == 203 ? 8.0 : 12.0);
  if (widthDots < 320 ||
      widthDots > 2048 ||
      widthDots % 8 != 0 ||
      (dpi != 203 && dpi != 300) ||
      !pitch.isFinite ||
      pitch < 7 ||
      pitch > 13 ||
      widthDots / pitch < 30) {
    throw ArgumentError(
        'Calibration requires a 203/300 DPI head, 7–13 dots/mm, '
        'byte-aligned 320–2048 dots and at least 30 mm printable width.');
  }
  int mm(double value) => (value * pitch).round();
  final height = mm(40);
  final stride = widthDots ~/ 8;
  final data = Uint8List(stride * height);
  void rect(int x, int y, int w, int h) {
    if (x < 0 || y < 0 || x + w > widthDots || y + h > height) {
      throw StateError('Calibration geometry exceeds target.');
    }
    for (var row = y; row < y + h; row++) {
      for (var col = x; col < x + w; col++) {
        data[row * stride + col ~/ 8] |= 0x80 >> (col % 8);
      }
    }
  }

  // Edge fiducials expose cropping even when the inset frame still survives.
  for (final y in [mm(2), height - mm(3)]) {
    rect(0, y, mm(1), mm(1));
    rect(widthDots - mm(1), y, mm(1), mm(1));
  }
  final inset = mm(1);
  rect(inset, inset, widthDots - 2 * inset, 1);
  rect(inset, height - inset - 1, widthDots - 2 * inset, 1);
  rect(inset, inset, 1, height - 2 * inset);
  rect(widthDots - inset - 1, inset, 1, height - 2 * inset);

  final span = mm(20);
  final x0 = (widthDots - span) ~/ 2;
  final y0 = mm(3);
  final vx = mm(3);
  final hy = mm(5);
  rect(x0, hy, span + 1, 1);
  rect(vx, y0, 1, span + 1);
  for (var tick = 0; tick <= 20; tick++) {
    final pos = mm(tick.toDouble());
    final tickLength = tick % 5 == 0 ? mm(2) : mm(1);
    rect(x0 + pos, hy - tickLength, 1, tickLength + 1);
    rect(vx, y0 + pos, tickLength + 1, 1);
  }

  const payload = 'CAL-01';
  final qr = QrCodeEncoder.encode(payload)!;
  final module = (pitch / 3).round();
  // Preserve at least four white modules on all sides, even on narrow media.
  final qrWidth = (qr.size + 8) * module;
  final qrLeft = (widthDots - qrWidth) ~/ 2 + 4 * module;
  final qrTop = mm(9) + 4 * module;
  for (var row = 0; row < qr.size; row++) {
    for (var col = 0; col < qr.size; col++) {
      if (qr.isDark(row, col)) {
        rect(qrLeft + col * module, qrTop + row * module, module, module);
      }
    }
  }
  final barcode = BarcodeEncoder.encode('128', payload)!;
  const barModule = 2;
  final barcodeWidth = barcode.totalModules * barModule;
  var bx = (widthDots - barcodeWidth) ~/ 2;
  // Ten module quiet zones are outside the black bars.
  if (bx - inset < 10 * barModule) {
    throw ArgumentError('Printable width too narrow for calibration barcode.');
  }
  for (var i = 0; i < barcode.moduleWidths.length; i++) {
    final w = barcode.moduleWidths[i] * barModule;
    if (i.isEven) rect(bx, mm(26), w, mm(8));
    bx += w;
  }

  // Four line widths permit a simple physical density/printhead check.
  var lineX = mm(5);
  final lineY = mm(36);
  for (var thickness = 1; thickness <= 4; thickness++) {
    for (var i = 0; i < 4; i++) {
      rect(lineX, lineY, thickness, mm(2));
      lineX += 2 * thickness;
    }
    lineX += mm(2);
  }
  return PrintCalibrationTarget._(
    MonochromeBitmap(
        data: data.asUnmodifiableView(),
        width: widthDots,
        height: height,
        bytesPerRow: stride),
    dpi,
    pitch,
    span,
    payload,
  );
}
