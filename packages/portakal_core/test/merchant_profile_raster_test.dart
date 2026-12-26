import 'dart:convert';
import 'dart:typed_data';

import 'package:portakal_core/portakal_core.dart';
import 'package:test/test.dart';

Uint8List _ascii(String s) => Uint8List.fromList(ascii.encode(s));
String _hex(Iterable<int> data) =>
    data.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();

PrinterProfile _profile(
  String protocol,
  int width, {
  int dpi = 203,
  double? pitch = 8,
  bool? inverted,
  double? heightMm,
}) =>
    PrinterProfile(
      name: 'Synthetic merchant printer',
      vendor: 'Virtual',
      language: protocol,
      paperWidth: (width / 8).ceil(),
      dotsPerLine: width,
      dpi: dpi,
      dotsPerMm: pitch,
      paperHeightMm: heightMm,
      tsplBitmapInverted: inverted,
      connectionKind: PrinterConnectionKind.bluetoothLowEnergy,
      chunkSize: 512,
      chunkDelayMs: 0,
      speed: 4,
      density: 8,
      features: const PrinterFeatures(),
    );

Set<int> _pixels(PreviewScene scene) => {
      for (final image in scene.items.whereType<PreviewBitmapItem>())
        for (final span in image.spans)
          for (var x = 0; x < span.pixelCount; x++)
            (image.y.toInt() + span.y) * scene.widthDots +
                image.x.toInt() +
                span.xStart +
                x,
    };

Uint8List _tspl(int width, int height, Uint8List payload,
    {bool inverted = false}) {
  return Uint8List.fromList([
    ..._ascii(
        'SIZE ${width ~/ 8} mm,${height ~/ 8} mm\r\nDIRECTION 0,0\r\nCLS\r\n'
        'BITMAP 0,0,${width ~/ 8},$height,0,'),
    for (final value in payload) inverted ? value ^ 255 : value,
    ..._ascii('\r\nPRINT 1,1\r\n'),
  ]);
}

