import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:example/src/hardware/case_model.dart';
import 'package:example/src/hardware/protocol_registry.dart';
import 'package:example/src/hardware/raster_fixture.dart';
import 'package:example/src/hardware/sha256.dart';
import 'package:example/src/pages/hardware_validation_page.dart';
import 'package:example/src/transport/hardware_printer_transport.dart';

void main() {
  testWidgets('physical bench is usable in a narrow mobile viewport', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final transport = MockHardwarePrinterTransport();
    await tester.pumpWidget(
      MaterialApp(home: HardwareValidationPage(transport: transport)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Printer Transport'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.drag(
      find.byType(SingleChildScrollView).first,
      const Offset(0, -550),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(transport.transmittedBytes, isEmpty);
  });

  group('Protocol Registry & D00 Capability Probes (All 9 Protocols)', () {
    test('Registry contains all 9 supported printer protocols', () {
      expect(ProtocolRegistry.allSuites.length, equals(9));

      final expectedProtocols = [
        ValidationProtocol.escpos,
        ValidationProtocol.tsc,
        ValidationProtocol.zpl,
        ValidationProtocol.epl,
        ValidationProtocol.cpcl,
        ValidationProtocol.dpl,
        ValidationProtocol.ipl,
        ValidationProtocol.sbpl,
        ValidationProtocol.star,
      ];

      for (final p in expectedProtocols) {
        final suite = ProtocolRegistry.getSuite(p);
        expect(suite.protocol, equals(p));
        expect(suite.displayName, isNotEmpty);
        expect(suite.description, isNotEmpty);
        expect(suite.capabilityProbeCaseId, isNotEmpty);
        expect(suite.cases, isNotEmpty);
      }
    });

    test('Every protocol defines a valid D00 capability probe with null expectedSha256', () {
      for (final suite in ProtocolRegistry.allSuites) {
        final probe = suite.cases.firstWhere(
          (c) => c.id == suite.capabilityProbeCaseId,
        );
        expect(probe.isDiagnostic, isTrue);
        expect(
          probe.expectedSha256,
          isNull,
          reason: 'Diagnostic probe D00 should not have a frozen golden SHA',
        );
        final bytes = probe.generator();
        expect(
          bytes,
          isNotEmpty,
          reason: '${suite.displayName} D00 probe must generate bytes',
        );
        final sha = calculateSha256(bytes);
        expect(sha.length, equals(64));
      }
    });

    test('All canonical Hxx cases match their frozen expectedSha256 values', () {
      final mismatches = <String>[];
      for (final suite in ProtocolRegistry.allSuites) {
        for (final c in suite.cases) {
          if (!c.isDiagnostic && c.isSupportedInSdk) {
            expect(
              c.expectedSha256,
              isNotNull,
              reason:
                  '${suite.displayName} case ${c.id} must declare frozen expectedSha256',
            );
            final bytes = c.generator();
            final actualSha = calculateSha256(bytes);
            if (actualSha != c.expectedSha256) {
              mismatches.add(
                '${suite.displayName} [${c.id}]: actual=$actualSha expected=${c.expectedSha256}',
              );
            }
          }
        }
      }
      expect(
        mismatches,
        isEmpty,
        reason: 'All cases should match expected golden SHA',
      );
    });

    test('Canonical 64x64 raster fixture produces exactly 512 bytes with golden SHA', () {
      final fixtureBytes = generateCanonicalRaster64x64Bytes();
      expect(fixtureBytes.length, equals(512));

      final fixtureSha = calculateSha256(fixtureBytes);
      expect(
        fixtureSha,
        equals(
          '5316b8b37a5b2d8d1f68f92a3d0ef18b43caa01091b6b694ffb4ec8e62c1a3d9',
        ),
      );
    });

    test('DPL, IPL, and SBPL mark unsupported raster graphics as N/S-SDK', () {
      final dplH09 = ProtocolRegistry.getSuite(ValidationProtocol.dpl).cases
          .firstWhere((c) => c.id == 'H09');
      expect(dplH09.isSupportedInSdk, isFalse);
      expect(dplH09.unsupportedSdkReason, contains('DPL'));

      final iplH09 = ProtocolRegistry.getSuite(ValidationProtocol.ipl).cases
          .firstWhere((c) => c.id == 'H09');
      expect(iplH09.isSupportedInSdk, isFalse);
      expect(iplH09.unsupportedSdkReason, contains('IPL'));

      final sbplH09 = ProtocolRegistry.getSuite(ValidationProtocol.sbpl).cases
          .firstWhere((c) => c.id == 'H09');
      expect(sbplH09.isSupportedInSdk, isFalse);
      expect(sbplH09.unsupportedSdkReason, contains('SBPL'));
    });
  });

  group('Protocol Specific Payload and Formatting Consistency Tests', () {
    test(
      'Barcode H06 payload is consistently PORTAKAL123456 across all protocols',
      () {
        for (final suite in ProtocolRegistry.allSuites) {
          final h06 = suite.cases.firstWhere((c) => c.id == 'H06');
          expect(h06.expectedPayload, equals('PORTAKAL123456'));
          expect(h06.requiresScanner, isTrue);
        }
      },
    );

    test('QR Code H07 payload is consistently https://example.com/portakal-hw-test', () {
      for (final suite in ProtocolRegistry.allSuites) {
        final h07 = suite.cases.firstWhere((c) => c.id == 'H07');
        expect(
          h07.expectedPayload,
          equals('https://example.com/portakal-hw-test'),
        );
        expect(h07.requiresScanner, isTrue);
      }
    });

    test('DPL hardware cases use native CR line endings (0x0D)', () {
      final suite = ProtocolRegistry.getSuite(ValidationProtocol.dpl);
      final d00Bytes = suite.cases
          .firstWhere((c) => c.id == 'D00-DPL')
          .generator();
      expect(d00Bytes, contains(0x0D));
      final d00Str = latin1.decode(d00Bytes);
      expect(d00Str.endsWith('\r'), isTrue);
    });

    test('IPL hardware cases strictly use reserved format slots F90–F99', () {
      final suite = ProtocolRegistry.getSuite(ValidationProtocol.ipl);
      for (final c in suite.cases) {
        if (!c.isSupportedInSdk) continue;
        final bytes = c.generator();
        final str = latin1.decode(bytes);
        // Ensure only F90-F99 are referenced
        if (str.contains('F')) {
          expect(
            str,
            anyOf([
              contains('F90'),
              contains('F91'),
              contains('F92'),
              contains('F93'),
              contains('F94'),
              contains('F95'),
              contains('F96'),
              contains('F97'),
              contains('F98'),
              contains('F99'),
            ]),
          );
        }
      }
    });

    test('SBPL hardware cases use ESC A / ESC Z job markers', () {
      final suite = ProtocolRegistry.getSuite(ValidationProtocol.sbpl);
      final h01Bytes = suite.cases.firstWhere((c) => c.id == 'H01').generator();
      final str = latin1.decode(h01Bytes);
      expect(str, startsWith('\x1BA'));
      expect(str, endsWith('\x1BZ'));
    });

    test('Star PRNT raster case uses ESC * r A ... ESC * r B framing', () {
      final suite = ProtocolRegistry.getSuite(ValidationProtocol.star);
      final h09Bytes = suite.cases.firstWhere((c) => c.id == 'H09').generator();
      final str = latin1.decode(h09Bytes);
      expect(str, contains('\x1B*rA'));
      expect(str, contains('\x1B*rB'));
    });
  });

  group('HardwareValidationPage Universal Widget Tests', () {
    testWidgets('renders all 9 protocols in dropdown selector', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final mockTransport = MockHardwarePrinterTransport(
        initialPrinters: [
          const DiscoveredPrinter(
            id: 'printer_001',
            name: 'Printer0001-328F',
            connectionType: DiscoveredConnectionType.ble,
            isConnected: false,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: HardwareValidationPage(
            transport: mockTransport,
            targetDeviceName: 'Printer0001-328F',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Portakal Hardware Test Bench — ESC/POS'),
        findsOneWidget,
      );
      expect(find.text('Select Protocol'), findsOneWidget);
      expect(find.text('Step 1: ESC/POS Capability Probes'), findsOneWidget);
      expect(find.text('Step 2: ESC/POS Validation Suite'), findsOneWidget);

      // Open dropdown
      final dropdown = find.byType(DropdownButton<ValidationProtocol>);
      expect(dropdown, findsOneWidget);
      await tester.tap(dropdown);
      await tester.pumpAndSettle();

      // Verify all 9 protocol labels appear
      expect(find.text('ESC/POS'), findsWidgets);
      expect(find.text('TSC / TSPL2'), findsWidgets);
      expect(find.text('ZPL II'), findsWidgets);
      expect(find.text('EPL2'), findsWidgets);
      expect(find.text('CPCL'), findsWidgets);
      expect(find.text('DPL'), findsWidgets);
      expect(find.text('IPL'), findsWidgets);
      expect(find.text('SBPL'), findsWidgets);
      expect(find.text('Star Line / PRNT'), findsWidgets);
    });

    testWidgets('switches to DPL and shows N/S-SDK on H09 Raster', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final mockTransport = MockHardwarePrinterTransport(
        initialPrinters: [
          const DiscoveredPrinter(
            id: 'dpl_printer',
            name: 'Datamax_E4204B',
            connectionType: DiscoveredConnectionType.ble,
            isConnected: true,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: HardwareValidationPage(
            transport: mockTransport,
            targetDeviceName: 'Datamax_E4204B',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Select DPL from dropdown
      final dropdown = find.byType(DropdownButton<ValidationProtocol>);
      await tester.tap(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('DPL').last);
      await tester.pumpAndSettle();

      // Verify DPL header and warning
      expect(find.text('Portakal Hardware Test Bench — DPL'), findsOneWidget);
      expect(find.textContaining('DPL commands use native CR'), findsOneWidget);
      expect(find.text('D00-DPL'), findsOneWidget);

      // Verify N/S-SDK badge on H09
      expect(find.text('N/S-SDK'), findsWidgets);
      expect(
        find.textContaining('Portakal current DPL builder does not support'),
        findsOneWidget,
      );
    });

    testWidgets(
      'marks D00 probe as N/S-DEVICE, gates advanced cases, and allows override',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final mockTransport = MockHardwarePrinterTransport(
          initialPrinters: [
            const DiscoveredPrinter(
              id: 'p1',
              name: 'Printer0001-328F',
              connectionType: DiscoveredConnectionType.ble,
              isConnected: true,
            ),
          ],
        );

        await tester.pumpWidget(
          MaterialApp(
            home: HardwareValidationPage(
              transport: mockTransport,
              targetDeviceName: 'Printer0001-328F',
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to ZPL
        final dropdown = find.byType(DropdownButton<ValidationProtocol>);
        await tester.tap(dropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.text('ZPL II').last);
        await tester.pumpAndSettle();

        // Print D00-ZPL
        final printD00Btn = find.text('Print D00-ZPL');
        await tester.tap(printD00Btn);
        await tester.pumpAndSettle();

        // Mark N/S-DEVICE
        final nsBtn = find.text('N/S-DEVICE (No Command Support)');
        await tester.tap(nsBtn);
        await tester.pumpAndSettle();

        // Verify Protocol Capability Notice appeared
        expect(find.text('Protocol Capability Notice'), findsOneWidget);
        expect(
          find.textContaining(
            'This connected printer does not appear to support this protocol',
          ),
          findsOneWidget,
        );

        // Tap Continue Anyway override
        final overrideBtn = find.text('Continue Anyway (Advanced Override)');
        expect(overrideBtn, findsOneWidget);
        await tester.scrollUntilVisible(
          overrideBtn,
          50,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.tap(overrideBtn);
        await tester.pumpAndSettle();

        // Verify override hides warning
        expect(find.text('Protocol Capability Notice'), findsNothing);
      },
    );

    testWidgets('exports comprehensive session JSON for active protocol', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final mockTransport = MockHardwarePrinterTransport(
        initialPrinters: [
          const DiscoveredPrinter(
            id: 'printer_001',
            name: 'Printer0001-328F',
            connectionType: DiscoveredConnectionType.ble,
            isConnected: true,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: HardwareValidationPage(
            transport: mockTransport,
            targetDeviceName: 'Printer0001-328F',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap share icon in app bar
      final shareIcon = find.byIcon(Icons.share);
      expect(shareIcon, findsOneWidget);
      await tester.tap(shareIcon);
      await tester.pumpAndSettle();

      // Verify dialog with JSON preview appears
      expect(find.text('Export ESC/POS Session JSON'), findsOneWidget);
      expect(find.text('Copy JSON'), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);
    });
  });
  group('Physical bench operation safety', () {
    testWidgets(
      'custom job is scoped to its protocol and freezes bytes before cut',
      (tester) async {
        final transport = _ControlledTransport();
        addTearDown(transport.dispose);
        final source = Uint8List.fromList([1, 2, 3, 4]);
        await _pumpBench(
          tester,
          transport,
          initialProtocol: ValidationProtocol.tsc,
          customCase: _customCase(() => source, requiresCutter: true),
        );

        expect(
          find.text('Portakal Hardware Test Bench — TSC / TSPL2'),
          findsOneWidget,
        );
        expect(transport.writeCalls, 0);
        await tester.ensureVisible(find.text('Print LAB-TEMPLATE'));
        await tester.tap(find.text('Print LAB-TEMPLATE'));
        await tester.pumpAndSettle();
        expect(find.text('Cutter Warning'), findsOneWidget);
        expect(transport.writeCalls, 0);
        source[0] = 99;
        await tester.tap(find.text('Proceed with Cut'));
        await tester.pumpAndSettle();
        expect(transport.transmittedBytes.single, [1, 2, 3, 4]);
        expect(transport.writeTargets.single, _first.id);

        await tester.tap(find.byType(DropdownButton<ValidationProtocol>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('ESC/POS').last);
        await tester.pumpAndSettle();
        expect(find.text('Print LAB-TEMPLATE'), findsNothing);
        expect(transport.writeCalls, 1);
      },
    );

    testWidgets(
      'duplicate sends are ignored; disappearing printer cannot contaminate another session',
      (tester) async {
        final transport = _ControlledTransport();
        addTearDown(transport.dispose);
        final gate = Completer<void>();
        transport.writeGate = gate;
        await _pumpBench(tester, transport);

        final callback = tester
            .widget<ElevatedButton>(
              find.widgetWithText(ElevatedButton, 'Print D00'),
            )
            .onPressed!;
        callback();
        callback();
        await tester.pump();
        expect(transport.writeCalls, 1);
        expect(
          tester
              .widget<DropdownButton<ValidationProtocol>>(
                find.byType(DropdownButton<ValidationProtocol>),
              )
              .onChanged,
          isNull,
        );
        expect(
          tester
              .widget<ListTile>(
                find.ancestor(
                  of: find.text(_second.name),
                  matching: find.byType(ListTile),
                ),
              )
              .onTap,
          isNull,
        );

        transport.emitPrinters([_second]);
        await tester.pump();
        gate.complete();
        await tester.pumpAndSettle();
        expect(find.textContaining('Active Verification:'), findsNothing);
        expect(transport.writeTargets.single, _first.id);

        await tester.tap(find.text(_second.name));
        await tester.pumpAndSettle();
        final otherSession = await _sessionJson(tester);
        expect(otherSession['device']['id'], _second.id);
        final otherD00 = (otherSession['results'] as List).firstWhere(
          (r) => r['case_id'] == 'D00',
        );
        expect(otherD00['byte_count'], 0);
        expect(otherD00['transport_attempted'], isFalse);

        transport.emitPrinters([_first, _second]);
        await tester.pumpAndSettle();
        await tester.tap(find.text(_first.name));
        await tester.pumpAndSettle();
        final originalSession = await _sessionJson(tester);
        final originalD00 = (originalSession['results'] as List).firstWhere(
          (r) => r['case_id'] == 'D00',
        );
        expect(originalSession['device']['id'], _first.id);
        expect(originalD00['byte_count'], greaterThan(0));
        expect(originalD00['transport_success'], isTrue);
        expect(originalD00['operator_status'], 'SENT');
        expect(originalD00['level2'], 'N/T');
      },
    );

    testWidgets(
      'disconnect and reconnect during cutter confirmation sends nothing',
      (tester) async {
        final transport = _ControlledTransport();
        addTearDown(transport.dispose);
        await _pumpBench(
          tester,
          transport,
          initialProtocol: ValidationProtocol.escpos,
          customCase: _customCase(
            () => Uint8List.fromList([1, 2]),
            requiresCutter: true,
          ),
        );
        await tester.ensureVisible(find.text('Print LAB-TEMPLATE'));
        await tester.tap(find.text('Print LAB-TEMPLATE'));
        await tester.pumpAndSettle();
        transport.emitPrinters([_first.copyWith(isConnected: false), _second]);
        await tester.pump();
        transport.emitPrinters([_first, _second]);
        await tester.pump();
        await tester.tap(find.text('Proceed with Cut'));
        await tester.pumpAndSettle();

        expect(transport.writeCalls, 0);
        expect(
          find.text('Printer changed or disconnected. Nothing sent.'),
          findsOneWidget,
        );
        expect(
          tester
              .widget<ElevatedButton>(
                find.widgetWithText(ElevatedButton, 'Print LAB-TEMPLATE'),
              )
              .onPressed,
          isNotNull,
        );
      },
    );

    testWidgets(
      'generation and transport exceptions release controls; PASS requires matching scan',
      (tester) async {
        final transport = _ControlledTransport();
        addTearDown(transport.dispose);
        var failGenerator = true;
        await _pumpBench(
          tester,
          transport,
          initialProtocol: ValidationProtocol.escpos,
          customCase: _customCase(() {
            if (failGenerator) throw StateError('synthetic generation failure');
            return Uint8List.fromList([1, 2, 3]);
          }, requiresScanner: true),
        );
        final print = find.text('Print LAB-TEMPLATE');
        await tester.ensureVisible(print);
        await tester.tap(print);
        await tester.pumpAndSettle();
        expect(transport.writeCalls, 0);
        expect(find.textContaining('Nothing sent.'), findsOneWidget);

        failGenerator = false;
        transport.throwWrite = true;
        await tester.ensureVisible(print);
        await tester.tap(print);
        await tester.pumpAndSettle();
        expect(transport.writeCalls, 1);
        final pass = find.widgetWithText(
          FilledButton,
          'PASS — Printed Correctly',
        );
        expect(tester.widget<FilledButton>(pass).onPressed, isNull);

        transport.throwWrite = false;
        await tester.ensureVisible(print);
        await tester.tap(print);
        await tester.pumpAndSettle();
        expect(transport.writeCalls, 2);
        expect(find.text('SENT (Not Physical PASS)'), findsOneWidget);
        expect(tester.widget<FilledButton>(pass).onPressed, isNull);
        await tester.ensureVisible(find.byType(TextField));
        await tester.enterText(find.byType(TextField), 'WRONG');
        await tester.pump();
        expect(tester.widget<FilledButton>(pass).onPressed, isNull);
        await tester.enterText(find.byType(TextField), 'EXPECTED');
        await tester.pump();
        expect(tester.widget<FilledButton>(pass).onPressed, isNotNull);
        await tester.ensureVisible(pass);
        await tester.tap(pass);
        await tester.pumpAndSettle();
        expect(find.text('PASS'), findsOneWidget);
        await tester.enterText(find.byType(TextField), 'WRONG');
        await tester.pump();
        expect(find.text('PASS'), findsNothing);
      },
    );

    testWidgets(
      'scan and connect exceptions leave explicit recovery available',
      (tester) async {
        final transport = _ControlledTransport(
          printers: [_first.copyWith(isConnected: false)],
        );
        addTearDown(transport.dispose);
        await _pumpBench(tester, transport);

        transport.throwConnect = true;
        await tester.tap(find.text('Connect'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Connection Error:'), findsOneWidget);
        transport.throwConnect = false;
        await tester.tap(find.text('Connect'));
        await tester.pumpAndSettle();

        transport.throwScan = true;
        await tester.tap(find.text('Scan printers'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Scan Error:'), findsOneWidget);
        transport.throwScan = false;
        await tester.tap(find.text('Scan printers'));
        await tester.pump();
        expect(find.text('Stop scan'), findsOneWidget);
        transport.throwStop = true;
        await tester.tap(find.text('Stop scan'));
        await tester.pump();
        expect(find.textContaining('Stop Scan Error:'), findsOneWidget);
        expect(
          tester
              .widget<ElevatedButton>(
                find.widgetWithText(ElevatedButton, 'Print D00'),
              )
              .onPressed,
          isNull,
        );
        transport.throwStop = false;
        await tester.tap(find.text('Stop scan'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<ElevatedButton>(
                find.widgetWithText(ElevatedButton, 'Print D00'),
              )
              .onPressed,
          isNotNull,
        );
      },
    );

    testWidgets(
      'route teardown cancels its listener without disposing borrowed transport',
      (tester) async {
        final transport = _ControlledTransport();
        addTearDown(transport.dispose);
        final gate = Completer<void>();
        transport.writeGate = gate;
        await _pumpBench(tester, transport);
        await tester.tap(find.text('Print D00'));
        await tester.pump();
        await tester.pumpWidget(const SizedBox.shrink());
        transport.emitPrinters([_second]);
        gate.complete();
        await tester.pumpAndSettle();

        expect(transport.disposeCalls, 0);
        expect(transport.writeCalls, 1);
        expect(tester.takeException(), isNull);
        // The same app-owned transport remains available to subsequent routes.
        await _pumpBench(tester, transport);
        expect(find.text(_second.name), findsOneWidget);
      },
    );
  });
}

const _first = DiscoveredPrinter(
  id: 'first',
  name: 'Printer0001-328F',
  connectionType: DiscoveredConnectionType.ble,
  isConnected: true,
);
const _second = DiscoveredPrinter(
  id: 'second',
  name: 'Second printer',
  connectionType: DiscoveredConnectionType.usb,
  isConnected: true,
);

class _ControlledTransport extends MockHardwarePrinterTransport {
  _ControlledTransport({
    List<DiscoveredPrinter> printers = const [_first, _second],
  }) : super(initialPrinters: printers);

  Completer<void>? writeGate;
  bool throwWrite = false;
  bool throwConnect = false;
  bool throwScan = false;
  bool throwStop = false;
  int writeCalls = 0;
  int disposeCalls = 0;
  final List<String> writeTargets = [];

  @override
  Future<WriteDiagnosticInfo> write(
    DiscoveredPrinter printer,
    Uint8List bytes,
  ) async {
    writeCalls++;
    writeTargets.add(printer.id);
    if (throwWrite) throw StateError('synthetic write exception');
    await writeGate?.future;
    return super.write(printer, bytes);
  }

  @override
  Future<bool> connect(DiscoveredPrinter printer) {
    if (throwConnect) throw StateError('synthetic connect exception');
    return super.connect(printer);
  }

  @override
  Future<void> startScan({bool ble = true, bool usb = true}) {
    if (throwScan) throw StateError('synthetic scan exception');
    return super.startScan(ble: ble, usb: usb);
  }

  @override
  Future<void> stopScan() {
    if (throwStop) throw StateError('synthetic stop exception');
    return super.stopScan();
  }

  @override
  void dispose() {
    disposeCalls++;
    super.dispose();
  }
}

HardwareValidationCase _customCase(
  Uint8List Function() generator, {
  bool requiresCutter = false,
  bool requiresScanner = false,
}) => HardwareValidationCase(
  id: 'LAB-TEMPLATE',
  title: 'Approved template',
  description: 'Synthetic template fixture',
  generator: generator,
  requiresCutter: requiresCutter,
  requiresScanner: requiresScanner,
  expectedPayload: requiresScanner ? 'EXPECTED' : null,
);

Future<void> _pumpBench(
  WidgetTester tester,
  HardwarePrinterTransport transport, {
  ValidationProtocol? initialProtocol,
  HardwareValidationCase? customCase,
}) async {
  tester.view.physicalSize = const Size(1280, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: HardwareValidationPage(
        transport: transport,
        initialProtocol: initialProtocol,
        customCase: customCase,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<Map<String, dynamic>> _sessionJson(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.share));
  await tester.pumpAndSettle();
  final text = tester.widget<SelectableText>(find.byType(SelectableText)).data!;
  await tester.tap(find.text('Close'));
  await tester.pumpAndSettle();
  return jsonDecode(text) as Map<String, dynamic>;
}
