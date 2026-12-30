# Portakal Flutter

Flutter integration package for **Portakal**, the universal thermal and label printer SDK.

- Provides the `LabelPreview` widget to visually render and preview label layouts (supporting all `BoxFit` modes, bounded metadata, and crisp unsmoothed bitmap/barcode/QR painting) before sending command streams to physical hardware.
- Provides `capturePrintableWidget` and `PrintableWidgetPreview` for bounded single-capture printing of mounted Flutter widgets (including Khmer, CJK, and complex layouts) to ESC/POS, TSPL, CPCL, or ZPL.
- Supports the **Preview-Before-Print** workflow: resolve a label once into an immutable `ResolvedLabel` (with `ResolvedLabel.snapshot()` buffer protection), review the preview widget, and compile that exact same resolved job for printing.
- Re-exports the complete pure-Dart `portakal_core` engine — universal AST & Hybrid Layout DX (`sequentialLabel`, `row`, `table`, `divider`), 9 protocol compilers, 9 native protocol builders, 9 parsers, `previewFromBytes` with calibrated profiles, `preflightPrintJob`, `inspectPrintScene`, `planPrintTransfer`, merchant-safe `writePrintJob` / `writePrintBatch`, `createPrintCalibrationTarget`, `planNativeRendering`, encodings, and dithering.
- Re-exports `portakal_core` with `ReceiptColumn` collision shielding (`hide Column`), ensuring zero namespace conflict with Flutter's built-in `Column` widget.

---

## Installation

```bash
flutter pub add portakal_flutter
```

---

## Headline Workflow: Preview-Before-Print

The canonical workflow guarantees that the exact logical job reviewed in the preview is the job compiled for printing:

```dart
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:portakal_flutter/portakal_flutter.dart';

class ShippingLabelScreen extends StatelessWidget {
  const ShippingLabelScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // 1. Define layout with fluent Universal LabelBuilder
    final builder = label(const LabelConfig(width: 80, height: 60))
      .text('EXPRESS DELIVERY', const TextOptions(x: 20, y: 20, size: 2, bold: true))
      .line(const LineOptions(x1: 20, y1: 50, x2: 600, y2: 50, thickness: 2))
      .barcode('TRACK-998877', const BarcodeOptions(x: 20, y: 70, type: '128', height: 60))
      .qrcode('https://track.example.com/998877', const QRCodeOptions(x: 20, y: 160, cellWidth: 4))
      .box(const BoxOptions(x: 10, y: 10, width: 620, height: 460, thickness: 2));

    // 2. Resolve once into canonical logical print job
    final ResolvedLabel job = builder.resolve();

    return Scaffold(
      appBar: AppBar(title: const Text('Label Preview')),
      body: Center(
        // 3. Render preview from the resolved job
        child: LabelPreview.resolved(
          job: job,
          showMeta: true, // Shows width, height, and DPI bar
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        label: const Text('Confirm & Print'),
        icon: const Icon(Icons.print),
        onPressed: () {
          // 4. Compile that SAME resolved job directly to Uint8List bytes
          final Uint8List tscBytes = tsc.compileResolved(job);
          final Uint8List zplBytes = zpl.compileResolved(job);

          // 5. Pass bytes to your Bluetooth, USB, or Network transport
        },
      ),
    );
  }
}
```

### Preview layout and byte-stream warnings

For a merchant's approval screen, keep the default `BoxFit.contain`: it
preserves the entire label and its aspect ratio. Other `fit` modes follow Flutter's
fitting and clipping rules and affect **only the preview**, never the resolved
print job. Metadata is scaled to fit its reserved space and omitted when a
container is too short; an invalid scene size or DPI displays an unavailable
state instead of crashing the screen.

For already-generated TSC, CPCL, ESC/POS, or supported raster-only ZPL print bytes, inspect the result
from core before displaying it:

