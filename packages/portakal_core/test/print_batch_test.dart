import 'dart:async';
import 'dart:typed_data';

import 'package:portakal_core/portakal_core.dart';
import 'package:test/test.dart';

class Sink implements PrinterTransport {
  @override
  ConnectionState state = ConnectionState.disconnected;
  final received = <List<int>>[];
  int connects = 0;
  int? failWrite;
  bool rejectConnect = false;
  Completer<void>? gate;
  @override
  Future<void> connect() async {
    connects++;
    await gate?.future;
    if (rejectConnect) throw StateError('offline');
    state = ConnectionState.connected;
  }

  @override
  Future<void> disconnect() async => state = ConnectionState.disconnected;
  @override
  Future<Uint8List> read() async => Uint8List(0);
  @override
  Future<void> write(Uint8List bytes) async {
    received.add(bytes.toList());
    if (received.length == failWrite) throw StateError('lost acknowledgement');
  }
}

const retry = RetryOptions(maxRetries: 0, initialDelay: 0);
Uint8List bytes(List<int> values) => Uint8List.fromList(values);

void main() {
  test('ordered exact payloads and progress', () async {
    final sink = Sink();
    final updates = <PrintBatchProgress>[];
    final result = await writePrintBatch(
      sink,
      [
        bytes([0, 255]),
        bytes([13, 10, 128]),
      ],
      connectionRetry: retry,
      chunks: const ChunkOptions(chunkSize: 2),
      onProgress: updates.add,
    );
    expect(sink.received, [
      [0, 255],
      [13, 10],
      [128],
    ]);
    expect(sink.connects, 1);
    expect(result.completed, isTrue);
    expect(result.progress.acceptedJobs, 2);
    expect(result.progress.acceptedBytes, 5);
    expect(result.notStartedJobs, 0);
    expect(updates.map((p) => p.acceptedJobs), [1, 2]);
  });

  test('unknown middle job stops future jobs and never retransmits', () async {
    final sink = Sink()..failWrite = 3;
    final result = await writePrintBatch(
      sink,
      [
        bytes([1]),
        bytes([2, 3, 4, 5]),
        bytes([6]),
      ],
      connectionRetry: retry,
      chunks: const ChunkOptions(chunkSize: 2),
    );
    expect(sink.received, [
      [1],
      [2, 3],
      [4, 5],
    ]);
    expect(result.completed, isFalse);
    expect(result.progress.acceptedJobs, 1);
    expect(result.progress.acceptedBytes, 1);
    expect(result.failure!.kind, PrintBatchFailureKind.outcomeUnknown);
    expect(result.failure!.jobIndex, 1);
    expect(result.failure!.bytesAcceptedByTransport, 2);
    expect(result.notStartedJobs, 1);
    // Explicit recovery can start a new unrelated job; no persistent lock.
    await sink.disconnect();
    expect(
      (await writePrintBatch(
              sink,
              [
                bytes([9]),
              ],
              connectionRetry: retry))
          .completed,
      isTrue,
    );
    expect(sink.received.last, [9]);
  });

  test(
    'pre-write connection rejection and invalid input are distinct',
    () async {
      final sink = Sink()..rejectConnect = true;
      final result = await writePrintBatch(
          sink,
          [
            bytes([1]),
            bytes([2]),
          ],
          connectionRetry: retry);
      expect(result.failure!.kind, PrintBatchFailureKind.rejectedBeforeWrite);
      expect(result.failure!.bytesAcceptedByTransport, 0);
      expect(result.notStartedJobs, 1);
      expect(sink.received, isEmpty);
      final other = Sink();
      await expectLater(
        writePrintBatch(other, [
          bytes([1]),
          Uint8List(0),
        ]),
        throwsArgumentError,
      );
      expect(other.connects, 0);
      expect((await writePrintBatch(other, [])).completed, isTrue);
      expect(other.connects, 0);
    },
  );

  test('all jobs are snapshotted before awaiting connection', () async {
    final sink = Sink()..gate = Completer<void>();
    final first = bytes([1, 2]);
    final last = bytes([3, 4]);
    final jobs = [first, last];
    final future = writePrintBatch(sink, jobs, connectionRetry: retry);
    first.fillRange(0, 2, 9);
    last.fillRange(0, 2, 9);
    jobs.clear();
    sink.gate!.complete();
    expect((await future).completed, isTrue);
    expect(sink.received, [
      [1, 2],
      [3, 4],
    ]);
  });

  test('throwing UI progress observer cannot cause replay', () async {
    final sink = Sink();
    final result = await writePrintBatch(
        sink,
        [
          bytes([1]),
          bytes([2]),
        ],
        onProgress: (_) => throw StateError('UI disposed'));
    expect(result.completed, isTrue);
    expect(sink.received, [
      [1],
      [2],
    ]);
  });
}