void main() {
  test('explicit profile preserves 640x1120 exact TSPL geometry and polarity',
      () {
    final raster = Uint8List(80 * 1120);
    raster[0] = 0x80;
    raster[raster.length - 1] = 1;
    final normal = _tspl(640, 1120, raster);
    final inverse = _tspl(640, 1120, raster, inverted: true);
    final copy = Uint8List.fromList(inverse);
    final legacy = previewFromBytes(normal);
    expect(legacy.widthDots, 639);
    final a = previewFromBytes(normal,
        printerProfile: _profile('tsc', 640, inverted: false));
    final b = previewFromBytes(inverse,
        printerProfile: _profile('tsc', 640, inverted: true));
    expect(a.widthDots, 640);
    expect(a.heightDots, 1120);
    expect(a.dpi, 203);
    expect(_pixels(a.scene!), {0, 640 * 1120 - 1});
    expect(_pixels(b.scene!), _pixels(a.scene!));
    expect(inverse, copy);
    expect(
        previewFromBytes(normal, printerProfile: _profile('tsc', 640))
            .diagnostics
            .any((d) => d.message.contains('polarity is not confirmed')),
        isTrue);
  });

  test('300 DPI and custom pitch are explicit; dot units remain exact', () {
    for (final config in [
      (300, 12.0, 960, 1680),
      (300, 11.8, 944, 1652),
      (203, 8.0, 640, 1120),
    ]) {
      final result = previewFromBytes(_ascii('SIZE 80 mm,140 mm\nPRINT 1'),
          printerProfile:
              _profile('tsc', 2000, dpi: config.$1, pitch: config.$2));
      expect(result.widthDots, config.$3);
      expect(result.heightDots, config.$4);
      expect(result.dpi, config.$1);
      final dotResult = previewFromBytes(
          _ascii('SIZE 640 dot,1120 dot\nPRINT 1'),
          printerProfile:
              _profile('tsc', 2000, dpi: config.$1, pitch: config.$2));
      expect(dotResult.widthDots, 640);
      expect(dotResult.heightDots, 1120);
    }
  });

  test('wrong protocol, nonfinite pitch, invalid size fail closed', () {
    final bytes = _ascii('SIZE 80 mm,140 mm\nPRINT 1');
    for (final profile in [
      _profile('escpos', 576),
      _profile('tsc', 640, pitch: double.nan),
      _profile('tsc', 640, pitch: 0),
    ]) {
      final result = previewFromBytes(bytes, printerProfile: profile);
      expect(result.fidelity, PreviewFidelity.failed);
      expect(result.scene, isNull);
    }
    final result = previewFromBytes(_ascii('SIZE NaN mm,140 mm\nPRINT 1'),
        printerProfile: _profile('tsc', 640));
    expect(result.fidelity, PreviewFidelity.failed);
    expect(result.scene, isNull);
  });

  test('configured printable width and fixed height diagnose clipping', () {
    final result = previewFromBytes(_ascii('SIZE 80 mm,140 mm\nPRINT 1'),
        printerProfile: _profile('tsc', 576, heightMm: 100));
    expect(result.widthDots, 640);
    expect(
        result.diagnostics
            .where((d) => d.message.contains('hardware may clip'))
            .length,
        2);
  });

  group('Representative merchant raster fixtures across four protocols', () {
    // Synthetic images and dimensions only; no customer or prescription data.
    // Wire formats match the merchant full/compact raster paths.
    for (final fixture in [
      ('delivery', 640, 1120),
      ('invoice', 576, 1600),
      ('prescription', 400, 240),
      ('product', 320, 160),
    ]) {
      final name = fixture.$1;
      final width = fixture.$2;
      final height = fixture.$3;
      final bpr = width ~/ 8;
      final pixels = Uint8List(bpr * height);
      for (var y = 0; y < height; y += 11) {
        pixels[y * bpr] = 0x81;
        pixels[y * bpr + 2] = 0x0A;
        pixels[y * bpr + 3] = 0x0D;
      }
      final expected = <int>{
        for (var y = 0; y < height; y++)
          for (var x = 0; x < width; x++)
            if ((pixels[y * bpr + x ~/ 8] & (0x80 >> (x % 8))) != 0)
              y * width + x,
      };
      for (final protocol in ['tsc', 'cpcl', 'zpl', 'escpos']) {
        for (final compact in [false, true]) {
          test('$name $protocol ${compact ? 'compact' : 'full'} ink parity',
              () {
            final builder = BytesBuilder();
            switch (protocol) {
              case 'tsc':
                builder.add(_ascii(
                    'SIZE ${width ~/ 8} mm,${height ~/ 8} mm\r\nCLS\r\n'));
              case 'cpcl':
                builder.add(
                    _ascii('! 0 200 200 $height 1\r\nPAGE-WIDTH $width\r\n'));
              case 'zpl':
                builder.add(_ascii('^XA\r\n^PW$width^LL$height^LH0,0\r\n'));
              case 'escpos':
                builder.add([0x1b, 0x40, 0x1b, 0x61, 0]);
            }
            // Normal bands of 256 rows, compact fixed labels crop trailing
            // white bytes and skip blank rows. Receipt stripes always retain
            // row advance and x=0, trimming only trailing white bytes.
            final step = compact ? 1 : 256;
            for (var y = 0; y < height; y += step) {
              final rows = (height - y).clamp(1, step).toInt();
              final raw = pixels.sublist(y * bpr, (y + rows) * bpr);
              var rowBytes = bpr;
              final blank = raw.every((byte) => byte == 0);
              if (compact && blank && protocol != 'escpos') continue;
              if (compact) {
                while (rowBytes > 1 && raw[rowBytes - 1] == 0) {
                  rowBytes--;
                }
                // Retain an extra trailing white byte for ZPL comma padding.
                if (protocol == 'zpl' && rowBytes < bpr) rowBytes++;
              }
              final payload = compact ? raw.sublist(0, rowBytes) : raw;
              final count = payload.length;
              switch (protocol) {
                case 'tsc':
                  builder.add(_ascii('BITMAP 0,$y,$rowBytes,$rows,0,'));
                  builder.add([
                    for (final value in payload) compact ? value ^ 255 : value,
                  ]);
                  builder.add(_ascii('\r\n'));
                case 'cpcl':
                  builder.add(
                      _ascii('${compact ? 'CG' : 'EG'} $rowBytes $rows 0 $y '));
                  builder.add(compact ? payload : _ascii(_hex(payload)));
                  builder.add(_ascii('\r\n'));
                case 'zpl':
                  builder.add(_ascii('^FO0,$y^GFA,$count,$count,$rowBytes,'));
                  if (compact && payload.last == 0) {
                    var last = payload.length;
                    while (last > 0 && payload[last - 1] == 0) {
                      last--;
                    }
                    builder.add(_ascii('${_hex(payload.take(last))},'));
                  } else {
                    builder.add(_ascii(_hex(payload)));
                  }
                  builder.add(_ascii('^FS\r\n'));
                case 'escpos':
                  builder.add([
                    0x1d,
                    0x76,
                    0x30,
                    0,
                    rowBytes & 255,
                    rowBytes >> 8,
                    rows & 255,
                    rows >> 8
                  ]);
                  builder.add(payload);
              }
            }
            switch (protocol) {
              case 'tsc':
                builder.add(_ascii('PRINT 1,1\r\n'));
              case 'cpcl':
                builder.add(_ascii('FORM\r\nPRINT\r\n'));
              case 'zpl':
                builder.add(_ascii('^PQ1^XZ\r\n'));
              case 'escpos':
                builder.add([0x0a, 0x0a, 0x1d, 0x56, 0]);
            }
            final job = builder.takeBytes();
            final copy = Uint8List.fromList(job);
            final result = previewFromBytes(job,
                printerProfile: _profile(protocol, width,
                    dpi: protocol == 'cpcl' ? 200 : 203,
                    inverted: compact && protocol == 'tsc'));
            expect(result.scene, isNotNull);
            expect(result.effectiveWidthDots, width);
            expect(result.effectiveHeightDots,
                protocol == 'escpos' && height < 400 ? 400 : height);
            expect(_pixels(result.scene!), expected);
            expect(job, copy);
          });
        }
      }
    }
  });
}
