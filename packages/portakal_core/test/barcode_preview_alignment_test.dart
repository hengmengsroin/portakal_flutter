import 'dart:typed_data';

import 'package:portakal_core/portakal_core.dart';
import 'package:test/test.dart';

void main() {
  test('scaled SVG text anchor remains in final dot coordinates', () {
    final scene = PreviewScene.fromBuilder(
      label(const LabelConfig(width: 200, height: 100, unit: Unit.dot)).text(
          'AA',
          const TextOptions(
              x: 20, y: 10, xScale: 2, maxWidth: 100, align: 'center')),
    );
    final text = scene.items.single as PreviewTextItem;
    expect(text.textAnchorX, 70);
    expect(renderPreviewScene(scene), contains('<text x="45"'));
  });

  test('barcode alignment anchors the entire footprint on its rotated axis',
      () {
    for (final alignment in [0, 1, 2, 3]) {
      for (final rotation in [0, 90, 180, 270]) {
        final scene = PreviewScene.fromBuilder(
          label(const LabelConfig(width: 640, height: 640, unit: Unit.dot))
              .barcode(
                  'SKU12345',
                  BarcodeOptions(
                      x: 320,
                      y: 320,
                      type: '128',
                      height: 60,
                      rotation: rotation,
                      alignment: alignment)),
        );
        final barcode = scene.items.single as PreviewBarcodeItem;
        final offset = alignment == 2
            ? barcode.width / 2
            : alignment == 3
                ? barcode.width
                : 0.0;
        final (x, y) = switch (rotation) {
          0 => (320 - offset, 320.0),
          90 => (320.0, 320 - offset),
          180 => (320 + offset, 320.0),
          _ => (320.0, 320 + offset),
        };
        expect((barcode.x, barcode.y), (x, y));
        expect(barcode.rotation, rotation);
        // Compile format remains native; preview changes only.
        final raw = Uint8List.fromList(
          'SIZE 640 dot,640 dot\r\nBARCODE 320,320,"128",60,0,$rotation,2,4,$alignment,"SKU12345"\r\nPRINT 1\r\n'
              .codeUnits,
        );
        final parsed = previewFromBytes(raw, protocol: PreviewByteProtocol.tsc);
        final fromBytes = parsed.scene!.items.single as PreviewBarcodeItem;
        expect((fromBytes.x, fromBytes.y), (x, y));
        expect(fromBytes.bars, barcode.bars);
      }
    }
  });
}
