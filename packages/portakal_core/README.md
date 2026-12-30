# Portakal Core

Universal thermal and label printer SDK — Pure-Dart protocol engine.

Supports **ESC/POS, TSC (TSPL2), ZPL II, EPL2, CPCL, DPL, IPL, SBPL, and Star PRNT**.

- **Zero Flutter / UI dependencies** — runs seamlessly in Dart CLI, backend servers, cloud microservices, Flutter apps, and web workers.
- **Preview-Before-Print Architecture** — resolve once with `builder.resolve()`, generate canonical `PreviewScene` models or SVG strings (`renderPreview`), and compile the exact same resolved job via `compileResolved(job)` across all 9 protocol facades.
- **9 Protocol-Native Builders** with exact command lifecycles, memory slots, and cutter triggers.
- **Universal AST & Fluent Builder** for cross-compiling layouts across printer languages.
- **Byte-Native by Default** — `.compile()`, `.compileResolved()`, and `.toBytes()` return authoritative `Uint8List` byte streams.
- **Full Character Encoding Engine** supporting CP437, CP850, CP858 (Euro €), CP1252, CP866 (Cyrillic), CP857 (Turkish), and UTF-8.
- **1-Bit Bitmap & Dithering Pipeline** (Floyd-Steinberg, Atkinson, Ordered Bayer, Threshold).
- **Transport Contracts & Merchant-Safe Transmission** (`PrinterTransport`, `chunkedWrite`, `writePrintJob`).
- **9 Diagnostic Parsers & Pure-Dart SVG Preview Generator** (`renderPreview`, `renderPreviewScene`).
- **Preview from bytes** — `previewFromBytes(Uint8List)` bridges TSC/TSPL, CPCL, ESC/POS, and single-label ZPL ASCII-hex raster byte streams to `PreviewScene` (protocol-specific bitmap, 1D barcode, and QR code subsets) with structured diagnostics (simulated output).

---

## Installation

```bash
dart pub add portakal_core
```

---

## Quick Start

### 1. Universal Preview-Before-Print Workflow (Pure Dart)

```dart
import 'dart:typed_data';
import 'package:portakal_core/portakal_core.dart';

void main() {
  // 1. Build universal label layout
  final builder = label(const LabelConfig(width: 80, height: 50))
    ..text('Invoice Item', const TextOptions(x: 10, y: 10, size: 2, bold: true))
    ..barcode('ITEM-9988', const BarcodeOptions(x: 10, y: 60, type: '128', height: 50))
    ..qrcode('https://example.com/invoice/9988', const QRCodeOptions(x: 10, y: 130, cellWidth: 3))
    ..box(const BoxOptions(x: 5, y: 5, width: 620, height: 380, thickness: 2));

  // 2. Resolve once into an immutable logical print job
  final ResolvedLabel job = builder.resolve();

  // 3. Render pure-Dart SVG preview string for web / backend visual verification
  final String svg = renderPreview(job);

  // 4. Compile that SAME resolved job to printer bytes
  final Uint8List zplBytes = zpl.compileResolved(job);
  final Uint8List tscBytes = tsc.compileResolved(job);
}
```

### 2. Protocol-Native Command Generation (ESC/POS Receipt)

```dart
import 'dart:typed_data';
import 'package:portakal_core/portakal_core.dart';

void main() {
  final printer = EscPosPrinter()
    ..initialize()
    ..align(EscPosAlignment.center)
    ..bold(true)
    ..textSize(width: 2, height: 2)
    ..textLine('Coffee Shop')
    ..bold(false)
    ..textSize(width: 1, height: 1)
    ..align(EscPosAlignment.left)
    ..feedLines(1)
    ..textLine('1x Espresso         \$3.50')
    ..textLine('1x Croissant        \$4.00')
    ..feedLines(1)
    ..bold(true)
    ..textLine('Total:              \$7.50')
    ..bold(false)
    ..feedLines(3)
    ..cut();

  final Uint8List bytes = printer.toBytes();
  // Pass bytes to TCP socket, serial port, or transport
}
```

