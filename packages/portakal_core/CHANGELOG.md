## 1.5.0

- Add printable 203/300-DPI calibration targets with exact dot geometry, rulers, edge marks, fine lines, QR and Code 128; expose measured pitch as advisory only.
- Add opt-in native text/Code 128 planning and unverified candidate inspection, preserving immutable raster fallback for Khmer and complex content.
- Improve ESC/POS cut framing, feed diagnostics, Code Set B and aligned barcode/text preview; map the supported CPCL inline text and Code 128 subset. Printer-specific mechanics remain unverified.

- Correct native barcode center/right anchors, including rotated barcode previews, without changing transmitted bytes.

- Add public `inspectPrintScene`, `preflightPrintJob`, and `planPrintTransfer` with structured advisory diagnostics, clipping, barcode layout checks and transfer sizing.
- Add `writePrintBatch` with progress, defensive snapshots and conservative stopped-job reporting.
- Preserve existing single-job transport, compiler, parser, and preview bytes; no new runtime dependencies.

## 1.4.0

- Add optional calibrated printer profile for raw-byte preview: exact TSPL dots/mm, explicit bitmap polarity, printable head width and media height diagnostics; preserve default legacy behavior and imported bytes. Add opt-in reusable transport/print preferences without changing compiler output. ZPL uses supplied DPI; CPCL honors session geometry and ESC/POS uses profile head width.

