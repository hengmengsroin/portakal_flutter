import 'dart:typed_data';

import 'package:portakal_core/portakal_core.dart';
import 'package:test/test.dart';

List<int> _rasterBand(int widthBytes, int rows, int marker, {int mode = 0}) {
  final bytes = Uint8List(widthBytes * rows);
  // One mark at the right edge of the first and last row.
  bytes[widthBytes - 1] = marker;
  bytes[bytes.length - 1] = marker;
  return [
    0x1d,
    0x76,
    0x30,
    mode,
    widthBytes & 255,
    widthBytes >> 8,
    rows & 255,
    rows >> 8,
    ...bytes,
  ];
}

void main() {
  test(
    'merchant receipt strips preserve all encoded rows and rightmost dot',
    () {
      final data = Uint8List.fromList([
        0x1b,
        0x40,
        0x1b,
        0x61,
        0,
        for (var i = 0; i < 4; i++) ..._rasterBand(80, 256, 0x01),
        ..._rasterBand(80, 96, 0x01),
        10,
        10,
        0x1d,
        0x56,
        0,
      ]);
      final result = previewFromBytes(data);
      expect(result.fidelity, PreviewFidelity.partial); // simulated printhead
      expect(result.heightDots, 0); // continuous receipt metadata is preserved
      expect(result.effectiveWidthDots, 640);
      expect(result.effectiveHeightDots, 1120);
      final images = result.scene!.items
          .whereType<PreviewBitmapItem>()
          .toList();
      expect(images.map((i) => i.y), [0, 256, 512, 768, 1024]);
      expect(images.last.y + images.last.height, 1120);
      expect(images.last.spans.last.targetX, 639);
      expect(images.last.spans.last.targetY, 1119);
    },
  );

  test('compact raster bands with varying widths do not change row origin', () {
    final data = Uint8List.fromList([
      0x1b,
      0x40,
      ..._rasterBand(72, 200, 0x01),
      ..._rasterBand(1, 256, 0x00),
      ..._rasterBand(12, 40, 0x80, mode: 48),
    ]);
    final result = previewFromBytes(data, receiptWidthMm: 72);
    final images = result.scene!.items.whereType<PreviewBitmapItem>().toList();
    expect(images.map((i) => i.x), [0, 0, 0]);
    expect(images.map((i) => i.y), [0, 200, 456]);
    expect(result.effectiveWidthDots, 576);
    expect(result.effectiveHeightDots, 496);
    expect(
      result.diagnostics.any((d) => d.code == 'unsupported_compositing'),
      isFalse,
    );
  });

  test(
    'zero raster dimensions fail closed instead of creating empty image',
    () {
      for (final header in [
        [0x1d, 0x76, 0x30, 0, 0, 0, 2, 0],
        [0x1d, 0x76, 0x30, 0, 2, 0, 0, 0],
      ]) {
        final result = previewFromBytes(
          Uint8List.fromList([0x1b, 0x40, ...header]),
        );
        expect(result.fidelity, PreviewFidelity.failed);
        expect(result.scene, isNull);
        expect(
          result.diagnostics.any((d) => d.code == 'framing_error'),
          isTrue,
        );
      }
    },
  );
}
