import 'dart:typed_data';

import 'package:example/src/examples/example_case.dart';
import 'package:example/src/print_lab/lab_diagnostics.dart';
import 'package:example/src/print_lab/lab_profiles.dart';
import 'package:example/src/print_lab/virtual_print_job.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portakal_core/portakal_core.dart';

void main() {
  test('profile overrides are reusable and do not mutate model presets', () {
    final base = labProfiles['virtual-tspl-203']!;
    final profile = profileWithPreviewOverrides(base,
        dotsPerMm: 8, tsplBitmapInverted: true, chunkSize: 128);
    expect(base.tsplBitmapInverted, isNull);
    expect(base.chunkSize, 512);
    expect(profile.tsplBitmapInverted, isTrue);
    expect(profile.chunkSize, 128);
    final bytes = Uint8List.fromList([
      ...'SIZE 80 mm,140 mm\nBITMAP 0,0,1,1,0,'.codeUnits,
      0x7f,
      ...'\nPRINT 1\n'.codeUnits,
    ]);
    final job = LabJob(bytes);
    final result = job.inspect(protocol: ExampleProtocol.tsc, printerProfile: profile)!;
    expect(result.widthDots, 640);
    expect(result.heightDots, 1120);
    final bitmap = result.scene!.items.whereType<PreviewBitmapItem>().single;
    expect(bitmap.spans.single.pixelCount, 1);
    expect(bitmap.spans.single.xStart, 0);
    expect(job.bytes, bytes);
  });

  test('virtual timing uses configured chunks and preserves exact bytes', () async {
    final profile = profileWithPreviewOverrides(labProfiles['virtual-tspl-203']!,
        chunkSize: 128, chunkDelayMs: 0);
    final job = LabJob(Uint8List(300));
    final result = await simulateLabJob(job,
        mode: LabFailureMode.none, printerProfile: profile);
    expect(result.writeCalls, 3);
    expect(result.receivedSha256, job.sha256);
    expect(result.elapsedMicroseconds, greaterThanOrEqualTo(0));
    if (result.elapsedMicroseconds > 0) {
      expect(result.virtualBytesPerSecond, greaterThan(0));
    }
    final uncertain = await simulateLabJob(job,
        mode: LabFailureMode.lostAcknowledgement, printerProfile: profile);
    expect(uncertain.writeCalls, 1);
    expect(uncertain.receivedBytes, 128);
    expect(uncertain.acknowledgedBytes, 0);
  });

  test('unbounded simulation pacing is rejected before any write', () async {
    final profile = profileWithPreviewOverrides(labProfiles['virtual-tspl-203']!,
        chunkSize: 1, chunkDelayMs: 5000);
    final job = LabJob(Uint8List(10));
    await expectLater(simulateLabJob(job,
        mode: LabFailureMode.none, printerProfile: profile), throwsFormatException);
  });

  test('diagnostics distinguish clipping, code overlap and hardware verification', () {
    final result = previewFromBytes(Uint8List.fromList(
      'SIZE 40 mm,30 mm\nQRCODE 15,15,L,6,A,0,"BN000000005360600101P1AL040000000002"\n'
      'TEXT 190,30,"2",0,1,1,"ITEM"\nBOX 310,20,330,50,1\nPRINT 1\n'.codeUnits,
    ));
    final messages = inspectLabScene(result.scene!);
    expect(messages.any((m) => m.contains('Clipping risk')), isTrue);
    expect(messages.any((m) => m.contains('Barcode/QR layout risk')), isTrue);
    expect(messages.any((m) => m.contains('physical barcode scannability')), isTrue);
  });

  test('embedded raster barcode never produces a false scan pass', () {
    final result = LabJob(Uint8List.fromList([
      ...'SIZE 40 mm,30 mm\nBITMAP 0,0,1,1,0,'.codeUnits,
      0xff, ...'\nPRINT 1\n'.codeUnits,
    ])).inspect(protocol: ExampleProtocol.tsc)!;
    expect(inspectLabScene(result.scene!).any((m) =>
      m.contains('embedded barcodes cannot be assessed')), isTrue);
  });
}
