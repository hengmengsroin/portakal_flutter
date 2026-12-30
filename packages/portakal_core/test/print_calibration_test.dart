import 'dart:typed_data';

import 'package:portakal_core/portakal_core.dart';
import 'package:test/test.dart';

bool _black(MonochromeBitmap b, int x, int y) =>
    (b.data[y * b.bytesPerRow + x ~/ 8] & (0x80 >> (x % 8))) != 0;

Set<int> _ink(PreviewScene scene) => {
      for (final item in scene.items.whereType<PreviewBitmapItem>())
        for (final span in item.spans)
          for (var i = 0; i < span.pixelCount; i++)
            (item.y.toInt() + span.y) * scene.widthDots +
                item.x.toInt() +
                span.xStart +
                i,
    };

void main() {
  for (final (dpi, width, pitch) in [
    (203, 384, 8.0),
    (203, 576, 8.0),
    (300, 864, 12.0),
    (300, 384, 11.8),
    (300, 1272, 12.0)
  ]) {
    test('calibration geometry and raw pixel parity $dpi/$width/$pitch', () {
      final target = createPrintCalibrationTarget(
          widthDots: width, dpi: dpi, dotsPerMm: pitch);
      final b = target.bitmap;
      expect(b.width, width);
      expect(b.height, (40 * pitch).round());
      expect(b.data.length, width ~/ 8 * b.height);
      expect(target.rulerSpanMm, closeTo(20, 0.06));
      expect(
          target.measuredDotsPerMm(target.rulerSpanMm), closeTo(pitch, 1e-8));
      expect(() => b.data[0] = 1, throwsUnsupportedError);
      final y = (2 * pitch).round();
      expect(_black(b, 0, y), true);
      expect(_black(b, width - 1, y), true);
      expect(_black(b, width ~/ 2, 0), false);
      final x0 = (width - target.rulerSpanDots) ~/ 2;
      final hy = (5 * pitch).round();
      expect(_black(b, x0, hy), true);
      expect(_black(b, x0 + target.rulerSpanDots, hy), true);
      final expected = <int>{
        for (var y = 0; y < b.height; y++)
          for (var x = 0; x < width; x++)
            if (_black(b, x, y)) y * width + x,
      };
      for (final protocol in PreviewByteProtocol.values) {
        for (final inverted
            in protocol == PreviewByteProtocol.tsc ? [false, true] : [false]) {
          final bytes = target.compile(protocol, tsplBitmapInverted: inverted);
          final profile = PrinterProfile(
            name: 'Test',
            vendor: 'Test',
            language: protocol.name,
            paperWidth: (width / pitch).ceil(),
            dotsPerLine: width,
            dpi: dpi,
            dotsPerMm: pitch,
            tsplBitmapInverted: inverted,
            features: const PrinterFeatures(),
          );
          final preview = previewFromBytes(bytes,
              protocol: protocol, printerProfile: profile);
          expect(preview.scene, isNotNull,
              reason: preview.diagnostics.toString());
          expect(preview.scene!.widthDots, width);
          expect(_ink(preview.scene!).difference(expected), isEmpty,
              reason: '$protocol / $inverted');
          expect(_ink(preview.scene!).length, expected.length);
        }
      }
    });
  }

  test('invalid calibration and raster sizes fail before allocation', () {
    for (final width in [0, 319, 385, 2056]) {
      expect(() => createPrintCalibrationTarget(widthDots: width),
          throwsArgumentError);
    }
    for (final pitch in [0.0, 14.0, double.nan, double.infinity]) {
      expect(
          () => createPrintCalibrationTarget(widthDots: 576, dotsPerMm: pitch),
          throwsArgumentError);
    }
    expect(() => createPrintCalibrationTarget(widthDots: 320, dpi: 300),
        throwsArgumentError);
    final target = createPrintCalibrationTarget(widthDots: 576);
    for (final measurement in [0.0, -1.0, double.nan, double.infinity]) {
      expect(() => target.measuredDotsPerMm(measurement), throwsArgumentError);
    }
    expect(
        () => compilePrintBitmap(
            MonochromeBitmap(
                data: Uint8List(1), width: 384, height: 1, bytesPerRow: 48),
            PreviewByteProtocol.tsc),
        throwsArgumentError);
  });

  test('explicit blank feed survives binary framing and shifts raster', () {
    final printer = EscPosPrinter()
      ..initialize()
      ..raster(data: Uint8List.fromList([0x80]), bytesPerRow: 1, height: 1)
      ..feedDots(20)
      ..feedLines(2)
      ..raster(data: Uint8List.fromList([1]), bytesPerRow: 1, height: 1);
    final result = previewFromBytes(printer.toBytes(),
        protocol: PreviewByteProtocol.escpos);
    expect(result.scene!.items.whereType<PreviewBitmapItem>().map((i) => i.y),
        [0, 45]);
    expect(result.diagnostics.map((d) => d.command),
        containsAll(['ESC J', 'ESC d']));
    expect(result.fidelity, PreviewFidelity.partial);
  });

  test(
      'cut framing does not consume the next command; truncated feed fails closed',
      () {
    final bytes =
        Uint8List.fromList([0x1b, 0x40, 0x1d, 0x56, 0, 0x1b, 0x4a, 10, 0x41]);
    final parsed = parseESCPOS(bytes);
    expect(parsed.commands.map((c) => c.name), ['ESC @', 'GS V', 'ESC J']);
    expect(parsed.elements.whereType<TextElement>().single.content, 'A');
    for (final invalid in [
      [0x1b, 0x4a],
      [0x1b, 0x64],
      [0x1d, 0x56],
      [0x1d, 0x56, 65],
      [0x1d, 0x66]
    ]) {
      expect(
          previewFromBytes(Uint8List.fromList(invalid),
                  protocol: PreviewByteProtocol.escpos)
              .fidelity,
          PreviewFidelity.failed);
    }
  });
}
