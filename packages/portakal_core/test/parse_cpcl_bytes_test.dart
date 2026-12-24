import 'dart:convert';
import 'dart:typed_data';

import 'package:portakal_core/portakal_core.dart';
import 'package:test/test.dart';

void main() {
  group('parseCPCLFromBytes CG framing', () {
    test('consumes binary after header line terminator; payload may start with 0x0D', () {
      final header = ascii.encode('! 0 200 200 400 1\r\nCG 2 2 10 10\r\n');
      final payload = Uint8List.fromList([0x0D, 0x0A, 0xFF, 0x00]);
      final tail = ascii.encode('PRINT\r\n');
      final data = Uint8List.fromList([...header, ...payload, ...tail]);

      final parsed = parseCPCLFromBytes(data);
      expect(parsed.unrecoverableFramingError, isFalse);
      expect(parsed.scannedText, contains('CG 2 2 10 10'));
      expect(parsed.warnings.any((w) => w.contains('CG compressed')), isTrue);

      final preview = previewFromBytes(data, protocol: PreviewByteProtocol.cpcl);
      expect(preview.fidelity, isNot(PreviewFidelity.failed));
    });

    test('truncated CG payload is unrecoverable', () {
      final data = Uint8List.fromList([
        ...ascii.encode('! 0 200 200 400 1\r\nCG 10 10 0 0\r\n'),
        ...Uint8List(3),
      ]);
      final parsed = parseCPCLFromBytes(data);
      expect(parsed.unrecoverableFramingError, isTrue);
      expect(parsed.elements, isEmpty);

      final preview = previewFromBytes(data, protocol: PreviewByteProtocol.cpcl);
      expect(preview.scene, isNull);
      expect(preview.fidelity, PreviewFidelity.failed);
    });
  });
}