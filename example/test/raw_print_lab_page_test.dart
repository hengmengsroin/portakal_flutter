import 'dart:typed_data';

import 'package:example/src/examples/example_case.dart';
import 'package:example/src/pages/raw_print_lab_page.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portakal_core/portakal_core.dart' hide Column;

Future<void> _largeViewport(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(900, 1900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

void main() {
  testWidgets('custom profile drives exact geometry through the actual lab',
      (tester) async {
    await _largeViewport(tester);
    const profile = PrinterProfile(
      name: 'Calibrated test head',
      vendor: 'Virtual',
      language: 'tsc',
      paperWidth: 80,
      dotsPerLine: 640,
      dpi: 203,
      dotsPerMm: 8,
      tsplBitmapInverted: true,
      chunkSize: 128,
      features: PrinterFeatures(),
    );
    final bytes = Uint8List.fromList([
      ...'SIZE 80 mm,140 mm\nBITMAP 0,0,1,1,0,'.codeUnits,
      0x7f,
      ...'\nPRINT 1\n'.codeUnits,
    ]);
    await tester.pumpWidget(MaterialApp(home: RawPrintLabPage(
      initialBytes: bytes,
      initialProtocol: ExampleProtocol.tsc,
      initialProfile: profile,
    )));
    expect(find.text('640 × 1120 dots, 203 DPI'), findsOneWidget);
    expect(find.text('Calibrated test head'), findsOneWidget);
    expect(find.textContaining('1 write • 0 ms minimum pacing'), findsOneWidget);
    await tester.tap(find.text('Layout and barcode diagnostics'));
    await tester.pumpAndSettle();
    expect(find.textContaining('embedded barcodes cannot be assessed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('loaded template simulates without a physical transport', (
    tester,
  ) async {
    await _largeViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: RawPrintLabPage(
          initialBytes: Uint8List.fromList([0x1b, 0x40, 0x41, 0x0a]),
          initialProtocol: ExampleProtocol.escpos,
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('lab_simulate')));
    await tester.pumpAndSettle();

    expect(find.text('Virtual sink accepted the job.'), findsOneWidget);
    expect(find.text('Virtual bytes received: 4 / 4'), findsOneWidget);
    expect(
      find.textContaining('simulated, not hardware verified'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('lost acknowledgement displays uncertainty without auto replay', (
    tester,
  ) async {
    await _largeViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: RawPrintLabPage(
          initialBytes: Uint8List.fromList([0x1b, 0x40, 0x41]),
          initialProtocol: ExampleProtocol.escpos,
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('lab_failure_mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lost acknowledgement after first chunk').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('lab_simulate')));
    await tester.pumpAndSettle();

    expect(find.textContaining('No automatic replay'), findsOneWidget);
    expect(find.text('Acknowledged: 0 • Writes: 1'), findsOneWidget);
    final simulate = tester.widget<FilledButton>(
      find.byKey(const Key('lab_simulate')),
    );
    expect(simulate.onPressed, isNotNull);
  });

  testWidgets('pending malformed hex blocks reuse of the previous job', (
    tester,
  ) async {
    await _largeViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: RawPrintLabPage(
          initialBytes: Uint8List.fromList([0x1b, 0x40, 0x41]),
        ),
      ),
    );
    await tester.enterText(find.byKey(const Key('lab_hex_input')), '1b 4');
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('lab_simulate')))
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const Key('lab_load_hex')));
    await tester.pumpAndSettle();
    expect(find.text('Enter complete hexadecimal byte pairs.'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const Key('lab_save_binary')))
          .onPressed,
      isNull,
    );

    await tester.enterText(
      find.byKey(const Key('lab_hex_input')),
      '1b 40 41 00',
    );
    await tester.tap(find.byKey(const Key('lab_load_hex')));
    await tester.pumpAndSettle();
    expect(find.text('4 bytes'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('lab_simulate')))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('file import and binary export preserve exact bytes', (
    tester,
  ) async {
    await _largeViewport(tester);
    final bytes = Uint8List.fromList([0x1b, 0x40, 0x00, 0xff, 0x80]);
    Uint8List? saved;
    String? filename;
    await tester.pumpWidget(
      MaterialApp(
        home: RawPrintLabPage(
          filePicker: () async =>
              XFile.fromData(bytes, path: 'merchant.bin', name: 'merchant.bin'),
          fileSaver: (name, payload, mime) async {
            filename = name;
            saved = Uint8List.fromList(payload);
            expect(mime, 'application/octet-stream');
            return '/test/$name';
          },
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('lab_import_file')));
    await tester.pumpAndSettle();
    expect(find.text('Loaded: merchant.bin'), findsOneWidget);
    await tester.tap(find.byKey(const Key('lab_save_binary')));
    await tester.pumpAndSettle();
    expect(filename, 'print_job.bin');
    expect(saved, bytes);
  });

  testWidgets('rejected file cannot leave a previous payload enabled',
      (tester) async {
    await _largeViewport(tester);
    await tester.pumpWidget(MaterialApp(
      home: RawPrintLabPage(
        initialBytes: Uint8List.fromList([0x1b, 0x40, 0x41]),
        filePicker: () async => XFile.fromData(Uint8List(0), name: 'empty.bin'),
      ),
    ));
    await tester.tap(find.byKey(const Key('lab_import_file')));
    await tester.pumpAndSettle();
    expect(find.textContaining('File must contain 1 byte to 2 MiB'),
        findsOneWidget);
    expect(find.byKey(const Key('lab_simulate')), findsNothing);
    expect(find.byKey(const Key('lab_save_binary')), findsNothing);
  });

  testWidgets(
    'unsupported raw protocol reports limitation and disables SVG export',
    (tester) async {
      await _largeViewport(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: RawPrintLabPage(
            initialBytes: Uint8List.fromList([0x5e, 0x58, 0x41]),
            initialProtocol: ExampleProtocol.epl,
          ),
        ),
      );
      expect(
        find.text('Raw preview is not supported for this protocol yet.'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<OutlinedButton>(find.byKey(const Key('lab_save_svg')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<OutlinedButton>(find.byKey(const Key('lab_save_binary')))
            .onPressed,
        isNotNull,
      );
    },
  );
}
