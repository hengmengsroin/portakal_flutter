## 1.5.0

- Add printable 203/300-DPI calibration targets with exact dot geometry, rulers, edge marks, fine lines, QR and Code 128; expose measured pitch as advisory only.
- Add opt-in native text/Code 128 planning and unverified candidate inspection, preserving immutable raster fallback for Khmer and complex content.
- Improve ESC/POS cut framing, feed diagnostics, Code Set B and aligned barcode/text preview; map the supported CPCL inline text and Code 128 subset. Printer-specific mechanics remain unverified.

- Add bounded single-capture Flutter widget-to-monochrome printing and immutable raster preview with four native protocols.
- Correct scaled center/right text positioning and multi-line alignment; use crisp, unsmoothed bitmap/barcode/QR painting.

- Re-export the Core print preflight, transfer plan, and safe batch transmission APIs.
- Update Core dependency to ^1.5.0 in lockstep.

## 1.4.0

### Fixed
- Respect all Flutter `BoxFit` modes; default contain keeps exact label proportions.
- Reserve a bounded metadata bar, hide it in very small viewports, and handle invalid scene dimensions/DPI without layout or rounding crashes.
- Dispose temporary text painters after drawing.
- Document byte-stream partial/failed states and reuse of prebuilt scenes for scrolling merchant previews.

### Changed
- Updated dependency constraint to `portakal_core: ^1.4.0`.

## 1.3.0

Companion Flutter package release for Portakal 1.3 byte-stream preview support.

### Added
- Re-exported `portakal_core` 1.3.0 byte-stream preview APIs (`previewFromBytes`, `parseTSPLFromBytes`, `parseCPCLFromBytes`) with TSPL and ESC/POS bitmap, 1D barcode, and QR code preview support.
- Updated dependency constraint to `portakal_core: ^1.3.0`.

## 1.2.1

### Documentation & Attribution
- Added credit and acknowledgments to [productdevbook/portakal](https://github.com/productdevbook/portakal) for the foundational TypeScript printer SDK architecture.
- Updated dependency constraint to `portakal_core: ^1.2.1`.

## 1.2.0

Companion Flutter package release for Portakal 1.2 Hybrid Layout.

### Added
- Re-exported core Hybrid Layout elements (`RowElement`, `DividerElement`, `LabelCell`, `LabelColumn`, `LabelTextAlign`, `LabelTextStyle`, `BarcodeSymbology`, `sequentialLabel`) from `portakal_core`.
- Updated `LabelPreview` with visual SVG and Canvas rendering for `RowElement` (fixed and flex columns) and `DividerElement` vector lines.
- Updated dependency constraint to `portakal_core: ^1.2.0`.

## 1.1.0

### Added
- **Preview-Before-Print Workflow**: Added `LabelPreview.resolved(job: resolvedLabel)` constructor allowing applications to render the exact resolved job that is subsequently compiled via `compileResolved(job)`.
- **Direct Scene Rendering**: Added `LabelPreview.scene(scene: previewScene)` for direct presentation of canonical `PreviewScene` models.
- **Standards-Conforming Code Rendering**: Direct visual rendering of Code 128 (Set B), Code 39, EAN-13, EAN-8, UPC-A, and 2D QR Code matrices with quiet zones in Flutter Canvas.
- **Dual-Axis Aspect Ratio Containment**: Added `fit: BoxFit.contain` parameter and robust `LayoutBuilder` constraint fitting to prevent `RenderFlex` overflow across dialogs, cards, sheets, and bounded height containers.
- **Accessibility Semantics**: Wrapped preview canvas with `Semantics` announcing physical millimeters and dot dimensions to screen readers.
- **Performance Optimization**: Wrapped painter with `RepaintBoundary` and implemented structural value equality on `_LabelPreviewPainter.shouldRepaint` to skip redundant repaints.

### Changed
- Refactored `LabelPreview` to consume canonical `PreviewScene` representation from `portakal_core`.

## 1.0.0

Stable production release of the Portakal Flutter companion package.

### Added
- Re-exported complete `portakal_core` pure-Dart engine with `ReceiptColumn` collision shielding (`hide Column`).
- Visual `LabelPreview` Flutter widget supporting real-time interactive label layout previews.
- Comprehensive Flutter integration tests and documentation examples.

### Changed
- Standardized `portakal_flutter` as a clean Flutter companion package dependent on hosted `portakal_core`.
- Updated SDK constraints to Dart `^3.6.0` and Flutter `>=3.27.0`.

### Hardware Validation
- Integrated interactive hardware test bench app supporting capability probe execution, manual override verification, and session evidence JSON export.

## 1.0.0-rc.1

- Release candidate for 1.0.0 contract freeze and external pub.dev validation.

## 0.3.0

- Split pure-Dart protocol engine into `portakal_core`.
- `portakal_flutter` is now a clean Flutter integration package providing `LabelPreview` widget rendering while re-exporting `portakal_core`.
- 100% backward compatible for existing Flutter applications importing `package:portakal_flutter/portakal_flutter.dart`.
