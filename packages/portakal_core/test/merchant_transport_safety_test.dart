import 'dart:async';
import 'dart:typed_data';

import 'package:portakal_core/portakal_core.dart';
import 'package:test/test.dart';

class _Transport implements PrinterTransport {
  @override
  ConnectionState state = ConnectionState.disconnected;
  int connectCalls = 0;
  int connectFailures = 0;
  bool connectWithoutState = false;
  int writeCalls = 0;
  int? failAfterAcceptingWrite;
  final accepted = <int>[];
  Completer<void>? connectGate;
  Completer<void>? writeGate;

  @override
  Future<void> connect() async {
    connectCalls++;
    await connectGate?.future;
    if (connectFailures > 0) {
      connectFailures--;
      throw StateError('No connection');
    }
    if (!connectWithoutState) state = ConnectionState.connected;
  }

  @override
  Future<void> disconnect() async {
    state = ConnectionState.disconnected;
  }

  @override
  Future<Uint8List> read() async => Uint8List(0);

  @override
  Future<void> write(Uint8List data) async {
    writeCalls++;
    accepted.addAll(data);
    await writeGate?.future;
    if (writeCalls == failAfterAcceptingWrite) {
      throw StateError('Response lost after acceptance');
    }
  }
}

const _noDelay = RetryOptions(maxRetries: 2, initialDelay: 0);

void main() {
  group('merchant-safe print job transmission', () {
    test('retries connection failures before the first write only', () async {
      final transport = _Transport()..connectFailures = 2;
      final payload = Uint8List.fromList([0, 10, 128, 255]);

      await writePrintJob(transport, payload, connectionRetry: _noDelay);

      expect(transport.connectCalls, 3);
      expect(transport.writeCalls, 1);
      expect(transport.accepted, payload);
    });

    test(
      'failed connection does not transmit and is not an uncertain print',
      () async {
        final transport = _Transport()..connectFailures = 3;
        await expectLater(
          writePrintJob(
            transport,
            Uint8List.fromList([1]),
            connectionRetry: _noDelay,
          ),
          throwsA(isA<StateError>()),
        );
        expect(transport.connectCalls, 3);
        expect(transport.writeCalls, 0);
      },
    );

    test('connect returning without a connected state never writes', () async {
      final transport = _Transport()..connectWithoutState = true;
      await expectLater(
        writePrintJob(
          transport,
          Uint8List.fromList([1]),
          connectionRetry: _noDelay,
        ),
        throwsA(isA<StateError>()),
      );
      expect(transport.connectCalls, 3);
      expect(transport.writeCalls, 0);
    });

    test('lost response to an accepted job does not reprint', () async {
      final transport = _Transport()..failAfterAcceptingWrite = 1;
      final payload = Uint8List.fromList([1, 2, 3]);

      await expectLater(
        writePrintJob(transport, payload, connectionRetry: _noDelay),
        throwsA(
          isA<PrintOutcomeUnknownError>()
              .having(
                (e) => e.bytesAcceptedByTransport,
                'acknowledged bytes',
                0,
              )
              .having((e) => e.totalBytes, 'total bytes', 3)
              .having((e) => e.cause, 'cause', isA<StateError>()),
        ),
      );
      expect(transport.writeCalls, 1);
      expect(transport.accepted, payload);
      expect(transport.connectCalls, 1);

      // The caller deliberately recovers the connection and starts another
      // unrelated job; there is no persistent library lock.
      await transport.disconnect();
      await writePrintJob(transport, Uint8List.fromList([4, 5]));
      expect(transport.writeCalls, 2);
      expect(transport.accepted, [1, 2, 3, 4, 5]);
    });

    test('uncertain middle chunk stops all remaining chunks', () async {
      final transport = _Transport()..failAfterAcceptingWrite = 2;
      await expectLater(
        writePrintJob(
          transport,
          Uint8List.fromList([0, 1, 2, 3, 4, 5]),
          chunks: const ChunkOptions(chunkSize: 2),
          connectionRetry: _noDelay,
        ),
        throwsA(
          isA<PrintOutcomeUnknownError>()
              .having(
                (e) => e.bytesAcceptedByTransport,
                'acknowledged bytes',
                2,
              )
              .having((e) => e.totalBytes, 'total bytes', 6),
        ),
      );
      expect(transport.accepted, [0, 1, 2, 3]);
      expect(transport.writeCalls, 2);
      expect(transport.connectCalls, 1);
    });

    test('approved bytes remain stable while connection is pending', () async {
      final transport = _Transport()..connectGate = Completer<void>();
      final payload = Uint8List.fromList([0, 128, 255, 10]);
      final sending = writePrintJob(
        transport,
        payload,
        chunks: const ChunkOptions(chunkSize: 2),
      );
      payload.fillRange(0, payload.length, 42);
      transport.connectGate!.complete();
      await sending;
      expect(transport.accepted, [0, 128, 255, 10]);
    });

    test('chunkedWrite snapshots input before asynchronous writes', () async {
      final transport = _Transport()..writeGate = Completer<void>();
      final payload = Uint8List.fromList([1, 2, 3, 4]);
      final sending = chunkedWrite(
        transport,
        payload,
        const ChunkOptions(chunkSize: 2),
      );
      payload.fillRange(0, payload.length, 99);
      transport.writeGate!.complete();
      await sending;
      expect(transport.accepted, [1, 2, 3, 4]);
    });

    test('empty job has no transport side effects', () async {
      final transport = _Transport();
      await writePrintJob(transport, Uint8List(0));
      expect(transport.connectCalls, 0);
      expect(transport.writeCalls, 0);
    });

    test('invalid chunk sizes and delays fail before any I/O', () async {
      final payload = Uint8List.fromList([1, 2, 3]);
      final transport = _Transport();
      for (final options in [
        const ChunkOptions(chunkSize: 0),
        const ChunkOptions(chunkSize: -1),
        const ChunkOptions(chunkDelay: -1),
      ]) {
        await expectLater(
          chunkedWrite(transport, payload, options),
          throwsArgumentError,
        );
        await expectLater(
          writePrintJob(transport, payload, chunks: options),
          throwsArgumentError,
        );
      }
      expect(transport.connectCalls, 0);
      expect(transport.writeCalls, 0);
    });

    test('negative retry options fail before I/O', () async {
      final transport = _Transport();
      final payload = Uint8List.fromList([1]);
      for (final options in [
        const RetryOptions(maxRetries: -1),
        const RetryOptions(initialDelay: -1),
      ]) {
        await expectLater(
          writePrintJob(transport, payload, connectionRetry: options),
          throwsArgumentError,
        );
        await expectLater(
          writeWithRetry(transport, payload, options),
          throwsArgumentError,
        );
      }
      expect(transport.connectCalls, 0);
      expect(transport.writeCalls, 0);
    });
  });
}
