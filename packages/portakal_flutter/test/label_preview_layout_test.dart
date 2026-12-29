import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portakal_flutter/portakal_flutter.dart';

const _scene = PreviewScene(
  widthDots: 200,
  heightDots: 100,
  dpi: 203,
  items: [
    PreviewRectItem(
      x: 0,
      y: 20,
      width: 30,
      height: 60,
      thickness: 0,
      radius: 0,
      isFilled: true,
      color: PreviewColor.black,
    ),
    PreviewRectItem(
      x: 80,
      y: 20,
      width: 40,
      height: 60,
      thickness: 0,
      radius: 0,
      isFilled: true,
      color: PreviewColor.black,
    ),
  ],
);

Finder _insidePreview(Type type) => find.descendant(
      of: find.byType(LabelPreview),
      matching: find.byType(type),
    );

Widget _host(
  PreviewScene scene, {
  required Size size,
  BoxFit fit = BoxFit.contain,
  bool showMeta = true,
  double textScale = 1,
}) =>
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
            child: SizedBox.fromSize(
              size: size,
              child: LabelPreview.scene(
                scene: scene,
                fit: fit,
                showMeta: showMeta,
              ),
            ),
          ),
        ),
      ),
    );

Future<List<int>> _samplePixels(
  WidgetTester tester,
  List<Offset> samples,
) async {
  final pixels = await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      _insidePreview(RepaintBoundary),
    );
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final data =
          (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      return [
        for (final sample in samples)
          data.getUint32(
            (sample.dy.toInt() * image.width + sample.dx.toInt()) * 4,
            Endian.big,
          ),
      ];
    } finally {
      image.dispose();
    }
  });
  return pixels!;
}

