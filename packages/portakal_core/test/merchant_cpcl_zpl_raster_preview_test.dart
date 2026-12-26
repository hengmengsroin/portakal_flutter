import 'dart:convert';
import 'dart:typed_data';

import 'package:portakal_core/portakal_core.dart';
import 'package:test/test.dart';

Uint8List _bytes(String value) => Uint8List.fromList(ascii.encode(value));

Set<int> _ink(PreviewScene scene) => {
      for (final item in scene.items.whereType<PreviewBitmapItem>())
        for (final span in item.spans)
          for (var i = 0; i < span.pixelCount; i++)
            (item.y.toInt() + span.y) * scene.widthDots +
                item.x.toInt() +
                span.xStart +
                i,
    };

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();

void main() {
  group('Merchant raster reconstruction', () {
    const width = 640;
    const height = 1120;
    const rowBytes = width ~/ 8;
    final raster = Uint8List(rowBytes * height);
    // Sparse black ink with interior white gaps, spanning the same
    // 256-row bands used by Thnam's full raster encoder.
    for (var y = 0; y < height; y++) {
      if (y % 7 == 0) {
        raster[y * rowBytes + 2] = 0x81;
        raster[y * rowBytes + 51] = 0x0a;
        raster[y * rowBytes + 57] = 0x0d;
      }
    }
    final expected = <int>{
      for (var y = 0; y < height; y++)
        for (var x = 0; x < width; x++)
          if ((raster[y * rowBytes + x ~/ 8] & (0x80 >> (x % 8))) != 0)
            y * width + x,
    };

    for (final binary in [false, true]) {
      test('CPCL ${binary ? 'CG' : 'EG'} full-size dot parity', () {
        final bytes = BytesBuilder()
          ..add(_bytes('! 0 200 200 $height 1\r\nPAGE-WIDTH $width\r\n'));
        for (var y = 0; y < height; y += 256) {
          final rows = (height - y).clamp(1, 256).toInt();
          final band = raster.sublist(y * rowBytes, (y + rows) * rowBytes);
          final cmd = binary ? 'CG' : 'EG';
          bytes.add(_bytes('$cmd $rowBytes $rows 0 $y '));
          bytes.add(binary ? band : _bytes(_hex(band)));
          bytes.add(_bytes('\r\n'));
        }
        bytes.add(_bytes('FORM\r\nPRINT\r\n'));
        final job = bytes.takeBytes();
        final snapshot = Uint8List.fromList(job);
        final result = previewFromBytes(job);
        expect(result.protocol, PreviewByteProtocol.cpcl);
        expect(result.fidelity, PreviewFidelity.complete);
        expect(result.widthDots, width);
        expect(result.heightDots, height);
        expect(_ink(result.scene!), expected);
        expect(job, snapshot);
      });
    }

    test('CPCL compact cropped bands preserve the merchant full canvas', () {
      final job = BytesBuilder()
        ..add(_bytes('! 0 200 200 $height 1\r\nPAGE-WIDTH $width\r\n'));
      // Exact sparse row crops, including leading and trailing zero bytes
      // between the leftmost and rightmost ink.
      for (var y = 0; y < height; y += 7) {
        final start = y * rowBytes + 2;
        final payload = raster.sublist(start, y * rowBytes + 58);
        job.add(_bytes('CG 56 1 16 $y '));
        job.add(payload);
        job.add(_bytes('\r\n'));
      }
      job.add(_bytes('FORM\r\nPRINT\r\n'));
      final result = previewFromBytes(job.takeBytes());
      expect(result.fidelity, PreviewFidelity.complete);
      expect(_ink(result.scene!), expected);
    });

    test('CPCL binary command-like bytes are never parsed as commands', () {
      final payload = _bytes(' \r\nPRINT\r\nTEXT 4 0 0 0');
      final job = Uint8List.fromList([
        ..._bytes('! 0 200 200 40 1\nPAGE-WIDTH 256\n'
            'BOX 0 0 10 10 1\nCG ${payload.length} 1 3 4 '),
        ...payload,
        ..._bytes('\r\nLINE 0 5 10 5 1\nPRINT\n'),
      ]);
      final result = parseCPCLFromBytes(job);
      expect(result.unrecoverableFramingError, isFalse);
      expect(result.elements.map((e) => e.type), ['box', 'image', 'line']);
      expect((result.elements[1] as ImageElement).bitmap.data, payload);
      expect(result.scannedText, isNot(contains('TEXT')));
      expect(RegExp('PRINT').allMatches(result.scannedText).length, 1);
    });

    test('CPCL malformed or unsupported graphics fail closed', () {
      for (final command in [
        'CG 0 1 0 0 A\n',
        'CG 2 1 0 0 A\n',
        'CG 1 1 0 0 AB\n',
        'EG 1 1 0 0 GG\n',
        'EG 2 1 0 0 AA\n',
        'EG 1 1 0 0 AAAA\n',
        'CG 999 65535 0 0 A\n',
        'VCG 1 1 0 0 A\n',
        'VCOMPRESSED-GRAPHICS 1 1 0 0 A\n',
      ]) {
        final result = previewFromBytes(_bytes(
          '! 0 200 200 80 1\nPAGE-WIDTH 80\n'
          'BOX 0 0 10 10 1\n${command}LINE 0 0 5 5 1\nPRINT\n',
        ));
        expect(result.fidelity, PreviewFidelity.failed, reason: command);
        expect(result.scene, isNull, reason: command);
        expect(
            result.diagnostics.any((d) => d.code == 'framing_error'), isTrue);
      }
    });

    for (final compact in [false, true]) {
      test('ZPL ${compact ? 'compact' : 'full'} 640x1120 dot parity', () {
        final job = StringBuffer('^XA\r\n^PW$width^LL$height^LH0,0\r\n');
        for (var y = 0; y < height; y += 256) {
          final rows = (height - y).clamp(1, 256).toInt();
          final count = rows * rowBytes;
          job.write('^FO0,$y^GFA,$count,$count,$rowBytes,');
          for (var row = 0; row < rows; row++) {
            final start = (y + row) * rowBytes;
            final end = start + rowBytes;
            var last = end;
            if (compact) {
              while (last > start && raster[last - 1] == 0) {
                last--;
              }
            }
            job.write(_hex(raster.sublist(start, last)));
            if (last < end) job.write(',');
          }
          job.writeln('^FS');
        }
        job.write('^PQ1^XZ\r\n');
        final bytes = _bytes(job.toString());
        final snapshot = Uint8List.fromList(bytes);
        final result = previewFromBytes(bytes);
        expect(result.protocol, PreviewByteProtocol.zpl);
        expect(result.fidelity, PreviewFidelity.partial); // assumed DPI
        expect(result.widthDots, width);
        expect(result.heightDots, height);
        expect(_ink(result.scene!), expected);
        expect(bytes, snapshot);
      });
    }

    test('ZPL compact bands preserve non-zero origin and blank rows', () {
      final result = previewFromBytes(_bytes(
        '^XA^PW32^LL16^LH0,0^FO8,5^GFA,6,6,2,81,,0D,^FS^PQ1^XZ',
      ));
      expect(result.scene, isNotNull);
      expect(_ink(result.scene!),
          {5 * 32 + 8, 5 * 32 + 15, 7 * 32 + 12, 7 * 32 + 13, 7 * 32 + 15});
    });

    test('ZPL rejects malformed sizes, payloads, state and job boundaries', () {
      for (final body in [
        '^FO0,0^GFA,2,2,2,AA^FS',
        '^FO0,0^GFA,2,2,2,AAAA00^FS',
        '^FO0,0^GFA,2,2,3,AAAA^FS',
        '^FO0,0^GFA,1,2,1,AA55^FS',
        '^FO0,0^GFA,1,1,1,:Z64:AAA^FS',
        '^FO0,0^GFB,1,1,1,A^FS',
        '^FO0,0^GFA,1,1,1,^FO10,10^FS',
        '^FO0,0^GFA,1,1,1,AA',
        '^FO33,0^GFA,1,1,1,AA^FS',
        '^FO0,0^GFA,1,1,1,AA^FS^FR',
        '^FO0,0^GFA,1,1,1,AA^FS^XZ^XA',
      ]) {
        final result = previewFromBytes(_bytes(
          '^XA^PW32^LL16^LH0,0$body^XZ',
        ));
        expect(result.fidelity, PreviewFidelity.failed, reason: body);
        expect(result.scene, isNull, reason: body);
      }
    });
  });
}