```dart
Widget buildBytePreview(Uint8List bytes, PreviewByteProtocol protocol) {
  final result = previewFromBytes(bytes, protocol: protocol);
  final scene = result.scene;
  if (result.fidelity == PreviewFidelity.failed || scene == null) {
    return const Text('Preview unavailable');
  }

  return Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (result.fidelity == PreviewFidelity.partial)
        // Show the warning and offer the diagnostics in a separate detail view.
        Text('Preview incomplete (${result.diagnostics.length} diagnostics)'),
      SizedBox(height: 240, child: LabelPreview.scene(scene: scene)),
    ],
  );
}
```

The byte preview is simulated, not a physical printer emulator. Supply one
complete print job per buffer and retain the source byte stream separately.
Do not let a successful preview authorize a retry or imply successful printing.
For repeated rebuilds and scrollable galleries, create the scene once when
the job changes, then reuse `LabelPreview.scene` and a lazy list/grid builder.

### Printable Flutter widgets (1.5)

Place the existing receipt or label inside a mounted, painted
`RepaintBoundary(key: boundaryKey, child: receipt)`. From an explicit
preview action (after paint), capture once at the calibrated head width:

```dart
final job = await capturePrintableWidget(
  boundaryKey,
  widthDots: profile.dotsPerLine,
  dpi: profile.dpi,
);
// Render the immutable bitmap; wrap in InteractiveViewer for zoom.
final preview = PrintableWidgetPreview(job: job);
// Send this exact job only after approval using the app's transport.
final bytes = job.compile(PreviewByteProtocol.escpos);
```

ESC/POS, TSPL, CPCL and ZPL use the **same packed monochrome raster**.
Capture width is independent of screen DPR and must be divisible by eight
(up to 2048 dots); optional `heightDots` pads fixed media with white and
rejects clipping. Capture is bounded to 2 million pixels by default
(maximum 4 million and 8192 rows), uses straight RGBA alpha on white,
and rejects invalid size, unsupported dithering, or a missing boundary.
The capture must be of a visible painted source; capture again after changing
the layout or print settings. Platform views may not be captured by Flutter.
The device's configured media, origin, direction and physical darkness still
apply; set TSPL `tsplBitmapInverted` only to the calibrated polarity. ESC/POS
contains no automatic cutter, and CPCL explicitly advances the form. This API
does not open connections, send, or automatically retry. Barcode scanability
requires a physical scan test. Existing command-based `LabelPreview` remains
available; it uses approximate printer-font metrics.

### Simple Mode (Non-Interactive)

For automated background batch jobs or quick testing where visual preview is not required, `tsc.compile(builder)` remains fully supported.

---

## Byte-Safe Contract & Transport Boundary

Portakal produces **`Uint8List`** byte streams. Transmit raw bytes directly to your communication transport (Bluetooth Low Energy, USB, or TCP Socket). Never convert printer byte streams to strings.

---

## 🎨 20-Use-Case Practical Example Gallery

