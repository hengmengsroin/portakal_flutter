import 'dart:typed_data';

import 'errors.dart';

/// Printer connection state.
enum ConnectionState { disconnected, connecting, connected }

/// Abstract transport interface for printer communication.
abstract class PrinterTransport {
  ConnectionState get state;

  Future<void> connect();
  Future<void> disconnect();
  Future<void> write(Uint8List data);
  Future<Uint8List> read();
}

/// Options for chunked write.
class ChunkOptions {
  final int chunkSize;
  final int? chunkDelay;

  const ChunkOptions({this.chunkSize = 512, this.chunkDelay});
}

/// Options for write with retry.
class RetryOptions {
  final int maxRetries;
  final int initialDelay;

  const RetryOptions({this.maxRetries = 3, this.initialDelay = 500});
}

void _validateChunks(ChunkOptions options) {
  if (options.chunkSize <= 0) {
    throw ArgumentError.value(
      options.chunkSize,
      'chunkSize',
      'Must be positive',
    );
  }
  final delay = options.chunkDelay;
  if (delay != null && delay < 0) {
    throw ArgumentError.value(delay, 'chunkDelay', 'Must not be negative');
  }
}

void _validateRetry(RetryOptions options) {
  if (options.maxRetries < 0) {
    throw ArgumentError.value(
      options.maxRetries,
      'maxRetries',
      'Must not be negative',
    );
  }
  if (options.initialDelay < 0) {
    throw ArgumentError.value(
      options.initialDelay,
      'initialDelay',
      'Must not be negative',
    );
  }
}

Future<void> _writeChunks(
  PrinterTransport transport,
  Uint8List payload,
  ChunkOptions options, {
  void Function(int)? onAccepted,
}) async {
  for (int offset = 0; offset < payload.length;) {
    // Avoid overflow even if the requested chunkSize is very large.
    final remaining = payload.length - offset;
    final end = options.chunkSize >= remaining
        ? payload.length
        : offset + options.chunkSize;
    await transport.write(payload.sublist(offset, end));
    onAccepted?.call(end);
    offset = end;
    final delay = options.chunkDelay;
    if (delay != null && delay > 0 && offset < payload.length) {
      await Future<void>.delayed(Duration(milliseconds: delay));
    }
  }
}

/// Write data in chunks with optional delay between chunks.
///
/// The input bytes are snapshotted before the first asynchronous write.
/// A failed chunk is not retried. For typed uncertain-outcome handling and
/// pre-write connection retries, prefer [writePrintJob].
Future<void> chunkedWrite(
  PrinterTransport transport,
  Uint8List data, [
  ChunkOptions? options,
]) async {
  final opts = options ?? const ChunkOptions();
  _validateChunks(opts);
  if (data.isEmpty) return;
  await _writeChunks(transport, Uint8List.fromList(data), opts);
}

/// Send a physical print job without automatically resending uncertain bytes.
///
/// Only connection failures before the first write are retried. Once a
/// transport write begins, any failure is surfaced as [PrintOutcomeUnknownError]
/// and remaining chunks are not sent. A successful return means the transport
/// accepted the bytes, not that a physical label was confirmed printed.
///
/// The adapter must enforce its own I/O deadlines and settle outstanding I/O
/// before the caller reuses or replaces the connection. Callers must serialize
/// jobs on the same physical printer and explicitly decide whether to reprint.
Future<void> writePrintJob(
  PrinterTransport transport,
  Uint8List data, {
  RetryOptions connectionRetry = const RetryOptions(),
  ChunkOptions? chunks,
}) async {
  _validateRetry(connectionRetry);
  if (chunks != null) _validateChunks(chunks);
  if (data.isEmpty) return;

  // Preserve the exact reviewed bytes, even during connection and pacing.
  final payload = Uint8List.fromList(data);
  final chunkOptions = chunks ?? ChunkOptions(chunkSize: payload.length);
  if (transport.state != ConnectionState.connected) {
    var retries = 0;
    // Cap the backoff between connection attempts to 30 seconds.
    var delay = connectionRetry.initialDelay.clamp(0, 30000);
    while (true) {
      try {
        await transport.connect();
        if (transport.state != ConnectionState.connected) {
          throw StateError('Transport did not establish a connection');
        }
        break;
      } catch (_) {
        if (retries >= connectionRetry.maxRetries) rethrow;
        retries++;
        if (delay > 0) {
          await Future<void>.delayed(Duration(milliseconds: delay));
          delay = (delay * 2).clamp(0, 30000);
        }
      }
    }
  }

  var accepted = 0;
  try {
    await _writeChunks(
      transport,
      payload,
      chunkOptions,
      onAccepted: (end) => accepted = end,
    );
  } catch (error, stackTrace) {
    Error.throwWithStackTrace(
      PrintOutcomeUnknownError(
        bytesAcceptedByTransport: accepted,
        totalBytes: payload.length,
        cause: error,
      ),
      stackTrace,
    );
  }
}

