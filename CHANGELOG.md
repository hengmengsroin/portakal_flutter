# Portakal Changelog

## 1.5.0

- Add printable 203/300-DPI calibration targets with exact dot geometry, rulers, edge marks, fine lines, QR and Code 128; expose measured pitch as advisory only.
- Add opt-in native text/Code 128 planning and unverified candidate inspection, preserving immutable raster fallback for Khmer and complex content.
- Improve ESC/POS cut framing, feed diagnostics, Code Set B and aligned barcode/text preview; map the supported CPCL inline text and Code 128 subset. Printer-specific mechanics remain unverified.

- Public preflight for raw TSPL, CPCL, ESC/POS, and ZPL jobs with clipping, barcode/QR layout advisories, bounded inspection, parser fidelity, and transfer planning.
- Safe ordered batch transmission using existing connection-only retry logic; stop on the first failure, report acknowledged jobs and uncertain chunk counts, and never automatically replay.
- Print Lab reuses the SDK's geometry diagnostics and transfer plan. Existing bytes, builders and profiles remain compatible.

## 1.4.0

Portakal 1.4 introduces **calibrated printer profiles**, **CPCL/ZPL raster preview reconstruction**, **merchant-safe delivery**, and **bounded Flutter preview layout** across `portakal_core` and `portakal_flutter` in lockstep.

### Added

- **Calibrated Printer Profiles**: Optional calibrated printer profile for raw-byte preview (exact TSPL dots/mm, explicit bitmap polarity, printable head width and media height diagnostics, ZPL supplied DPI, CPCL session geometry, and ESC/POS profile head width).
- **CPCL & ZPL Raster Reconstruction**: Reconstruct horizontal CPCL `EG`/`CG` raster bands and added `PreviewByteProtocol.zpl` for explicit-size, single-job ZPL `^GFA` raster labels (including comma row padding).
- **Merchant-Safe Delivery & Snapshots**: Added `writePrintJob` with connection-only retries and typed uncertain delivery errors, plus deep buffer snapshotting in `ResolvedLabel.snapshot()`.

### Fixed

- **QR Preview Footprint**: Smaller alphanumeric QR matrix for eligible auto-mode uppercase identifiers while preserving the four-module quiet zone; stricter TSPL QR field parsing and diagnostics.
- **ESC/POS Continuous Raster Geometry**: Preserved receipt geometry across successive raster bands and rejected zero-size raster headers.
- **Flutter `LabelPreview` Layout**: Honored all `BoxFit` modes, reserved a bounded metadata bar (hidden in very small viewports), handled invalid scene dimensions/DPI safely, and disposed temporary text painters after drawing.
- **Lockstep Flutter Release**: Updated `portakal_flutter` to `1.4.0` depending on `portakal_core: ^1.4.0`.

## 1.3.0

Portakal 1.3 introduces **byte-stream preview** (`previewFromBytes`) across `portakal_core` and `portakal_flutter` in lockstep, enabling `PreviewScene` generation directly from raw TSC/TSPL, CPCL, and ESC/POS `Uint8List` streams.

### Added

- **`previewFromBytes` API**: Build a `PreviewScene` from TSC/TSPL, CPCL, or ESC/POS `Uint8List` streams with protocol auto-detection or explicit override, fidelity classification, and structured diagnostics (simulated preview; not hardware-verified).
- **Byte-Safe Parser Entry Points**: Added `parseTSPLFromBytes` and `parseCPCLFromBytes` Latin-1 byte entry points.
- **Bitmap, Barcode & QR Preview Rendering**: TSPL `BITMAP`, `BARCODE`, and `QRCODE` commands and ESC/POS `GS v 0` raster and `GS k` 1D barcodes render directly in preview scenes.
- **Diagnostics**: Added `unsupported_symbology` and `unsupported_compositing` diagnostics for unsupported barcode types and non-normal compositing modes.

### Fixed

