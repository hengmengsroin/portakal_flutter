import 'dart:convert';
import 'dart:typed_data';

import 'package:portakal_core/portakal_core.dart';
import 'package:test/test.dart';

PrinterProfile profile(PreviewByteProtocol protocol) => PrinterProfile(
      name: 'Test',
      vendor: 'Test',
      language: protocol.name,
      paperWidth: 80,
      dotsPerLine: 576,
      dpi: 203,
      features: const PrinterFeatures(),
    );

void main() {
  for (final protocol in PreviewByteProtocol.values) {
    test(
      '${protocol.name}: native candidate smaller without automatic cut',
      () {
        final raster = Uint8List(576 ~/ 8 * 256);
        final stream = protocol == PreviewByteProtocol.escpos;
        final result = planNativeRendering(
          rasterBytes: raster,
          profile: profile(protocol),
          protocol: protocol,
          heightDots: 256,
          nativeLayoutVerified: true,
          fields: [
            const NativePrintField.text('Order 123'),
            NativePrintField.code128('ORDER-123', y: stream ? 0 : 100),
          ],
        );
        expect(result.usesNative, isTrue);
        expect(result.savedBytes, greaterThan(18000));
        expect(result.nativeByteCount, result.bytes.length);
        final command = latin1.decode(result.bytes);
        expect(command, contains('Order 123'));
        expect(command, contains('ORDER-123'));
        expect(result.bytes, isNot(containsAllInOrder([0x1d, 0x56])));
        // Compare exact native wire syntax, not the approximation of
        // resident fonts and commands in the current software preview.
        switch (protocol) {
          case PreviewByteProtocol.escpos:
            expect(result.bytes.take(2), [0x1b, 0x40]);
            expect(command, contains('{BORDER-123'));
          case PreviewByteProtocol.tsc:
            expect(command, startsWith('SIZE 576 dot,256 dot\r\nCLS\r\n'));
            expect(
              command,
              contains('BARCODE 20,100,"128",64,0,0,2,4,"ORDER-123"'),
            );
            expect(command, endsWith('PRINT 1\r\n'));
          case PreviewByteProtocol.cpcl:
            expect(
              command,
              startsWith('! 0 203 203 256 1\r\nPAGE-WIDTH 576\r\n'),
            );
            expect(command, contains('TEXT 2 0 0 0 Order 123\r\n'));
            expect(
              command,
              contains('BARCODE 128 2 2 64 20 100 ORDER-123\r\n'),
            );
            expect(command, endsWith('FORM\r\nPRINT\r\n'));
          case PreviewByteProtocol.zpl:
            expect(command, startsWith('^XA\n^PW576\n^LL256\n'));
            expect(command, contains('^BY2\n'));
            expect(command, contains('^BCN,64,N,N,N,N^FDORDER-123^FS'));
            expect(command, endsWith('^PQ1\n^XZ\n'));
        }
      },
    );
  }

  for (final protocol in [
    PreviewByteProtocol.escpos,
    PreviewByteProtocol.cpcl
  ]) {
    test('native $protocol byte preview includes actual text and barcode', () {
      final result = planNativeRendering(
        rasterBytes: Uint8List(20000),
        profile: profile(protocol),
        protocol: protocol,
        heightDots: 256,
        nativeLayoutVerified: true,
        fields: [
          const NativePrintField.text('Order 123'),
          NativePrintField.code128('ORDER-123',
              y: protocol == PreviewByteProtocol.escpos ? 0 : 100),
        ],
      );
      final preview = previewFromBytes(result.bytes,
          protocol: protocol, printerProfile: profile(protocol));
      final scene = preview.scene!;
      expect(scene.items.whereType<PreviewTextItem>().single.text, 'Order 123');
      final barcode = scene.items.whereType<PreviewBarcodeItem>().single;
      expect(barcode.payload, 'ORDER-123');
      if (protocol == PreviewByteProtocol.escpos) {
        expect(barcode.x + barcode.width / 2, 288);
      } else {
        expect(barcode.x, 0);
        expect(barcode.y, 100);
      }
      expect(preview.fidelity, PreviewFidelity.partial);
    });
  }

  test('unverified comparison exposes candidate without selecting it', () {
    final raster = Uint8List(20000)..[0] = 7;
    final plan = planNativeRendering(
      rasterBytes: raster,
      profile: profile(PreviewByteProtocol.tsc),
      protocol: PreviewByteProtocol.tsc,
      heightDots: 256,
      inspectUnverifiedCandidate: true,
      fields: [const NativePrintField.text('Order 123')],
    );
    expect(plan.decision, NativeRenderingDecision.notVerified);
    expect(plan.bytes, raster);
    expect(plan.nativeCandidateBytes, isNotNull);
    expect(plan.nativeCandidateBytes!.length, plan.nativeByteCount);
    expect(() => plan.nativeCandidateBytes![0] = 2, throwsUnsupportedError);
    expect(plan.savedBytes, 0);
  });

  test('unverified printer retains exact immutable bitmap bytes', () {
    final raster = Uint8List.fromList([1, 2, 3]);
    final plan = planNativeRendering(
      rasterBytes: raster,
      profile: profile(PreviewByteProtocol.tsc),
      protocol: PreviewByteProtocol.tsc,
      heightDots: 256,
      fields: [const NativePrintField.text('Product')],
    );
    raster[0] = 9;
    expect(plan.decision, NativeRenderingDecision.notVerified);
    expect(plan.bytes, [1, 2, 3]);
    expect(() => plan.bytes[0] = 8, throwsUnsupportedError);
  });

  for (final text in ['ខ្មែរ', 'abc\nPRINT', 'A^XZ', 'A~', 'A"']) {
    test('unsupported content falls back: $text', () {
      final result = planNativeRendering(
        rasterBytes: Uint8List(100),
        profile: profile(PreviewByteProtocol.tsc),
        protocol: PreviewByteProtocol.tsc,
        heightDots: 256,
        nativeLayoutVerified: true,
        fields: [NativePrintField.text(text)],
      );
      expect(result.decision, NativeRenderingDecision.unsupportedContent);
      expect(result.savedBytes, 0);
    });
  }

  test('ESC/POS ignores no explicit positioned fields', () {
    final result = planNativeRendering(
      rasterBytes: Uint8List(1000),
      profile: profile(PreviewByteProtocol.escpos),
      protocol: PreviewByteProtocol.escpos,
      heightDots: 256,
      nativeLayoutVerified: true,
      fields: [const NativePrintField.text('A', y: 30)],
    );
    expect(result.decision, NativeRenderingDecision.invalidGeometry);
  });

  test('native candidate does not replace smaller raster', () {
    final result = planNativeRendering(
      rasterBytes: Uint8List(1),
      profile: profile(PreviewByteProtocol.tsc),
      protocol: PreviewByteProtocol.tsc,
      heightDots: 256,
      nativeLayoutVerified: true,
      fields: [const NativePrintField.text('A')],
    );
    expect(result.decision, NativeRenderingDecision.notSmaller);
    expect(result.nativeByteCount, greaterThan(1));
  });

  test('overlap and clipping retain the raster job', () {
    for (final fields in [
      [const NativePrintField.text('AB', x: 550)],
      [const NativePrintField.text('AB'), const NativePrintField.text('C')],
      [const NativePrintField.code128('ORDER-123', y: 200)],
    ]) {
      final result = planNativeRendering(
        rasterBytes: Uint8List(500),
        profile: profile(PreviewByteProtocol.tsc),
        protocol: PreviewByteProtocol.tsc,
        heightDots: 256,
        fields: fields,
        nativeLayoutVerified: true,
      );
      expect(result.decision, NativeRenderingDecision.invalidGeometry);
    }
  });

  test('mismatched protocol/profile fails closed', () {
    final result = planNativeRendering(
      rasterBytes: Uint8List(100),
      profile: profile(PreviewByteProtocol.tsc),
      protocol: PreviewByteProtocol.escpos,
      heightDots: 256,
      nativeLayoutVerified: true,
      fields: [const NativePrintField.text('A')],
    );
    expect(result.decision, NativeRenderingDecision.unsupportedProtocol);
  });
}
