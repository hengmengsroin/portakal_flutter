import 'dart:convert';
import 'dart:typed_data';

import 'package:portakal_core/portakal_core.dart';
import 'package:test/test.dart';

void main() {
  group('previewFromBytes', () {
    test('TSPL text and geometry with explicit protocol', () {
      const script = '''
SIZE 80 mm,100 mm
GAP 3 mm,0 mm
CLS
TEXT 10,20,"2",0,1,1,"Hello"
BOX 10,30,200,120,2
PRINT 1
''';
      final data = Uint8List.fromList(latin1.encode(script));
      final result = previewFromBytes(data, protocol: PreviewByteProtocol.tsc);

      expect(result.protocol, PreviewByteProtocol.tsc);
      expect(result.scene, isNotNull);
      expect(result.widthDots, closeTo(639, 1));
      expect(result.heightDots, closeTo(799, 1));
      expect(result.scene!.items.length, greaterThanOrEqualTo(2));
      expect(
        result.diagnostics.where(
          (d) => d.command == 'CLS' && d.code == 'unsupported_visual',
        ),
        isEmpty,
      );
    });

    test('successful TSC auto-detect', () {
      final data = Uint8List.fromList(latin1.encode('SIZE 40 mm,30 mm\nCLS\n'));
      final result = previewFromBytes(data);
      expect(result.protocol, PreviewByteProtocol.tsc);
      expect(result.fidelity, PreviewFidelity.partial);
    });

    test('ESC/POS signature inside TSPL BITMAP does not flip auto-detect', () {
      final header = latin1.encode('SIZE 80 mm,30 mm\nBITMAP 0,0,2,1,0,');
      final payload = Uint8List.fromList([0x1B, 0x40]);
      final data = Uint8List.fromList(
          [...header, ...payload, ...latin1.encode('\nPRINT 1\n')]);
      final result = previewFromBytes(data);
      expect(result.protocol, PreviewByteProtocol.tsc);
      expect(result.fidelity, isNot(PreviewFidelity.failed));
    });

    test('unknown protocol for random bytes', () {
      final result = previewFromBytes(Uint8List.fromList([0x00, 0x01, 0x02]));
      expect(result.fidelity, PreviewFidelity.failed);
      expect(
        result.diagnostics.any((d) => d.code == 'unknown_protocol'),
        isTrue,
      );
    });

    test('unknown TSPL command surfaces diagnostic', () {
      final data = Uint8List.fromList(latin1.encode('''
SIZE 40 mm,30 mm
CLS
XYZCOMMAND 1,2,3
TEXT 10,20,"2",0,1,1,"Still here"
PRINT 1
'''));
      final result = previewFromBytes(data, protocol: PreviewByteProtocol.tsc);
      expect(
        result.diagnostics.any((d) => d.code == 'unknown_command'),
        isTrue,
      );
      expect(result.scene!.items, isNotEmpty);
      expect(result.fidelity, PreviewFidelity.partial);
    });

    test('nonvisual TSPL commands are not unsupported', () {
      final data = Uint8List.fromList(latin1.encode('''
SIZE 40 mm,30 mm
SPEED 4
PRINT 1
'''));
      final result = previewFromBytes(data, protocol: PreviewByteProtocol.tsc);
      expect(
        result.diagnostics.where((d) => d.code == 'unsupported_visual'),
        isEmpty,
      );
    });

    test('multiple PRINT reports limitation', () {
      final data = Uint8List.fromList(latin1.encode('''
SIZE 40 mm,30 mm
TEXT 1,1,"2",0,1,1,"A"
PRINT 1
PRINT 2
'''));
      final result = previewFromBytes(data, protocol: PreviewByteProtocol.tsc);
      expect(
        result.diagnostics
            .any((d) => d.code == 'limitation' && d.command == 'PRINT'),
        isTrue,
      );
    });

    test('TSC BARCODE renders without unsupported_visual diagnostic', () {
      final data = Uint8List.fromList(latin1.encode('''
SIZE 40 mm,30 mm
CLS
BARCODE 10,10,"128",40,1,0,2,4,"ABC"
PRINT 1
'''));
      final result = previewFromBytes(data, protocol: PreviewByteProtocol.tsc);
      expect(
        result.diagnostics.where(
          (d) => d.code == 'unsupported_visual' && d.command == 'BARCODE',
        ),
        isEmpty,
      );
      expect(
        result.scene!.items.whereType<PreviewBarcodeItem>().length,
        equals(1),
      );
    });

    test('unsupported barcode symbology emits diagnostic', () {
      final data = Uint8List.fromList(latin1.encode('''
SIZE 40 mm,30 mm
BARCODE 10,10,"MSI",40,1,0,2,4,"1"
PRINT 1
'''));
      final result = previewFromBytes(data, protocol: PreviewByteProtocol.tsc);
      expect(
        result.diagnostics.any((d) => d.code == 'unsupported_symbology'),
        isTrue,
      );
    });

    test('BITMAP binary renders PreviewBitmapItem', () {
      final header = latin1.encode('SIZE 40 mm,30 mm\nCLS\nBITMAP 0,0,2,2,0,');
      final payload = Uint8List.fromList([0xFF, 0x00, 0xAA, 0x55]);
      final tail = latin1.encode('\nPRINT 1\n');
      final data = Uint8List.fromList([...header, ...payload, ...tail]);

      final result = previewFromBytes(data, protocol: PreviewByteProtocol.tsc);
      expect(
        result.diagnostics.where(
          (d) => d.code == 'unsupported_visual' && d.command == 'BITMAP',
        ),
        isEmpty,
      );
      expect(
          result.scene!.items.whereType<PreviewBitmapItem>().length, equals(1));
      expect(result.fidelity, PreviewFidelity.partial);
    });

    test('truncated BITMAP payload is unrecoverable framing failure', () {
      final header = latin1.encode('SIZE 40 mm,30 mm\nBITMAP 0,0,10,10,0,');
      final partialPayload = Uint8List(5);
      final data = Uint8List.fromList([...header, ...partialPayload]);
      final result = previewFromBytes(data, protocol: PreviewByteProtocol.tsc);
      expect(result.fidelity, PreviewFidelity.failed);
      expect(result.scene, isNull);
      expect(
        result.diagnostics.any((d) => d.code == 'framing_error'),
        isTrue,
      );
    });

    test('invalid BITMAP dimensions fail without fabricated TEXT', () {
      final data = Uint8List.fromList(
        latin1.encode(
            'SIZE 40 mm,30 mm\nBITMAP 0,0,0,10,0,\nTEXT 1,1,"2",0,1,1,"NO"\n'),
      );
      final result = previewFromBytes(data, protocol: PreviewByteProtocol.tsc);
      expect(result.fidelity, PreviewFidelity.failed);
      expect(result.scene, isNull);
    });

    test('byte immutability of input Uint8List', () {
      final data = Uint8List.fromList(latin1.encode('SIZE 40 mm,30 mm\nCLS\n'));
      final snapshot = Uint8List.fromList(data);
      previewFromBytes(data, protocol: PreviewByteProtocol.tsc);
      expect(data, equals(snapshot));
    });

    test('80x140 mm dimensions at 203 DPI', () {
      final data = Uint8List.fromList(
        latin1.encode('SIZE 80 mm,140 mm\nCLS\nPRINT 1\n'),
      );
      final result = previewFromBytes(data, protocol: PreviewByteProtocol.tsc);
      expect(result.widthDots, closeTo(639, 1));
      expect(result.heightDots, closeTo(1118, 1));
    });

    test('CPCL text and explicit protocol', () {
      const cpcl = '''
! 0 200 200 400 1
PAGE-WIDTH 576
TEXT 4 0 30 40
Item A
BOX 20 20 300 200 2
PRINT
''';
      final result = previewFromBytes(
        Uint8List.fromList(latin1.encode(cpcl)),
        protocol: PreviewByteProtocol.cpcl,
      );
      expect(result.protocol, PreviewByteProtocol.cpcl);
      expect(result.scene!.items.length, greaterThanOrEqualTo(2));
    });

    test('ESC/POS ASCII text', () {
      final data = Uint8List.fromList([
        0x1B,
        0x40,
        ...latin1.encode('Hello receipt'),
        0x0A,
      ]);
      final result =
          previewFromBytes(data, protocol: PreviewByteProtocol.escpos);
      expect(result.protocol, PreviewByteProtocol.escpos);
      expect(result.scene, isNotNull);
      final texts = result.scene!.items.whereType<PreviewTextItem>();
      expect(texts.any((t) => t.text.contains('Hello')), isTrue);
    });

    test('explicit protocol override wins', () {
      final data = Uint8List.fromList(latin1.encode('SIZE 40 mm,30 mm\nCLS\n'));
      final result = previewFromBytes(
        data,
        protocol: PreviewByteProtocol.tsc,
      );
      expect(result.protocol, PreviewByteProtocol.tsc);
      expect(result.scene, isNotNull);
    });

    test('AST LabelBuilder preview unchanged', () {
      final builder = label(const LabelConfig(width: 40, height: 30))
        ..text('Ast', const TextOptions(x: 5, y: 5));
      final svgAst = tsc.preview(builder);
      final svgResolved = renderPreview(builder.resolve(), languageName: 'TSC');
      expect(svgAst, equals(svgResolved));
    });

    test('complete fidelity for mapped TSPL only', () {
      final data = Uint8List.fromList(latin1.encode('''
SIZE 40 mm,30 mm
TEXT 10,20,"2",0,1,1,"Ok"
BOX 10,30,200,120,2
PRINT 1
'''));
      final result = previewFromBytes(data, protocol: PreviewByteProtocol.tsc);
      expect(result.fidelity, PreviewFidelity.complete);
    });

    test('ESC/POS binary params do not emit malformed diagnostics', () {
      final data = Uint8List.fromList([
        0x1B,
        0x40,
        0x1B,
        0x45,
        0x01,
        ...latin1.encode('X'),
      ]);
      final result =
          previewFromBytes(data, protocol: PreviewByteProtocol.escpos);
      expect(
        result.diagnostics.where((d) => d.code == 'malformed'),
        isEmpty,
      );
    });

    test('ESC/POS non-ASCII reported as unsupported_encoding', () {
      final data = Uint8List.fromList([0x1B, 0x40, 0xA0, 0x1B, 0x40]);
      final result =
          previewFromBytes(data, protocol: PreviewByteProtocol.escpos);
      expect(
        result.diagnostics.any((d) => d.code == 'unsupported_encoding'),
        isTrue,
      );
    });

    test('GS v 0 truncated framing fails with null scene', () {
      final data = Uint8List.fromList([
        0x1B,
        0x40,
        ...latin1.encode('Before'),
        0x1D,
        0x76,
        0x30,
        0x00,
        0x04,
        0x00,
        0x10,
        0x00,
        0x01,
      ]);
      final result =
          previewFromBytes(data, protocol: PreviewByteProtocol.escpos);
      expect(result.fidelity, PreviewFidelity.failed);
      expect(result.scene, isNull);
      expect(result.diagnostics.any((d) => d.code == 'framing_error'), isTrue);
    });

    test('blank TSC label is Partial not Failed', () {
      final data = Uint8List.fromList(
        latin1.encode('SIZE 40 mm,30 mm\nPRINT 1\n'),
      );
      final result = previewFromBytes(data, protocol: PreviewByteProtocol.tsc);
      expect(result.fidelity, PreviewFidelity.partial);
      expect(result.scene, isNotNull);
      expect(result.scene!.items, isEmpty);
    });

    test('approximated width prevents Complete fidelity on ESC/POS ASCII', () {
      final data = Uint8List.fromList([0x1B, 0x40, ...latin1.encode('Hi')]);
      final result =
          previewFromBytes(data, protocol: PreviewByteProtocol.escpos);
      expect(result.fidelity, PreviewFidelity.partial);
    });
  });
}
