import 'dart:typed_data';

import 'package:portakal_core/portakal_core.dart';
import 'package:test/test.dart';

const _profile = PrinterProfile(
  name: 'Test printer',
  vendor: 'Virtual',
  language: 'tsc',
  paperWidth: 40,
  dotsPerLine: 200,
  dpi: 203,
  dotsPerMm: 8,
  paperHeightMm: 20,
  chunkSize: 128,
  chunkDelayMs: 5,
  features: PrinterFeatures(),
);

void main() {
  test(
    'transfer plan honors explicit/profile settings and omits last delay',
    () {
      final plan = planPrintTransfer(
        300,
        printerProfile: _profile,
        measuredBytesPerSecond: 1000,
      );
      expect(plan.chunkCount, 3);
      expect(plan.chunks.chunkSize, 128);
      expect(plan.pacingMilliseconds, 10);
      expect(plan.estimatedMilliseconds, 310);
      expect(planPrintTransfer(300).chunkCount, 1);
      expect(planPrintTransfer(0).chunkCount, 0);
      expect(
        planPrintTransfer(0, printerProfile: _profile).pacingMilliseconds,
        0,
      );
      expect(planPrintTransfer(256, printerProfile: _profile).chunkCount, 2);
      expect(
        planPrintTransfer(
          300,
          printerProfile: _profile,
          chunks: const ChunkOptions(chunkSize: 300),
        ).chunkCount,
        1,
      );
    },
  );

  test('invalid transfer settings reject before inspection', () {
    for (final size in [0, -1]) {
      expect(
        () => planPrintTransfer(1, chunks: ChunkOptions(chunkSize: size)),
        throwsArgumentError,
      );
    }
    expect(() => planPrintTransfer(-1), throwsArgumentError);
    expect(
      () => planPrintTransfer(1, chunks: const ChunkOptions(chunkDelay: -1)),
      throwsArgumentError,
    );
    for (final rate in [0.0, -1.0, double.nan, double.infinity]) {
      expect(
        () => planPrintTransfer(1, measuredBytesPerSecond: rate),
        throwsArgumentError,
      );
    }
  });

  test(
    'preflight preserves parser fidelity, exact bytes and clipping indices',
    () {
      final bytes = Uint8List.fromList(
        'SIZE 40 mm,30 mm\nQRCODE 10,10,L,1,A,0,"ABC"\n'
                'BOX 190,20,240,40,1\nPRINT 1\n'
            .codeUnits,
      );
      final original = Uint8List.fromList(bytes);
      final result = preflightPrintJob(
        bytes,
        protocol: PreviewByteProtocol.tsc,
        printerProfile: _profile,
      );
      expect(result.preview, isNotNull);
      expect(result.preview!.protocol, PreviewByteProtocol.tsc);
      expect(result.inspection, isNotNull);
      expect(
        result.issues.any(
          (i) =>
              i.code == PrintPreflightCode.clippedItem && i.itemIndex != null,
        ),
        isTrue,
      );
      expect(
        result.issues.any((i) => i.code == PrintPreflightCode.smallQrModule),
        isTrue,
      );
      expect(bytes, original);
      expect(() => result.issues.clear(), throwsUnsupportedError);
    },
  );

  test('failed and large previews remain distinct from transfer estimate', () {
    final failed = preflightPrintJob(Uint8List(0));
    expect(failed.preview!.fidelity, PreviewFidelity.failed);
    expect(failed.inspection, isNull);
    final huge = preflightPrintJob(Uint8List(256 * 1024 + 1));
    expect(huge.preview, isNull);
    expect(huge.transfer.byteCount, 256 * 1024 + 1);
    expect(huge.issues.single.code, PrintPreflightCode.previewTooLarge);
  });

  test('raster-only scene has no claim of barcode success', () {
    final result = preflightPrintJob(
      Uint8List.fromList([
        ...'SIZE 40 mm,30 mm\nBITMAP 0,0,1,1,0,'.codeUnits,
        255,
        ...'\nPRINT 1\n'.codeUnits,
      ]),
      protocol: PreviewByteProtocol.tsc,
    );
    expect(
      result.issues.any((i) => i.code == PrintPreflightCode.rasterCodesUnknown),
      isTrue,
    );
    expect(
      result.issues.any(
        (i) => i.code == PrintPreflightCode.textAndHardwareUnverified,
      ),
      isTrue,
    );
  });

  test('scene limits report uninspected elements and invalid geometry', () {
    const bitmap = PreviewBitmapItem(
      x: 0,
      y: 0,
      width: 1,
      height: 1,
      sourceWidth: 1,
      sourceHeight: 1,
      spans: [],
    );
    final bounded = inspectPrintScene(
      PreviewScene(
        widthDots: 10,
        heightDots: 10,
        dpi: 203,
        items: List.filled(600, bitmap),
      ),
    );
    expect(bounded.inspectedItems, 512);
    expect(
      bounded.issues.any((i) => i.code == PrintPreflightCode.inspectionLimited),
      isTrue,
    );
    expect(
      inspectPrintScene(
        const PreviewScene(widthDots: 0, heightDots: 0, dpi: 0, items: []),
      ).issues.single.code,
      PrintPreflightCode.invalidGeometry,
    );
  });

  test('mixed raster and QR cannot certify embedded barcodes', () {
    const scene = PreviewScene(
      widthDots: 100,
      heightDots: 100,
      dpi: 203,
      items: [
        PreviewBitmapItem(
          x: 0,
          y: 0,
          width: 8,
          height: 8,
          sourceWidth: 8,
          sourceHeight: 8,
          spans: [],
        ),
        PreviewQrItem(
          x: 10,
          y: 10,
          width: 29,
          height: 29,
          rotation: 0,
          payload: 'ABC',
          moduleSize: 1,
          matrixSize: 21,
          quietZone: 4,
          modules: [],
        ),
      ],
    );
    expect(
      inspectPrintScene(scene)
          .issues
          .any((i) => i.code == PrintPreflightCode.rasterCodesUnknown),
      isTrue,
    );
    expect(
      () => preflightPrintJob(Uint8List(1), receiptWidthMm: double.nan),
      throwsArgumentError,
    );
    expect(
      () => planPrintTransfer(10, measuredBytesPerSecond: double.minPositive),
      throwsArgumentError,
    );
  });

  test(
    'raw preflight accepts all four merchant protocols without mutation',
    () {
      final jobs = {
        PreviewByteProtocol.tsc: Uint8List.fromList(
          'SIZE 40 mm,30 mm\nBITMAP 0,0,1,1,0,\u00ff\nPRINT 1\n'.codeUnits,
        ),
        PreviewByteProtocol.cpcl: Uint8List.fromList(
          '! 0 200 200 40 1\nPAGE-WIDTH 80\nEG 1 1 0 0 FF\nPRINT\n'.codeUnits,
        ),
        PreviewByteProtocol.zpl: Uint8List.fromList(
          '^XA^PW80^LL40^LH0,0^FO0,0^GFA,1,1,1,FF^FS^PQ1^XZ'.codeUnits,
        ),
        PreviewByteProtocol.escpos: Uint8List.fromList([
          27,
          64,
          29,
          118,
          48,
          0,
          1,
          0,
          1,
          0,
          255,
        ]),
      };
      for (final entry in jobs.entries) {
        final original = Uint8List.fromList(entry.value);
        final report = preflightPrintJob(entry.value, protocol: entry.key);
        expect(report.preview!.scene, isNotNull, reason: entry.key.name);
        expect(report.inspection, isNotNull, reason: entry.key.name);
        expect(entry.value, original);
      }
    },
  );
}
