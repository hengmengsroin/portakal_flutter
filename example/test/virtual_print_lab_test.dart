import 'dart:typed_data';

import 'package:example/src/examples/example_case.dart';
import 'package:example/src/print_lab/virtual_print_job.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'hex input preserves high bytes and rejects incomplete or nonhex data',
    () {
      expect(parseLabHex('1b 40\n00 80 FF'), [0x1b, 0x40, 0, 128, 255]);
      expect(parseLabHex('001Bff'), [0, 27, 255]);
      for (final text in ['', 'a', '0x1b', 'hello', 'g0']) {
        expect(() => parseLabHex(text), throwsFormatException);
      }
      expect(
        () => LabJob(Uint8List(maxLabJobBytes + 1)),
        throwsFormatException,
      );
    },
  );

  test('job is immutable and has stable SHA', () {
    final source = Uint8List.fromList([0, 128, 255]);
    final job = LabJob(source);
    source.fillRange(0, source.length, 1);
    expect(job.bytes, [0, 128, 255]);
    expect(() => job.bytes[0] = 0xff, throwsUnsupportedError);
    expect(job.sha256, LabJob(Uint8List.fromList([0, 128, 255])).sha256);
  });

  test(
    'virtual acceptance delivers all exact bytes, not hardware evidence',
    () async {
      final job = LabJob(
        Uint8List.fromList(List.generate(1537, (i) => i & 255)),
      );
      final result = await simulateLabJob(job, mode: LabFailureMode.none);
      expect(result.outcome, LabWriteOutcome.accepted);
      expect(result.writeCalls, 4);
      expect(result.receivedBytes, job.bytes.length);
      expect(result.acknowledgedBytes, job.bytes.length);
      expect(result.receivedSha256, job.sha256);
    },
  );

  test('connection rejection sends nothing', () async {
    final result = await simulateLabJob(
      LabJob(Uint8List.fromList([1, 2, 3])),
      mode: LabFailureMode.connectionRejected,
    );
    expect(result.outcome, LabWriteOutcome.rejected);
    expect(result.writeCalls, 0);
    expect(result.receivedBytes, 0);
  });

  test('lost response has no replay or remaining chunk delivery', () async {
    final job = LabJob(Uint8List.fromList(List.generate(768, (i) => i & 255)));
    final result = await simulateLabJob(
      job,
      mode: LabFailureMode.lostAcknowledgement,
    );
    expect(result.outcome, LabWriteOutcome.uncertain);
    expect(result.acknowledgedBytes, 0);
    expect(result.receivedBytes, 512);
    expect(result.writeCalls, 1);
  });

  test('ZPL raster is available through the same virtual lab entry point', () {
    final job = LabJob(Uint8List.fromList(
      '^XA^PW8^LL1^LH0,0^FO0,0^GFA,1,1,1,FF^FS^PQ1^XZ'.codeUnits,
    ));
    expect(job.inspect(protocol: ExampleProtocol.zpl)?.scene?.items.length, 1);
  });

  test('unsupported raw protocol and oversized preview are not invented', () {
    final job = LabJob(Uint8List.fromList([0x1b, 0x40, 0x41]));
    expect(job.inspect(protocol: ExampleProtocol.epl), isNull);
    expect(job.inspect(protocol: ExampleProtocol.escpos)?.scene, isNotNull);
    expect(LabJob(Uint8List(maxLabPreviewBytes + 1)).inspect(), isNull);
  });
}
