import 'dart:convert';
import 'dart:typed_data';

import 'package:portakal_core/portakal_core.dart';
import 'package:test/test.dart';

void main() {
  group('parseCPCLFromBytes bounded binary graphics', () {
    test('malformed CG stops parse; trailing TEXT cannot masquerade', () {
      final header = ascii.encode('! 0 200 200 400 1\r\n');
      final cg = ascii.encode('CG 2 2 10 10\r\n');
      final binary = Uint8List.fromList([0x0D, 0x0A, 0xFF]);
      final fake = ascii.encode('TEXT 4 0 0 0\r\nHello\r\nPRINT\r\n');
      final data = Uint8List.fromList([...header, ...cg, ...binary, ...fake]);

      final parsed = parseCPCLFromBytes(data);
      expect(parsed.unrecoverableFramingError, isTrue);
      expect(parsed.elements, isEmpty);
      expect(parsed.scannedText, isNot(contains('Hello')));

      final preview =
          previewFromBytes(data, protocol: PreviewByteProtocol.cpcl);
      expect(preview.fidelity, PreviewFidelity.failed);
      expect(preview.scene, isNull);
    });

    test('VGRAPHIC unsupported fails safe', () {
      final data = ascii.encode('! 0 200 200 400 1\r\nVGRAPHIC 8 64 0 0\r\n');
      final parsed = parseCPCLFromBytes(data);
      expect(parsed.unrecoverableFramingError, isTrue);

      final preview =
          previewFromBytes(data, protocol: PreviewByteProtocol.cpcl);
      expect(
        preview.diagnostics.any((d) => d.code == 'framing_error'),
        isTrue,
      );
    });

    test('EG hex line maps its exact bytes', () {
      final data = ascii.encode(
        '! 0 200 200 400 1\r\nPAGE-WIDTH 576\r\nEG 2 2 10 15 AA55007f\r\nPRINT\r\n',
      );
      final parsed = parseCPCLFromBytes(data);
      expect(parsed.unrecoverableFramingError, isFalse);
      final image = parsed.elements.whereType<ImageElement>().single;
      expect(image.bitmap.data, [0xAA, 0x55, 0, 0x7f]);
      expect(image.options.x, 10);
      expect(image.options.y, 15);
    });
  });
}
