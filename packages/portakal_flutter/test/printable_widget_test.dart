import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portakal_flutter/portakal_flutter.dart';

Widget _source(GlobalKey key, double height, {Color color = Colors.black}) =>
    Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: RepaintBoundary(
          key: key,
          child: SizedBox(
            width: 16,
            height: height,
            child: Stack(
              children: [
                Positioned(
                    left: 1,
                    top: 1,
                    width: 3,
                    height: 3,
                    child: ColoredBox(color: color)),
                Positioned(
                    right: 0,
                    bottom: 0,
                    width: 2,
                    height: 1,
                    child: ColoredBox(color: color)),
                const Positioned(
                    left: 0,
                    top: 8,
                    width: 2,
                    height: 2,
                    child: ColoredBox(color: Color(0x40000000))),
              ],
            ),
          ),
        ),
      ),
    );

Set<(int, int)> _rasterInk(MonochromeBitmap bitmap) => {
      for (var y = 0; y < bitmap.height; y++)
        for (var x = 0; x < bitmap.width; x++)
          if (bitmap.data[y * bitmap.bytesPerRow + x ~/ 8] &
                  (0x80 >> (x % 8)) !=
              0)
            (x, y),
    };

Set<(int, int)> _sceneInk(PreviewScene scene) => {
      for (final item in scene.items.whereType<PreviewBitmapItem>())
        for (final span in item.spans)
          for (var x = span.targetX.toInt();
              x < span.targetX + span.targetWidth;
              x++)
            (x, span.targetY.toInt()),
    };

PrinterProfile _profile(
        PrintableWidgetJob job, PreviewByteProtocol protocol, bool inverted) =>
    PrinterProfile(
      name: 'Test',
      vendor: 'Fixture',
      language: protocol.name,
      paperWidth: job.widthDots ~/ 8,
      dotsPerLine: job.widthDots,
      dpi: job.dpi,
      dotsPerMm: 8,
      tsplBitmapInverted: inverted,
      features: const PrinterFeatures(),
    );

void main() {
  testWidgets('calibrated 203/300 DPI jobs ignore screen pixel ratio',
      (tester) async {
    final key = GlobalKey();
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
            child: RepaintBoundary(
                key: key,
                child: const SizedBox(
                    width: 240,
                    height: 100,
                    child: ColoredBox(color: Colors.black))))));
    for (final (width, dpi) in [(576, 203), (864, 300)]) {
      final job = (await tester.runAsync(
          () => capturePrintableWidget(key, widthDots: width, dpi: dpi)))!;
      expect(job.widthDots, width);
      expect(job.heightDots, width * 100 ~/ 240);
      expect(job.dpi, dpi);
      expect(job.bitmap.data.length, width ~/ 8 * job.heightDots);
    }
  });

  for (final (name, height) in [
    ('delivery', 150.0),
    ('invoice', 170.0),
    ('prescription', 40.0),
    ('product', 25.0),
  ]) {
    testWidgets(
        '$name: captured once at exact width, four protocol pixel parity',
        (tester) async {
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetDevicePixelRatio);
      final key = GlobalKey();
      await tester.pumpWidget(_source(key, height));
      final job = (await tester.runAsync(() => capturePrintableWidget(
            key,
            widthDots: 32,
            heightDots: (height * 2).round() + 2,
          )))!;
      expect(job.widthDots, 32);
      expect(job.heightDots, (height * 2).round() + 2);
      final expected = _rasterInk(job.bitmap);
      expect(expected, contains((2, 2)));
      expect(expected, contains((31, (height * 2).round() - 1)));
      expect(expected, isNot(contains((0, 16)))); // translucent on white
      expect(
          expected, isNot(contains((31, job.heightDots - 1)))); // white padding
      expect(() => job.bitmap.data[0] = 255, throwsUnsupportedError);
      for (final protocol in PreviewByteProtocol.values) {
        for (final inverted
            in protocol == PreviewByteProtocol.tsc ? [false, true] : [false]) {
          final bytes = job.compile(protocol, tsplBitmapInverted: inverted);
          final result = previewFromBytes(bytes,
              protocol: protocol,
              printerProfile: _profile(job, protocol, inverted));
          expect(result.scene, isNotNull,
              reason: '$protocol: ${result.diagnostics}');
          expect(_sceneInk(result.scene!), expected,
              reason: '$protocol $inverted');
        }
      }
      // Changing the live source cannot mutate the approved raster.
      await tester.pumpWidget(_source(key, height, color: Colors.white));
      expect(_rasterInk(job.bitmap), expected);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('reject clipped media, oversized capture and unmounted source',
      (tester) async {
    final key = GlobalKey();
    await tester.pumpWidget(_source(key, 50));
    await expectLater(
        capturePrintableWidget(key, widthDots: 31), throwsArgumentError);
    await expectLater(
        capturePrintableWidget(key, widthDots: 32, heightDots: 25),
        throwsStateError);
    await expectLater(capturePrintableWidget(key, widthDots: 32, maxPixels: 50),
        throwsStateError);
    await tester.pumpWidget(const SizedBox.shrink());
    await expectLater(
        capturePrintableWidget(key, widthDots: 32), throwsStateError);
  });

  testWidgets('image preview releases old snapshot and fits a narrow viewport',
      (tester) async {
    final key = GlobalKey();
    await tester.pumpWidget(_source(key, 25));
    final job = (await tester
        .runAsync(() => capturePrintableWidget(key, widthDots: 32)))!;
    await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
            child: SizedBox(
                width: 20,
                height: 40,
                child: PrintableWidgetPreview(job: job)))));
    await tester.runAsync(() async {
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        if (tester.widget<RawImage>(find.byType(RawImage)).image != null) break;
      }
    });
    await tester.pump();
    final preview = tester.widget<RawImage>(find.byType(RawImage));
    expect(preview.image, isNotNull);
    expect(preview.image!.width, 32);
    expect(preview.image!.height, job.heightDots);
    final pixelBytes =
        (await tester.runAsync(() => preview.image!.toByteData()))!;
    expect(pixelBytes.getUint32((2 * 32 + 2) * 4, Endian.big), 0x000000ff);
    expect(pixelBytes.getUint32(0, Endian.big), 0xffffffff);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}
