import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:portakal_core/portakal_core.dart';
import 'package:test/test.dart';

void main() {
  group('PREVIEW-03 bitmap/barcode/QR fidelity', () {
    test('BITMAP spans match compiled round-trip pixel layout', () {
      final payload = Uint8List.fromList([0xF0, 0x0F]);
      final header = latin1.encode('SIZE 40 mm,30 mm\nBITMAP 10,20,1,2,0,');
      final data =
          Uint8List.fromList([...header, ...payload, ...latin1.encode('\n')]);

      final result = previewFromBytes(data, protocol: PreviewByteProtocol.tsc);
      final item = result.scene!.items.whereType<PreviewBitmapItem>().single;
      expect(item.spans.length, equals(2));
      expect(item.spans[0].pixelCount, equals(4));
      expect(item.spans[1].pixelCount, equals(4));
      expect(item.sourceWidth, equals(8));
      expect(item.sourceHeight, equals(2));
    });

    test('BITMAP OR mode draws with compositing diagnostic', () {
      final header = latin1.encode('SIZE 40 mm,30 mm\nBITMAP 0,0,1,1,1,');
      final payload = Uint8List.fromList([0xFF]);
      final data =
          Uint8List.fromList([...header, ...payload, ...latin1.encode('\n')]);

      final result = previewFromBytes(data, protocol: PreviewByteProtocol.tsc);
      expect(
        result.diagnostics.any((d) => d.code == 'unsupported_compositing'),
        isTrue,
      );
      expect(
          result.scene!.items.whereType<PreviewBitmapItem>().length, equals(1));
    });

    test('QRCODE renders matrix preview item', () {
      final script = '''
SIZE 40 mm,30 mm
QRCODE 20,30,H,4,A,0,"https://portakal.dev"
PRINT 1
''';
      final result = previewFromBytes(
        Uint8List.fromList(latin1.encode(script)),
        protocol: PreviewByteProtocol.tsc,
      );
      expect(result.scene!.items.whereType<PreviewQrItem>().length, equals(1));
      expect(
        result.diagnostics.where(
            (d) => d.command == 'QRCODE' && d.code == 'unsupported_visual'),
        isEmpty,
      );
    });

    test('ESC/POS GS v 0 raster becomes PreviewBitmapItem', () {
      final raster = Uint8List.fromList([0xAA, 0x55]);
      final data = Uint8List.fromList([
        0x1B,
        0x40,
        0x1D,
        0x76,
        0x30,
        0x00,
        0x01,
        0x00,
        0x02,
        0x00,
        ...raster,
      ]);
      final result =
          previewFromBytes(data, protocol: PreviewByteProtocol.escpos);
      expect(
          result.scene!.items.whereType<PreviewBitmapItem>().length, equals(1));
    });

    test('ESC/POS GS k Code128 renders barcode item', () {
      final data = Uint8List.fromList([
        0x1B,
        0x40,
        0x1D,
        0x68,
        50,
        0x1D,
        0x77,
        2,
        0x1D,
        0x6B,
        73,
        3,
        ...ascii.encode('ABC'),
      ]);
      final result =
          previewFromBytes(data, protocol: PreviewByteProtocol.escpos);
      expect(result.scene!.items.whereType<PreviewBarcodeItem>().length,
          equals(1));
    });

    test('synthetic 80x140 mm delivery label fixture (UTF-8 Khmer)', () async {
      const khmerTitle = 'ដឹកជញ្ជូន';
      final utf8Line = 'TEXT 20,40,"4",0,1,1,"$khmerTitle"\n';
      final script = StringBuffer()
        ..writeln('SIZE 80 mm,140 mm')
        ..writeln('CLS')
        ..write(utf8Line)
        ..writeln('TEXT 20,90,"3",0,1,1,"Tracking: KH-2026-8842"')
        ..writeln('BOX 15,15,620,1100,3')
        ..writeln('BARCODE 40,950,"128",80,1,0,2,4,"KH20268842"')
        ..writeln(
            'QRCODE 420,900,H,5,A,0,"https://example.com/track/KH20268842"')
        ..writeln('PRINT 1');

      final data = Uint8List.fromList(utf8.encode(script.toString()));
      final result = previewFromBytes(data, protocol: PreviewByteProtocol.tsc);

      expect(result.widthDots, closeTo(639, 1));
      expect(result.heightDots, closeTo(1118, 1));
      expect(result.scene, isNotNull);
      expect(result.scene!.items.whereType<PreviewTextItem>().length,
          greaterThanOrEqualTo(2));
      expect(result.scene!.items.whereType<PreviewBarcodeItem>().length,
          equals(1));
      expect(result.scene!.items.whereType<PreviewQrItem>().length, equals(1));

      final svg = renderPreviewScene(result.scene!);
      expect(svg, contains('svg'));

      final mediaDir = Directory(
        '/cursor/stores/bc-01a2a7e6-dccf-7b56-82be-c674d2064d4b/media',
      );
      if (mediaDir.existsSync()) {
        final out = File(
          '${mediaDir.path}/portakal-preview-03-synthetic-80x140mm.svg',
        );
        await out.writeAsString(svg);
      }
    });
  });

  group('PREVIEW-03 binary preservation', () {
    test('input bytes unchanged after preview with BITMAP payload', () {
      final header = latin1.encode('SIZE 40 mm,30 mm\nBITMAP 0,0,2,1,0,');
      final payload = Uint8List.fromList([0x00, 0x01, 0x7F, 0x80]);
      final data =
          Uint8List.fromList([...header, ...payload, ...latin1.encode('\n')]);
      final snapshot = Uint8List.fromList(data);
      previewFromBytes(data, protocol: PreviewByteProtocol.tsc);
      expect(data, equals(snapshot));
    });
  });
}