Explore runnable real-world templates in the [`example/`](https://github.com/hengmengsroin/portakal_flutter/tree/main/example) directory covering:
- **Retail**: Price Labels (EAN-13), Discount & Promotion Tags
- **Pharmacy**: Prescription Usage Labels, Batch & Expiry Alert Tags
- **Restaurant**: Kitchen Order Tickets (KOT), Itemized Dining Receipts
- **Warehouse**: Location Bin Tags (Aisle/Rack), Inventory Lot Tags
- **Logistics**: Cross-Border Shipping Labels, Compact Courier Routing Tags
- **Tickets & Badges**: Event Admission Tickets, Queue Number Slips, Visitor Badges
- **Asset Management**: Enterprise IT Hardware Tags
- **Advanced**: Structured Multi-Column Tables, Commercial Invoices, 1-bit Monochrome Bitmaps, Multilingual Text

---

## Preview Fidelity & Standards Conformance

| Feature Area | Fidelity Level | Description |
| :--- | :--- | :--- |
| **Geometry & Layout** | **Exact Logical** | Dimensions, coordinates, lines, boxes, clipping, multiline layout, and reverse regions are deterministically mapped to canonical dots. |
| **1D Barcodes** | **Standards-Based Preview** | Real visual patterns for **Code 128 (Set B)**, **Code 39**, **EAN-13**, **EAN-8**, and **UPC-A** with standard quiet zones. Independently validated against decoder reference implementations. |
| **2D QR Codes** | **Standards-Based Preview** | Real visual matrices for **Versions 1–10** in Byte (UTF-8) mode with **ECC L/M/Q/H** and ISO/IEC 18004 4-module quiet zones. |
| **Unsupported Symbologies** | **Honest Placeholders** | `UPCE`, `ITF`, `Codabar`, `PDF417`, and `DataMatrix` render high-contrast diagnostic bounding placeholders rather than unvalidated bar patterns. |
| **Fonts & Text** | **Approximate Visual** | Screen renderers utilize platform fonts matching the target dot height and aspect ratio; physical printer firmware internal bitmap ROM fonts are not emulated pixel-for-pixel. |
| **Hardware Emulation** | **Not Simulated** | Physical thermal print head darkness burn times, mechanical paper feeding tolerances, and cutter hardware state are not simulated. |

---

## Receipt Formatting without Widget Collisions

When formatting receipts, use `ReceiptColumn` to avoid symbol collisions with Flutter's `Column` widget:

```dart
import 'package:flutter/material.dart';
import 'package:portakal_flutter/portakal_flutter.dart';

Widget buildReceiptView() {
  return Column(
    children: [
      const Text('Receipt Header'),
      Builder(
        builder: (context) {
          final receiptRow = formatRow(
            [
              const ReceiptColumn(width: 20, align: 'left'),
              const ReceiptColumn(width: 12, align: 'right'),
            ],
            ['Espresso', '\$3.50'],
            32,
          );
          return Text(receiptRow, style: const TextStyle(fontFamily: 'monospace'));
        },
      ),
    ],
  );
}
```

---

## Print Preflight & Safe Batch Printing

Use `preflightPrintJob(bytes, protocol: ..., printerProfile: ...)` to inspect
raw TSPL, CPCL, ESC/POS, and ZPL jobs before sending. It reports parser fidelity,
clipping and barcode/QR layout advisories, plus planned chunks and minimum pacing.
Use `inspectPrintScene` for an already-resolved preview from any AST protocol.
These are simulated diagnostics, not physical scan or print verification.

Use `writePrintBatch(transport, jobs, onProgress: ...)` to send explicit jobs
in order and stop at the first failure. For single non-idempotent prints, use
`writePrintJob`. No uncertain physical write is automatically replayed; accepted
bytes are not proof of paper output.

See the [Version 1.5.0 release guide](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/releases/1.5.0.md).

---

## Printhead Calibration & Opt-In Native Rendering

`createPrintCalibrationTarget(widthDots: 576, dpi: 203)` creates a
40 mm-high raster with ruler ticks, edge fiducials, fine lines, and two
scannable codes. Compile the exact raster with `target.compile(protocol)`;
measure both axes on real paper before changing your profile.

`planNativeRendering` compares an explicitly authored Latin text/Code 128
job with your equivalent raster. Keep Khmer and complex widgets in the
raster path. Native selection is disabled until the exact printer/media
combination is physically verified; opt-in candidate inspection does not
select or send native bytes. The example includes Calibration and Widget
Preview → Native comparison. See [calibration guidance](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/print-calibration.md)
and [native rendering guidance](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/native-rendering.md).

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
- [Merchant Integration Guide](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/merchant-integration.md)
- [Print Calibration Guide](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/print-calibration.md)
- [Native Rendering Guide](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/native-rendering.md)
- [Version 1.5.0 Release Guide](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/releases/1.5.0.md)
- [Hardware Validation Framework](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/validation.md)
- [Hardware Compatibility Matrix](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/compatibility.md)
- [Migration Guide (pre-1.0 to 1.0)](https://github.com/hengmengsroin/portakal_flutter/blob/main/docs/migration/pre-1.0-to-1.0.md)
- [Issue Tracker](https://github.com/hengmengsroin/portakal_flutter/issues)

---

## Credits & Acknowledgments

Portakal for Flutter is part of the Portakal ecosystem, inspired by and ported from the original TypeScript [portakal](https://github.com/productdevbook/portakal) SDK created by [@productdevbook](https://github.com/productdevbook). Special thanks to the original author and contributors.

---

## License

MIT License - see [LICENSE](LICENSE).