- QR previews choose a smaller alphanumeric matrix for eligible auto-mode uppercase identifiers without reducing the four-module quiet zone (issue #1). Keep existing byte encoding when compaction does not reduce the version. Normalize individually quoted TSPL QR fields and diagnose malformed sizes, ECC and rotation instead of guessing defaults. No printer command output changed.

- Reconstruct horizontal CPCL EG (single-line ASCII hex) and CG (exact-length binary) raster bands; reject malformed or oversized graphics and unsupported vertical framing.
- Add `PreviewByteProtocol.zpl` for explicit-size, single-job ZPL `^GFA` raster labels, including comma row padding as used by Thnam. Other ZPL formats and controls fail closed; assumed DPI is diagnostic. Exhaustive switches over the public enum need a ZPL case; no existing enum values were reordered.

- Preserve continuous ESC/POS raster receipt geometry across successive bands; expand the simulated canvas to fit recognized raster extents and reject zero-size raster headers.
- Add merchant-safe `writePrintJob` with connection-only retries and typed uncertain delivery errors. The legacy replaying `writeWithRetry` API is retained for compatibility and documented as unsuitable for physical print jobs.
- Reject non-positive chunk sizes and negative delay/retry settings before transport I/O; snapshot bytes across asynchronous chunk writes.
- Deeply snapshot raw command and raster buffers when resolving jobs, preserving the exact reviewed bytes. Add `ResolvedLabel.snapshot()` for manually constructed jobs; preserve the legacy const constructor.

## 1.3.0

### Added
- **`previewFromBytes`** — Public API to build a `PreviewScene` from TSC/TSPL, CPCL, or ESC/POS `Uint8List` streams with protocol auto-detect or explicit override, fidelity classification, and structured diagnostics (simulated preview; not hardware-verified).
- **`parseTSPLFromBytes` / `parseCPCLFromBytes`** — Latin-1 byte entry points; TSPL path consumes raw `BITMAP` payloads without misaligned command parsing.
- **TSPL preview mapping** — `BITMAP` inline payloads decode to `ImageElement` / `PreviewBitmapItem`; `BARCODE` and `QRCODE` map to encoder-backed preview items.
- **ESC/POS preview** — `GS v 0` raster and `GS k` 1D barcodes (common symbologies) render in receipt-layout preview.
- **Diagnostics** — Added `unsupported_symbology` and `unsupported_compositing` (BITMAP OR/XOR modes, GS v 0 non-normal modes); `unsupported_visual` removed for commands that are actually rendered.

### Fixed
- **TSPL `BITMAP` framing** — Payload begins after the fifth header comma (inline binary); no newline scan inside payload.
- **CPCL binary graphics** — `CG`/`VGRAPHIC` halt parsing with `framing_error` rather than speculatively skipping payloads.
- **ESC/POS framing** — Truncated/incomplete `GS k` / `GS v 0` are unrecoverable (`Failed`, empty elements, `scene: null`); parse loop breaks cleanly on fatal framing.
- **Unrecoverable framing** — Invalid/truncated TSPL `BITMAP` and CPCL `CG`/`VGRAPHIC` boundaries yield `framing_error`, `Failed` fidelity, and `scene: null` (no mis-synced command parse).
- **Protocol detect** — Header-only TSC/CPCL/ESC/POS detection; ignores `ESC @` signatures inside binary payloads.
- **Fidelity classification** — `approximated`, `unapplied_state`, `limitation`, and `unsupported_encoding` no longer classify as `complete`.
- **TSPL state diagnostics** — `DIRECTION`, `REFERENCE`, `SHIFT`, `CODEPAGE`, `CLS` emit `unapplied_state`; multiple `PRINT` emits `limitation`.
- **ESC/POS diagnostics** — Parser-owned warnings replace duplicate byte scanner; non-ASCII bytes reported as `unsupported_encoding`.
- **CPCL single-pass parsing** — Single parser supplies `scannedText` and graphic boundaries (removed duplicate line scan in preview).

## 1.2.1

### Documentation & Attribution
- Added credit and acknowledgments to [productdevbook/portakal](https://github.com/productdevbook/portakal) for the foundational TypeScript printer SDK architecture.
- Refined package documentation and cross-references.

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

## 1.1.0

### Added
- **Preview-Before-Print Architecture**: Added `compileResolved(ResolvedLabel job)` across all 9 protocol facades (`tsc`, `zpl`, `epl`, `escpos`, `cpcl`, `dpl`, `ipl`, `sbpl`, `starprnt`) enabling applications to resolve once, review the preview, and compile the exact same resolved job for printing.
- **Canonical Preview Intermediate Model (`PreviewScene`)**: Platform-agnostic geometric scene representation shared between pure Dart SVG rendering (`renderPreviewScene`) and Flutter UI widgets.
- **Standards-Conforming 1D Barcode Preview**: Deterministic visual pattern rendering for Code 128 (Set B), Code 39, EAN-13, EAN-8, and UPC-A barcodes with quiet zones and human-readable text.
- **Standards-Conforming 2D QR Code Preview**: Deterministic QR Code matrix generation supporting Versions 1–10 in Byte (UTF-8) mode with configurable ECC levels (L, M, Q, H), ISO/IEC 18004 4-module quiet zones, and automatic version selection.
- **Run-Length Bitmap Span Optimization (`PreviewBitmapSpan`)**: Lossless horizontal black-pixel run compression for 1-bit monochrome graphics rendering.
- **Canvas Clipping & Transform Support**: Logical bounding box clipping, multiline `<tspan>` text layout, and unconstrained `xScale`/`yScale` origin scaling.

### Changed
- Refactored `renderPreview` to construct and evaluate canonical `PreviewScene` intermediate models.
- Enhanced `PreviewScene` with structural value equality (`operator ==` and `hashCode`) for repaint skipping.

## 1.0.0

Stable production release of the Portakal Core SDK.

### Added
- Standardized canonical byte-native `.compile()` API returning authoritative `Uint8List` across all 9 protocol facades (`tsc`, `zpl`, `epl`, `escpos`, `cpcl`, `dpl`, `ipl`, `sbpl`, `star`).
- Added `LabelBuilder.print([int copies = 1])` with eager positive integer validation.
- Added typed `LabelBuilder.rawBytes(Uint8List)` and `LabelBuilder.rawAscii(String)` with ASCII code point validation and defensive copying.
- Added `UnsupportedFeaturePolicy` (`throwError`, `ignore`) for compiler-level unsupported feature governance.
- Added structured error hierarchy with `PortakalError`, `UnsupportedFeatureError`, `EncodingError`, `UnsupportedCharacterException`, `InvalidConfigError`, and `CompilationError`.
- Added canonical `ReceiptColumn` table column definition.
- Added 9 protocol-native fluent builders with non-destructive `.toBytes()` snapshots and `.reset()`.
- Added pure Dart SVG preview engine (`renderPreview`).

### Changed
- Standardized all protocol serializers and command writers on direct byte construction.
- Decoupled `portakal_core` into an independent pure-Dart package with zero Flutter/UI dependencies.
- Updated Dart SDK minimum environment constraint to `^3.6.0`.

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

- Initial standalone release of `portakal_core` as a pure Dart package extracted from `portakal_flutter`.
- Zero Flutter/UI dependencies.
- 9 protocol-native builders (TSC, ESC/POS, ZPL, EPL, CPCL, DPL, IPL, SBPL, Star PRNT).
- Universal AST builder, 9 protocol compilers, 9 parsers.
- Character encoding subsystem for CP437, CP858, CP850, CP1252, CP866, CP857.
- Bitmap and dithering engine.
- Printer profiles database and query functions.
- Pure Dart SVG preview generator (`renderPreview`).