---

## Byte-Safe Output & Transport Boundary

Portakal output is strictly binary `Uint8List`. Transmit directly to your hardware transport:

```dart
// TCP raw socket example
final socket = await Socket.connect('192.168.1.100', 9100);
socket.add(bytes);
await socket.flush();
await socket.close();
```

> [!WARNING]
> Never decode printer byte streams as UTF-8 strings. Printer streams contain binary bitmap matrices, custom code page bytes, and hardware escape sequences. For non-idempotent physical prints, use `writePrintJob` instead of the legacy `writeWithRetry`: an ambiguous write is never automatically replayed. See [Transport & Retries](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/transport.md).

---

## Common Error Handling

- **`UnsupportedFeatureError`**: The chosen printer protocol does not support the requested primitive (e.g. geometric boxes on ESC/POS stream printers).
- **`EncodingError` / `UnsupportedCharacterException`**: Text contains characters outside the active code page.
- **`InvalidConfigError`**: Invalid job dimensions or configuration parameters.
- **`PrintOutcomeUnknownError`**: A transport write failed after transmission started. This is neither a confirmed success nor a safe-to-retry failure; inspect the physical output before reprinting.

`builder.resolve()` snapshots the list and mutable raster/raw bytes. If constructing a `ResolvedLabel` directly with the legacy const constructor, call `.snapshot()` before preview and compilation to obtain the same read-only guarantee.

---

## Documentation & References

- [Getting Started Guide](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/getting-started.md)
- [Architecture & Concepts](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/concepts.md)
- [Universal LabelBuilder Reference](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/universal-builder.md)
- [Native Protocol Builders](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/native-builders.md)
- [Character Encodings & Code Pages](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/encoding.md)
- [Raw Bytes Passthrough](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/raw-bytes.md)
- [Images & Raster Graphics](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/images-raster.md)
- [Transport & Retries](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/transport.md)
- [Hardware Validation Framework](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/validation.md)
- [Hardware Compatibility Matrix](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/compatibility.md)
- [Migration Guide (pre-1.0 to 1.0)](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/migration/pre-1.0-to-1.0.md)

---

## Print preflight and safe batch printing (1.5)

Use `preflightPrintJob(bytes, protocol: ..., printerProfile: ...)` to inspect
raw TSPL, CPCL, ESC/POS and ZPL jobs before sending. It reports parser fidelity,
clipping and barcode layout advisories, plus planned chunks and minimum pacing.
Use `inspectPrintScene` for an already-resolved preview from any AST protocol.
These are simulated diagnostics, not physical scan or print verification.

Use `writePrintBatch(transport, jobs, onProgress: ...)` to send explicit jobs
in order and stop at the first failure. No uncertain physical write is
automatically replayed; accepted bytes are not proof of paper output.

[Version 1.5.0 guide](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/releases/1.5.0.md).

## Credits & Acknowledgments

Portakal Core is part of the Portakal ecosystem, inspired by and ported from the original TypeScript [portakal](https://github.com/productdevbook/portakal) SDK created by [@productdevbook](https://github.com/productdevbook). Special thanks to the original author and contributors.

---

## License

MIT License - see [LICENSE](LICENSE).


### Calibration and opt-in native rendering (1.5.0)

`createPrintCalibrationTarget(widthDots: 576, dpi: 203)` creates a
40 mm-high raster with ruler ticks, edge fiducials, fine lines and two
scannable codes. Compile the exact raster with `target.compile(protocol)`;
measure both axes on real paper before changing your profile.

`planNativeRendering` compares an explicitly authored Latin text/Code 128
job with your equivalent raster. Keep Khmer and complex widgets in the
raster path. Native selection is disabled until the exact printer/media
combination is physically verified; opt-in candidate inspection does not
select or send native bytes. The example includes Calibration and Widget
Preview → Native comparison. See [calibration guidance](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/print-calibration.md)
and [native rendering guidance](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/native-rendering.md).