/// Write data with automatic retry and reconnection.
///
/// Legacy replay behavior is retained for compatibility. This retries even
/// when a write may have reached the printer, so it is inappropriate for
/// non-idempotent physical print jobs. Use [writePrintJob] instead.
Future<void> writeWithRetry(
  PrinterTransport transport,
  Uint8List data, [
  RetryOptions? options,
]) async {
  final opts = options ?? const RetryOptions();
  _validateRetry(opts);
  int attempt = 0;

  while (true) {
    try {
      if (transport.state != ConnectionState.connected) {
        await transport.connect();
      }
      await transport.write(data);
      return;
    } catch (e) {
      attempt++;
      if (attempt > opts.maxRetries) {
        rethrow;
      }
      // Exponential backoff
      final delay = opts.initialDelay * (1 << (attempt - 1));
      await Future<void>.delayed(Duration(milliseconds: delay));
    }
  }
}

/// Standard BLE UUIDs for printer services.
class BleUuids {
  static const String service = '49535343-fe7d-4ae5-8fa9-9fafd205e455';
  static const String write = '49535343-8841-43f4-a8d4-ecbe34729bb3';
  static const String notify = '49535343-1e4d-4bd9-bb5c-a3d896a7bf33';
}

/// Convenience access for BLE UUIDs.
const bleUuids = (
  service: BleUuids.service,
  write: BleUuids.write,
  notify: BleUuids.notify,
);

/// USB vendor IDs for major printer manufacturers.
const usbVendorIds = (
  epson: 0x04B8,
  star: 0x0519,
  zebra: 0x0A5F,
  tsc: 0x1203,
  bixolon: 0x1504,
  citizen: 0x1D90,
  honeywell: 0x0C2E,
  sato: 0x0828,
);

/// Outcome of a failed job in a batch. Neither is physical print confirmation.
enum PrintBatchFailureKind { rejectedBeforeWrite, outcomeUnknown }

/// Progress after a whole job has been accepted by the transport.
class PrintBatchProgress {
  final int acceptedJobs;
  final int totalJobs;
  final int acceptedBytes;
  const PrintBatchProgress({
    required this.acceptedJobs,
    required this.totalJobs,
    required this.acceptedBytes,
  });
}

/// A stopped batch identifies the exact job and the conservative byte count.
class PrintBatchFailure {
  final PrintBatchFailureKind kind;
  final int jobIndex;
  final int bytesAcceptedByTransport;
  final Object cause;

  const PrintBatchFailure({
    required this.kind,
    required this.jobIndex,
    required this.bytesAcceptedByTransport,
    required this.cause,
  });
}

/// Result of one explicit batch. Accepted means transport acceptance only.
class PrintBatchResult {
  final PrintBatchProgress progress;
  final PrintBatchFailure? failure;

  const PrintBatchResult({required this.progress, this.failure});
  bool get completed =>
      failure == null && progress.acceptedJobs == progress.totalJobs;

  /// Jobs after the failed job that were never attempted.
  int get notStartedJobs =>
      progress.totalJobs - progress.acceptedJobs - (failure == null ? 0 : 1);
}

/// Sends explicit jobs sequentially, with progress and conservative error
/// accounting. Snapshots every input before attempting connection. Stops at
/// first failure and never automatically replays an uncertain job or starts
/// later jobs. The caller owns printer serialization and recovery; a new
/// call is never blocked by persistent batch state.
///
/// [onProgress] runs after each accepted job; observer exceptions are ignored
/// so UI reporting cannot change delivery outcomes. This does not confirm
/// paper output. Use the returned failure to decide manually whether to
/// reprint, and never assume the failed job was not printed.
Future<PrintBatchResult> writePrintBatch(
  PrinterTransport transport,
  List<Uint8List> jobs, {
  RetryOptions connectionRetry = const RetryOptions(),
  ChunkOptions? chunks,
  void Function(PrintBatchProgress)? onProgress,
}) async {
  _validateRetry(connectionRetry);
  if (chunks != null) _validateChunks(chunks);
  if (jobs.any((job) => job.isEmpty)) {
    throw ArgumentError('Batch print jobs must not be empty.');
  }
  final payloads = jobs.map(Uint8List.fromList).toList(growable: false);
  var acceptedJobs = 0;
  var acceptedBytes = 0;
  PrintBatchProgress progress() => PrintBatchProgress(
        acceptedJobs: acceptedJobs,
        totalJobs: payloads.length,
        acceptedBytes: acceptedBytes,
      );

  for (var i = 0; i < payloads.length; i++) {
    final bytes = payloads[i];
    try {
      await writePrintJob(
        transport,
        bytes,
        connectionRetry: connectionRetry,
        chunks: chunks,
      );
    } catch (error) {
      final uncertain = error is PrintOutcomeUnknownError;
      return PrintBatchResult(
        progress: progress(),
        failure: PrintBatchFailure(
          kind: uncertain
              ? PrintBatchFailureKind.outcomeUnknown
              : PrintBatchFailureKind.rejectedBeforeWrite,
          jobIndex: i,
          bytesAcceptedByTransport:
              uncertain ? error.bytesAcceptedByTransport : 0,
          cause: error,
        ),
      );
    }
    acceptedJobs++;
    acceptedBytes += bytes.length;
    try {
      onProgress?.call(progress());
    } catch (_) {
      // An observer cannot convert accepted delivery into a failed write.
    }
  }
  return PrintBatchResult(progress: progress());
}