void main() {
  testWidgets('scaled center and right text respect their final dot bounds',
      (tester) async {
    for (final align in ['center', 'right']) {
      final scene = PreviewScene.fromBuilder(
        label(const LabelConfig(width: 200, height: 100, unit: Unit.dot)).text(
            'AA\nA',
            TextOptions(x: 20, y: 15, xScale: 2, maxWidth: 100, align: align)),
      );
      await tester.pumpWidget(
          _host(scene, size: const Size(200, 100), showMeta: false));
      // Read actual rendered pixels: ignore the canvas border.
      final samples = [
        for (var y = 5; y < 80; y++)
          for (var x = 5; x < 195; x++) Offset(x.toDouble(), y.toDouble()),
      ];
      final pixels = await _samplePixels(tester, samples);
      final inkXs = [
        for (var i = 0; i < samples.length; i++)
          if (pixels[i] == 0x000000ff) samples[i].dx,
      ]..sort();
      expect(inkXs, isNotEmpty);
      expect(inkXs.first, greaterThanOrEqualTo(20));
      expect(inkXs.last, lessThan(122));
      if (align == 'center') {
        expect((inkXs.first + inkXs.last) / 2, closeTo(70, 3));
      } else {
        expect(inkXs.last, closeTo(119, 3));
      }
    }
  });

  testWidgets('compact QR quiet zone does not hide adjoining label content',
      (tester) async {
    const productId = 'BN000000005360600101P1AL040000000002';
    final result = previewFromBytes(Uint8List.fromList(
      'SIZE 40 mm,30 mm\nQRCODE 15,15,L,5,A,0,"$productId"\nPRINT 1\n'
          .codeUnits,
    ));
    final qr = result.scene!.items.whereType<PreviewQrItem>().single;
    expect(qr.width, 165);
    final scene = PreviewScene(
      widthDots: 320,
      heightDots: 240,
      dpi: 203,
      items: [
        // Paint adjoining content before the QR to detect a white
        // background that wrongly extends into the next column.
        const PreviewRectItem(
          x: 190,
          y: 20,
          width: 8,
          height: 8,
          thickness: 0,
          radius: 0,
          isFilled: true,
          color: PreviewColor.black,
        ),
        qr,
      ],
    );
    await tester.pumpWidget(
      _host(scene, size: const Size(320, 240), showMeta: false),
    );
    expect(
        await _samplePixels(tester, const [
          Offset(17, 17), // outer quiet zone remains white
          Offset(36, 36), // first finder module remains black
          Offset(192, 22), // adjoining content is not erased
        ]),
        [0xffffffff, 0x000000ff, 0x000000ff]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('contain remains aspect-correct with enlarged metadata text',
      (tester) async {
    await tester.pumpWidget(
      _host(_scene, size: const Size(100, 100), textScale: 3),
    );

    expect(tester.getSize(_insidePreview(CustomPaint)), const Size(100, 50));
    expect(find.text('200x100 dots (203 DPI)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tiny preview omits optional metadata instead of overflowing',
      (tester) async {
    await tester.pumpWidget(
      _host(_scene, size: const Size(20, 12), textScale: 4),
    );

    expect(tester.getSize(_insidePreview(CustomPaint)), const Size(20, 10));
    expect(find.text('200x100 dots (203 DPI)'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      _host(_scene, size: const Size(0, 12)),
    );
    expect(_insidePreview(CustomPaint), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide and tall labels stay bounded in a scrollable list',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 40,
              height: 100,
              child: ListView(
                children: const [
                  LabelPreview.scene(scene: _scene),
                  LabelPreview.scene(
                    scene: PreviewScene(
                      widthDots: 20,
                      heightDots: 1000,
                      dpi: 203,
                      items: [],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.drag(find.byType(ListView), const Offset(0, -80));
    await tester.pump();

    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid scenes show an unavailable state without painting',
      (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      for (final dimensions in [
        (0, 100, 203),
        (200, 0, 203),
        (200, 100, 0),
        (-200, 100, 203),
      ]) {
        await tester.pumpWidget(
          _host(
            PreviewScene(
              widthDots: dimensions.$1,
              heightDots: dimensions.$2,
              dpi: dimensions.$3,
              items: const [],
            ),
            size: const Size(100, 100),
          ),
        );
        expect(find.text('Preview unavailable'), findsOneWidget);
        expect(_insidePreview(CustomPaint), findsNothing);
        expect(
          tester.getSemantics(find.byType(LabelPreview)).label,
          contains('invalid label dimensions or DPI'),
        );
        expect(tester.takeException(), isNull);
      }
    } finally {
      // Flutter verifies active semantics handles before addTearDown runs.
      semantics.dispose();
    }
  });

  testWidgets('cover crops instead of squeezing; fit changes repaint',
      (tester) async {
    // Left bar at x=0..30 is outside the centered 100-dot cover crop.
    await tester.pumpWidget(
      _host(
        _scene,
        size: const Size(100, 100),
        showMeta: false,
        fit: BoxFit.cover,
      ),
    );
    expect(tester.getSize(_insidePreview(CustomPaint)), const Size(100, 100));
    expect(
      await _samplePixels(tester, const [Offset(10, 50), Offset(35, 50)]),
      [0xffffffff, 0x000000ff],
    );

    // Same scene and viewport: only fit changes. Fill includes the left bar
    // at x=0..15 and puts the central bar at x=40..60.
    await tester.pumpWidget(
      _host(
        _scene,
        size: const Size(100, 100),
        showMeta: false,
        fit: BoxFit.fill,
      ),
    );
    expect(
      await _samplePixels(tester, const [Offset(10, 50), Offset(35, 50)]),
      [0x000000ff, 0xffffffff],
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('all BoxFit values tolerate constrained and scrolling previews',
      (tester) async {
    for (final fit in BoxFit.values) {
      await tester.pumpWidget(
        _host(_scene, size: const Size(30, 40), fit: fit),
      );
      final size = tester.getSize(_insidePreview(CustomPaint));
      expect(size.width, lessThanOrEqualTo(30));
      expect(size.height, lessThanOrEqualTo(22));
      expect(tester.takeException(), isNull);
    }
  });
}
