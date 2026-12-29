import 'dart:typed_data';

import 'package:portakal_core/portakal_core.dart';

import '../examples/example_case.dart';
import '../hardware/sha256.dart';

const maxLabJobBytes = 2 * 1024 * 1024;
const maxLabPreviewBytes = 256 * 1024;

/// Parse only exact hex bytes; whitespace is allowed, not arbitrary text.
Uint8List parseLabHex(String input) {
  // Limit before allocating a second potentially oversized string.
  if (input.length > maxLabJobBytes * 4) {
    throw const FormatException('Hex input is too large (2 MiB byte limit).');
  }
  final hex = input.replaceAll(RegExp(r'\s+'), '');
  if (hex.isEmpty ||
      hex.length.isOdd ||
      !RegExp(r'^[0-9a-fA-F]+$').hasMatch(hex)) {
    throw const FormatException('Enter complete hexadecimal byte pairs.');
  }
  if (hex.length ~/ 2 > maxLabJobBytes) {
    throw const FormatException('Print job exceeds 2 MiB.');
  }
  return Uint8List.fromList([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}

class LabJob {
  final Uint8List bytes;
  final String sha256;

  LabJob(Uint8List source)
    : bytes = _snapshot(source),
      sha256 = calculateSha256(source);

  static Uint8List _snapshot(Uint8List source) {
    if (source.isEmpty || source.length > maxLabJobBytes) {
      throw const FormatException('Print job must contain 1 byte to 2 MiB.');
    }
    return Uint8List.fromList(source).asUnmodifiableView();
  }

  /// Raw-byte rendering does not yet cover every compiler protocol.
  PreviewFromBytesResult? inspect({
    ExampleProtocol? protocol,
    double receiptWidthMm = 80,
    PrinterProfile? printerProfile,
  }) {
    if (bytes.length > maxLabPreviewBytes) return null;
    final selected = switch (protocol) {
      ExampleProtocol.tsc => PreviewByteProtocol.tsc,
      ExampleProtocol.cpcl => PreviewByteProtocol.cpcl,
      ExampleProtocol.zpl => PreviewByteProtocol.zpl,
      ExampleProtocol.escpos => PreviewByteProtocol.escpos,
      _ => null,
    };
    if (protocol != null && selected == null) return null;
    return previewFromBytes(
      bytes,
      protocol: selected,
      receiptWidthMm: receiptWidthMm,
      printerProfile: printerProfile,
    );
  }
}

enum LabFailureMode {
  none('Normal transmission'),
  connectionRejected('Connection rejected before write'),
  lostAcknowledgement('Lost acknowledgement after first chunk');

  final String label;
  const LabFailureMode(this.label);
}

enum LabWriteOutcome { accepted, rejected, uncertain }

class LabSimulationResult {
  final LabWriteOutcome outcome;

  /// Bytes recorded by the virtual sink. This is not printer evidence.
  final int receivedBytes;
  final int acknowledgedBytes;
  final int writeCalls;
  final String receivedSha256;
  final int elapsedMicroseconds;

  /// In-memory simulation throughput only, not Bluetooth or printer speed.
  double? get virtualBytesPerSecond => elapsedMicroseconds <= 0
      ? null : receivedBytes * 1000000 / elapsedMicroseconds;

  const LabSimulationResult({
    required this.outcome,
    required this.receivedBytes,
    required this.acknowledgedBytes,
    required this.writeCalls,
    required this.receivedSha256,
    this.elapsedMicroseconds = 0,
  });
}

/// Exercise Core's actual merchant-safe send path against an in-memory sink.
/// It never touches a platform plugin or a physical printer.
Future<LabSimulationResult> simulateLabJob(
  LabJob job, {
  required LabFailureMode mode,
  int? chunkSize,
  PrinterProfile? printerProfile,
}) async {
  final selectedChunk = chunkSize ?? printerProfile?.chunkSize ?? 512;
  final delay = printerProfile?.chunkDelayMs ?? 0;
  if (selectedChunk <= 0 || selectedChunk > maxLabJobBytes || delay < 0 || delay > 5000) {
    throw const FormatException('Chunk size must be positive and delay non-negative.');
  }
  final plan = planPrintTransfer(job.bytes.length,
      chunks: ChunkOptions(chunkSize: selectedChunk, chunkDelay: delay));
  if (plan.pacingMilliseconds > 5000) {
    throw const FormatException('Virtual pacing exceeds five seconds. Use a larger chunk or shorter delay.');
  }
  final sink = _VirtualSink(mode);
  final timer = Stopwatch()..start();
  LabWriteOutcome outcome;
  var acknowledged = 0;
  try {
    await writePrintJob(
      sink,
      job.bytes,
      connectionRetry: const RetryOptions(maxRetries: 0, initialDelay: 0),
      chunks: plan.chunks,
    );
    outcome = LabWriteOutcome.accepted;
    acknowledged = job.bytes.length;
  } on PrintOutcomeUnknownError catch (error) {
    outcome = LabWriteOutcome.uncertain;
    acknowledged = error.bytesAcceptedByTransport;
  } on _VirtualConnectionFailure {
    outcome = LabWriteOutcome.rejected;
  }
  timer.stop();
  final received = sink.received.takeBytes();
  return LabSimulationResult(
    outcome: outcome,
    receivedBytes: received.length,
    acknowledgedBytes: acknowledged,
    writeCalls: sink.writeCalls,
    receivedSha256: calculateSha256(received),
    elapsedMicroseconds: timer.elapsedMicroseconds,
  );
}

class _VirtualConnectionFailure implements Exception {}

class _VirtualSink implements PrinterTransport {
  final LabFailureMode mode;
  final received = BytesBuilder();
  int writeCalls = 0;
  @override
  ConnectionState state = ConnectionState.disconnected;

  _VirtualSink(this.mode);

  @override
  Future<void> connect() async {
    if (mode == LabFailureMode.connectionRejected) {
      throw _VirtualConnectionFailure();
    }
    state = ConnectionState.connected;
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
    received.add(data);
    if (mode == LabFailureMode.lostAcknowledgement && writeCalls == 1) {
      throw StateError('Simulated acknowledgement loss after acceptance');
    }
  }
}
