import 'dart:convert';
import 'dart:typed_data';

import 'package:portakal_core/portakal_core.dart';
import 'package:test/test.dart';

void main() {
  group('parseTSPLFromBytes BITMAP framing', () {
    Uint8List bitmapStream({
      required Uint8List payload,
      String after = '',
    }) {
      final header = ascii.encode('SIZE 40 mm,30 mm\r\nCLS\r\nBITMAP 0,0,');
      final dims = ascii.encode('${payload.length},1,0,');
      final suffix = ascii.encode('\r\n$after');
      return Uint8List.fromList([...header, ...dims, ...payload, ...suffix]);
    }

    test('payload bytes include 0x00, 0x0A, 0x0D, 0xFF without line split', () {
      final payload = Uint8List.fromList([0x00, 0x0A, 0x0D, 0xFF, 0x1B, 0x40]);
      final data = bitmapStream(
        payload: payload,
        after: 'TEXT 10,10,"2",0,1,1,"AFTER"\r\nPRINT 1\r\n',
      );
      final parsed = parseTSPLFromBytes(data);
      expect(
        parsed.commands.where((c) => c.cmd == 'TEXT').length,
        equals(1),
      );
      expect(
          parsed.commands.where((c) => c.cmd == 'BITMAP').single.bitmapPayload,
          equals(payload));
    });

    test('embedded TSPL-like ASCII inside payload is ignored', () {
      final payload = latin1.encode('SIZE 80 mm,140 mm\nTEXT 0,0');
      final data = bitmapStream(payload: Uint8List.fromList(payload));
      final parsed = parseTSPLFromBytes(data);
      expect(parsed.commands.where((c) => c.cmd == 'SIZE').length, equals(1));
    });

    test('multiple BITMAP commands in one stream', () {
      final p1 = Uint8List.fromList([0x01, 0x02]);
      final p2 = Uint8List.fromList([0xAA]);
      final data = Uint8List.fromList([
        ...ascii.encode('SIZE 40 mm,30 mm\r\nCLS\r\n'),
        ...ascii.encode('BITMAP 0,0,2,1,0,'),
        ...p1,
        ...ascii.encode('\r\nBITMAP 5,5,1,1,0,'),
        ...p2,
        ...ascii.encode('\r\nPRINT 1\r\n'),
      ]);
      final parsed = parseTSPLFromBytes(data);
      expect(parsed.commands.where((c) => c.cmd == 'BITMAP').length, equals(2));
    });

    test('truncated payload is unrecoverable', () {
      final data = Uint8List.fromList([
        ...ascii.encode('SIZE 40 mm,30 mm\r\nBITMAP 0,0,10,10,0,'),
        ...Uint8List(3),
      ]);
      final parsed = parseTSPLFromBytes(data);
      expect(parsed.unrecoverableFramingError, isTrue);
      expect(parsed.elements, isEmpty);
    });

    test('zero widthBytes rejected', () {
      final data = ascii.encode('SIZE 40 mm,30 mm\r\nBITMAP 0,0,0,1,0,\r\n');
      final parsed = parseTSPLFromBytes(data);
      expect(parsed.unrecoverableFramingError, isTrue);
    });

    test('command-like bytes inside payload are not parsed as TEXT', () {
      final payload = latin1.encode('TEXT 10,10,"2",0,1,1,"FAKE"');
      final data = bitmapStream(payload: Uint8List.fromList(payload));
      final parsed = parseTSPLFromBytes(data);
      expect(parsed.commands.where((c) => c.cmd == 'TEXT'), isEmpty);
    });

    test('malformed header breaks before fifth comma', () {
      final data =
          ascii.encode('SIZE 40 mm,30 mm\r\nBITMAP 0,0,1\r\nPRINT 1\r\n');
      final parsed = parseTSPLFromBytes(data);
      expect(parsed.unrecoverableFramingError, isTrue);
      expect(parsed.commands.where((c) => c.cmd == 'PRINT'), isEmpty);
    });

    test('matches compileToTSCBytes BITMAP layout', () {
      final rawBitmapData = Uint8List.fromList([
        0x00,
        0x01,
        0x7F,
        0x80,
        0x81,
        0xFE,
        0xFF,
      ]);
      final bitmap = MonochromeBitmap(
        data: rawBitmapData,
        width: 56,
        height: 1,
        bytesPerRow: 7,
      );
      final compiled = compileToTSCBytes(
        label(
          const LabelConfig(width: 40, height: 30),
        ).image(bitmap, const ImageOptions(x: 10, y: 20)).resolve(),
      );
      final parsed = parseTSPLFromBytes(compiled);
      expect(parsed.commands.any((c) => c.cmd == 'BITMAP'), isTrue);
      expect(parsed.elements.whereType<ImageElement>().length, equals(1));
      final bmp = monochromeBitmapFromTsplCommand(
        parsed.commands.firstWhere((c) => c.cmd == 'BITMAP'),
      );
      expect(bmp!.data, equals(rawBitmapData));
    });

    test('previewFromBytes parses TEXT after compiled BITMAP', () {
      final rawBitmapData = Uint8List.fromList([0xFF, 0x00, 0xAA]);
      final bitmap = MonochromeBitmap(
        data: rawBitmapData,
        width: 24,
        height: 1,
        bytesPerRow: 3,
      );
      final compiled = compileToTSCBytes(
        label(const LabelConfig(width: 40, height: 30))
            .image(bitmap, const ImageOptions(x: 0, y: 0))
            .text('Tail', const TextOptions(x: 1, y: 1))
            .resolve(),
      );
      final preview = previewFromBytes(
        compiled,
        protocol: PreviewByteProtocol.tsc,
      );
      expect(preview.scene, isNotNull);
      expect(
        preview.scene!.items
            .whereType<PreviewTextItem>()
            .any((t) => t.text.contains('Tail')),
        isTrue,
      );
      expect(preview.fidelity, isNot(PreviewFidelity.failed));
    });
  });
}