- **Byte-Safe Framing & Protocol Detection**: Hardened inline binary framing for TSPL `BITMAP`, fail-safe `framing_error` handling for CPCL `CG`/`VGRAPHIC` and truncated ESC/POS `GS k`/`GS v 0` sequences, header-only protocol detection, and stricter fidelity classification.
- **Lockstep Flutter Release**: Updated `portakal_flutter` to `1.3.0` depending on `portakal_core: ^1.3.0` and re-exporting all new byte-stream preview APIs.

## 1.2.1

### Documentation & Attribution

- Added upstream repository credit and acknowledgments to [productdevbook/portakal](https://github.com/productdevbook/portakal) for the foundational TypeScript SDK architecture.
- Refined package documentation, attribution sections, and cross-references across `portakal_core` and `portakal_flutter`.

## 1.2.0

Portakal 1.2 introduces **Hybrid Layout DX**: sequential document-style authoring, semantic horizontal rows, tables, dividers, stream receipt formatting, and type-safe barcode configuration while preserving full backward compatibility with exact-canvas coordinate layout.

### Added

- **Sequential Document Authoring**: Added top-level `sequentialLabel(config, {margin, lineAdvance})` entry point for document-style vertical layout with automatic vertical progression.
- **Semantic Rows**: Added `row(left, right)` for familiar 3:1 left/right pairs and `rowCells([LabelCell, ...])` for custom fixed and flex horizontal composition.
- **Structured Tables**: Added `builder.table(columns: [...])` returning `LabelTable` for repeated row generation sharing the parent builder's sequential document state.
- **Semantic Dividers & Spacing**: Added `divider({thickness, advance, margin})` emitting `DividerElement` and `space(amount)` advancing vertical state without emitting an AST node.
- **Universal AST Elements**: Added `RowElement`, `RowCellElement`, `DividerElement`, `LabelCell`, `LabelColumn`, `LabelTextAlign`, and `LabelTextStyle`.
- **Stream Row Formatter**: Added `StreamRowFormatter` lowering `RowElement` and `DividerElement` into formatted monospaced character lines for ESC/POS and Star PRNT with unstyled padding separation.
- **Stream Compiler Override**: Added optional `charsPerLine` parameter to `compileToESCPOS`, `compileToESCPOSBytes`, `compileToStarPRNT`, and `compileToStarPRNTBytes`.
- **Type-Safe Barcodes**: Added `enum BarcodeSymbology { code128, code39 }` and `BarcodeOptions.typed(...)` factory constructor lowering directly into canonical string identifiers.
- **PreviewScene Lowering**: Added full visual SVG layout for `RowElement` and vector lines for `DividerElement`.
- **AST-Based API Snapshot Tool**: Upgraded `tool/generate_api_snapshot.dart` to a structural Dart AST analyzer capturing complete signatures, parameter types, default values, and export filters.

### Improved

- **Developer Experience**: Drastically reduced manual Y coordinate bookkeeping in receipt, ticket, and invoice layouts.
- **Example Gallery**: Migrated restaurant receipts, kitchen tickets, queue slips, and commercial invoices to sequential document authoring and type-safe barcodes.

### Fixed

- **IPL Code 128 Lowering**: Corrected Intermec IPL barcode lowering where Code 128 previously emitted format selector `c0` (Code 39). Now emits authentic `c6` for Code 128 and `c0` for Code 39. Updated `IplBarcodeType.code128` from `0` to `6`.

### Compatibility

- **100% Source-Compatible**: `label(config)` retains existing exact-canvas API and legacy coordinate semantics without sequential advancement.
- **No Unintended Legacy Byte Regressions**: All 8 other protocol compilers and exact-coordinate layouts produce byte-for-byte identical streams.
- **Non-Breaking Barcode API**: `const BarcodeOptions(type: String, ...)` remains non-deprecated and fully functional as an escape hatch for custom or printer-specific symbologies (e.g. `type: 'EAN13'`).
- **Exact Coordinate Escape Hatch**: Inside a `sequentialLabel`, providing `x` or `y` on an element places it at exact coordinates without advancing sequential document state.
- **Intentional IPL Byte Change**: IPL Code 128 output changes from `c0` (incorrect Code 39 selector) to `c6` (authentic Code 128 selector) to fix symbology encoding on Intermec hardware.

### Known Limitations

- **Visual Alignment Across Hardware**: Alignment fidelity varies across target printer firmware. PreviewScene and ZPL support native bounded alignment; ESC/POS and Star PRNT use space-padded character grids; other label protocols anchor at cell start coordinates.
- **Stream Unicode Glyphs**: Monospaced stream character-grid allocation does not guarantee visual glyph width for complex scripts (Khmer, CJK, emoji) where printer firmware font shaping governs physical output.
- **Typed Barcode Scope**: `BarcodeSymbology` is intentionally constrained to `code128` and `code39` where authentic semantic identity is guaranteed across all 9 supported compilers.

---

## 1.0.0

Stable production release of the Portakal Universal Thermal & Label Printer SDK.

### Added

- Standardized canonical byte-native `.compile()` API returning `Uint8List` across all 9 protocol facades (`tsc`, `zpl`, `epl`, `escpos`, `cpcl`, `dpl`, `ipl`, `sbpl`, `star`).
- Added `LabelBuilder.print([int copies = 1])` with eager positive integer validation.
- Added typed `LabelBuilder.rawBytes(Uint8List)` and `LabelBuilder.rawAscii(String)` with ASCII validation and defensive copying.
- Added `UnsupportedFeaturePolicy` (`throwError`, `ignore`).
- Added structured error hierarchy rooted at `PortakalError`.
- Added canonical `ReceiptColumn` table column definition.
- Added `LabelPreview` Flutter widget in `portakal_flutter` with zero symbol collision against Flutter `Column`.
- Added 9 protocol-native fluent builders with non-destructive `.toBytes()` snapshots and `.reset()`.
- Added pure Dart SVG preview engine (`renderPreview`).

### Changed

- Decoupled `portakal_core` into an independent pure-Dart package with zero Flutter/UI dependencies.
- Standardized all protocol serializers on direct byte stream generation.
- Updated Dart SDK minimum environment constraint to `^3.6.0` and Flutter to `>=3.27.0`.

### Deprecated

- Deprecated `typedef Column = ReceiptColumn` in favor of `ReceiptColumn` (removal in 2.0).
- Deprecated `compileBytes` method on language facades in favor of canonical `.compile()` (removal in 2.0).
- Deprecated legacy String serializers `compileToTSC`, `compileToZPL`, `compileToEPL`, `compileToCPCL`, `compileToDPL`, `compileToIPL`, and `compileToSBPL` (removal in 2.0).
- Deprecated untyped `RawElement({required Object content})` and `label.raw(Object)` in favor of `rawBytes` / `rawAscii` (removal in 2.0).
- Deprecated legacy `encodeTextForPrinter` helper in favor of `getEncoder(PrinterCodePage)` (removal in 2.0).

### Hardware Validation

- Physical hardware validation on `Printer001-328F`: ESC/POS verified subset (PASS), TSC/TSPL2 verified subset (PASS), ZPL II emulation (N/S-DEVICE).
- Byte-level golden SHA-256 validation suite for all 9 protocol compilers.

## 1.0.0-rc.1

- Release candidate for 1.0.0 contract freeze and external pub.dev validation.

## 0.3.0

- Split repository into `portakal_core` (pure Dart protocol engine) and `portakal_flutter` (Flutter widgets and integration).
- Zero Flutter/UI dependencies in `portakal_core`.
- 9 protocol-native builders (TSC, ESC/POS, ZPL, EPL, CPCL, DPL, IPL, SBPL, Star PRNT).
- Universal AST builder, 9 protocol compilers, 9 parsers.
- Character encoding subsystem for CP437, CP858, CP850, CP1252, CP866, CP857.
- Bitmap and dithering engine.
- Printer profiles database and query functions.
- Pure Dart SVG preview generator (`renderPreview`).
