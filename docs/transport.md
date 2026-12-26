# Transport & Resilient I/O Guide

Portakal is strictly decoupled from physical I/O stacks. It provides pure Dart transport contracts, chunking utilities, and retry wrappers to ensure reliable transmission over Bluetooth, USB, TCP/Network, and Serial endpoints.

---

## 1. The `PrinterTransport` Contract

```dart
enum ConnectionState { disconnected, connecting, connected }

abstract class PrinterTransport {
  ConnectionState get state;

  Future<void> connect();
  Future<void> disconnect();
  Future<void> write(Uint8List data);
  Future<Uint8List> read();
}
```

---

## 2. Implementing a TCP Network Transport

A simple TCP socket transport using pure `dart:io`:

```dart
import 'dart:io';
import 'dart:typed_data';
import 'package:portakal_core/portakal_core.dart';

class TcpPrinterTransport implements PrinterTransport {
  final String host;
  final int port;
  Socket? _socket;
  ConnectionState _state = ConnectionState.disconnected;

  TcpPrinterTransport({required this.host, this.port = 9100});

  @override
  ConnectionState get state => _state;

  @override
  Future<void> connect() async {
    _state = ConnectionState.connecting;
    _socket = await Socket.connect(host, port, timeout: const Duration(seconds: 5));
    _state = ConnectionState.connected;
  }

  @override
  Future<void> disconnect() async {
    await _socket?.close();
    _socket = null;
    _state = ConnectionState.disconnected;
  }

  @override
  Future<void> write(Uint8List data) async {
    if (_socket == null) throw StateError('Transport not connected');
    _socket!.add(data);
    await _socket!.flush();
  }

  @override
  Future<Uint8List> read() async {
    // Read response from printer if supported
    return Uint8List(0);
  }
}
```

---

## 3. Chunked Writes (`chunkedWrite`)

Many Bluetooth Low Energy (BLE) thermal printers drop incoming data if written in bursts larger than their hardware buffer or negotiated MTU size (commonly 512 or 256 bytes).

Portakal provides `chunkedWrite()` to slice large streams with optional delays:

```dart
import 'dart:typed_data';
import 'package:portakal_core/portakal_core.dart';

Future<void> sendLargePrintJob(PrinterTransport transport, Uint8List printBytes) async {
  await chunkedWrite(
    transport,
    printBytes,
    const ChunkOptions(
      chunkSize: 512,      // Bytes per chunk (default: 512)
      chunkDelay: 20,      // Milliseconds between chunks (optional)
    ),
  );
}
```

---

## 4. Safe Physical Print Jobs (`writePrintJob`)

A timeout or write error can occur **after** a device accepted part or all of
the job. Replaying the entire byte stream can print a second invoice, label,
or kick a cash drawer twice. Use the connection-only retry helper for
non-idempotent merchant printing.

```dart
import 'dart:typed_data';
import 'package:portakal_core/portakal_core.dart';

Future<void> sendJob(PrinterTransport transport, Uint8List bytes) async {
  try {
    await writePrintJob(
      transport,
      bytes,
      connectionRetry: const RetryOptions(maxRetries: 2, initialDelay: 500),
      // Optional: prefer a measured hardware-specific BLE chunk size.
      chunks: const ChunkOptions(chunkSize: 512, chunkDelay: 20),
    );
  } on PrintOutcomeUnknownError {
    // Report uncertainty; do not automatically send again.
    // Let the operator inspect the physical output and deliberately reprint.
    rethrow;
  }
}
```

Connection failures before the first write are retried up to the configured
limit, with exponential delays capped at 30 seconds. Once a write is
attempted, the helper makes no automatic replay or reconnection. A later
chunk failure aborts the remaining chunks; the error records only bytes
accepted by completed transport calls, **not confirmed physical output**.
A successful return likewise means transport acceptance, not proof of
physical printing.

Adapter responsibilities:

- Enforce connection and write deadlines; a Dart timeout by itself does not
  cancel pending device I/O. Settle or close the affected channel before reusing it.
- Serialize jobs on the same printer; never interleave chunks of distinct jobs.
- Keep print bytes unchanged during delivery. The helper snapshots them before
  I/O, including while a connection is being established.
- Recover the channel after uncertainty; do not automatically replay or use
  a persistent merchant-wide lock. Require deliberate reprint when appropriate.

The existing `writeWithRetry` helper retains its historical behavior, including
replaying a write after failure. It is only appropriate if the underlying
operation is demonstrably idempotent. Do not use it to deliver physical print
jobs. The existing `chunkedWrite` is a low-level no-retry helper.

---

## 5. Hardware Identifiers & Constants

`portakal_core` includes standard hardware constants for device discovery:

### Standard BLE Service & Characteristic UUIDs
```dart
print(BleUuids.service); // 49535343-fe7d-4ae5-8fa9-9fafd205e455
print(BleUuids.write);   // 49535343-8841-43f4-a8d4-ecbe34729bb3
print(BleUuids.notify);  // 49535343-1e4d-4bd9-bb5c-a3d896a7bf33
```

### Major Thermal Printer USB Vendor IDs (`usbVendorIds`)
```dart
print(usbVendorIds.epson);     // 0x04B8
print(usbVendorIds.zebra);     // 0x0A5F
print(usbVendorIds.tsc);       // 0x1203
print(usbVendorIds.star);      // 0x0519
print(usbVendorIds.bixolon);   // 0x1504
print(usbVendorIds.honeywell); // 0x0C2E
print(usbVendorIds.citizen);   // 0x1D90
print(usbVendorIds.sato);      // 0x0828
```
