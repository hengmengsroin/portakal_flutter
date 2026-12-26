import 'dart:typed_data';

import 'package:portakal_core/portakal_core.dart';
import 'package:test/test.dart';

void main() {
  group('immutable resolved print job', () {
    final compilers = <String, Uint8List Function(ResolvedLabel)>{
      'TSPL': tsc.compileResolved,
      'ZPL': zpl.compileResolved,
      'CPCL': cpcl.compileResolved,
      'ESC/POS': escpos.compileResolved,
    };

    for (final compiler in compilers.entries) {
      test(
        '${compiler.key}: preview approval survives source bitmap mutation',
        () {
          final data = Uint8List.fromList([0xFF, 0x00, 0xAA, 0x55]);
          final builder = label(const LabelConfig(width: 80, height: 140))
            ..image(
              MonochromeBitmap(
                data: data,
                width: 16,
                height: 2,
                bytesPerRow: 2,
              ),
              const ImageOptions(x: 0, y: 5),
            )
            ..rawBytes(Uint8List.fromList([0x20, 0x20]));
          final approved = builder.resolve();
          final original = compiler.value(approved);
          final preview = renderPreview(approved);

          data.fillRange(0, data.length, 0);
          builder.text(
            'New unapproved content',
            const TextOptions(x: 10, y: 80),
          );

          expect(compiler.value(approved), original);
          expect(renderPreview(approved), preview);
          expect(approved.elements, hasLength(2));
          final image = approved.elements.first as ImageElement;
          final raw = approved.elements.last as RawElement;
          expect(() => image.bitmap.data[0] = 1, throwsUnsupportedError);
          expect(() => raw.bytes[0] = 1, throwsUnsupportedError);
          expect(() => approved.elements.clear(), throwsUnsupportedError);
          expect(compiler.value(builder.resolve()), isNot(original));
        },
      );
    }

    test('manual snapshots copy caller lists and raw buffers', () {
      final raw = RawElement.bytes(Uint8List.fromList([1, 2, 3]));
      final elements = <LabelElement>[raw];
      final original = ResolvedLabel(
        widthDots: 100,
        heightDots: 100,
        dpi: 203,
        speed: 4,
        density: 8,
        direction: 0,
        copies: 1,
        gap: 3,
        gapOffset: 0,
        unit: Unit.dot,
        elements: elements,
      );
      final approved = original.snapshot();
      raw.bytes[0] = 99;
      elements.clear();
      expect(approved.elements, hasLength(1));
      expect((approved.elements.single as RawElement).bytes, [1, 2, 3]);
    });
  });
}
