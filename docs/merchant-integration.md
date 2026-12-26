# Merchant application adoption gate

Baseline: Portakal main `2d88178a89756f4e930ac066a8cc5ff5cc25f1da` (1.3.0);
Thnam app dev `4c19a7bf846df2d1749cb62ef296ef98390cbc84`. No Thnam
production or dependency changes.

## Contract

- Resolve and snapshot the label once, preview it, then compile that exact
  job. The resolved bitmap/raw bytes cannot be changed after resolution.
- Use strict compiler policy for supported features. A simulated preview
  is not proof that a specific printer accepts or prints the job.
- Preserve merchant-approved paper sizes, monochrome raster polarity,
  padding, cut/advance semantics, one-job copy count and device-specific
  transport configuration. Render Khmer into raster data where printer
  font shaping is not verified.
- Retry connection establishment only. Never retry an ambiguous physical
  write automatically; maintain operator-approved reprint and existing
  merchant operational continuity. The new `writePrintJob` helper follows
  that policy. The existing Thnam executor already has connection recovery
  and uncertainty handling; do **not** replace it just to adopt this SDK.

## Compatibility replay (virtual, not physical)

Generated a synthetic 640×1120 bitmap (80×140 mm on Thnam's 8 dots/mm
grid) using Thnam's exact `DeliveryRasterCommands` source from the
named commit. No customer/receipt information was accessed. Exercised
ordinary and compact modes and both TSPL bitmap polarity settings.

| Existing byte stream | 1.3.0 raw preview | After this change | Remaining gate |
| --- | --- | --- | --- |
| TSPL normal / compact, either polarity | Partial, 639×1119 nominal | Unchanged | Device polarity and 8-dot/mm geometry must be explicit; cannot infer ink polarity from raw bytes |
| ZPL normal / compact | Failed, unsupported protocol | Unchanged | Implement/validate raw ZPL graphics preview |
| CPCL normal EG | Partial, no bitmap items | Unchanged | Map expanded graphics |
| CPCL compact CG | Failed, unsupported binary framing | Unchanged | Length-bounded binary CG parser and raster-pixel tests |
| ESC/POS normal raster | Partial, cropped to 639×400 | Partial, 640×1120 | Device clipping and feed/cut are still simulated |
| ESC/POS compact raster | Partial, cropped to 639×400 | Partial, 639×1120 | Canvas width is nominal when rightmost white bytes are cropped |

The ESC/POS correction removes the extra eight invented rows between raster
bands and expands the effective canvas for recognized images. Normal-mode
band geometry follows the [Epson GS v 0 reference](https://download4.epson.biz/sec_pubs/pos/reference_en/escpos/gs_lv_0.html);
the existing command is still model-dependent and no hardware support is
inferred. Non-normal modes remain diagnostic/approximate. Partial or failed
reconstruction must not be presented as the exact physical result.

## Adoption order

1. Publish only after package tests, API compatibility review and approval.
2. For Thnam, start with an optional diagnostic preview in development, not
   a replacement for the existing raster preview, print commands or executor.
3. Close raw CPCL EG/CG and ZPL mismatches and explicit TSPL bitmap polarity
   using byte-length framing and exact pixel comparisons. Check real
   delivery, invoice, prescription and product-label fixture shapes.
4. Smoke test Windows, Android, iOS and applicable transport combinations
   with the same merchant-approved physical printers. Compare label
   dimensions, Khmer legibility, QR/barcode scanning, repeated jobs,
   uncertain delivery and deliberate reprints. Record printer/firmware and
   actual outputs. Only then replace duplicate production code one family
   at a time.

No new paid infrastructure, hardware access, package publication, main
merge or merchant deployment is part of this change.

## Follow-up: horizontal CPCL and ZPL raster reconstruction (draft)

The new decoder covers Thnam's exact command forms on the baseline above:
CPCL horizontal EG/CG at declared dot positions and ZPL ^XA, ^PW, ^LL,
^LH0,0, ^FO, ^GFA (hex or comma row padding), ^FS and optional ^PQ1 before
^XZ. See [CPCL graphics framing](https://cpws.zebra.com/cpws/docs/comtec/cgcommand.pdf),
[ZPL graphic field](https://docs.zebra.com/us/en/printers/software/zpl-pg/c-zpl-zpl-commands/r-zpl-gf.html)
and [ZPL row padding](https://docs.zebra.com/us/en/printers/software/zpl-pg/c-zpl-adv-techn-advanced-techniques/c-zpl-adv-techn-reducing-download-time-graphic-images.html).

This is not general printer emulation: the ZPL subset rejects unsupported
state, binary/incompatible compression, malformed fields, multiple labels
and out-of-canvas images. CPCL vertical graphics and multiline EG remain
unsupported; each graphic stream has a bounded 512 KiB decoded raster
budget. The ZPL DPI is assumed (203); geometry is expressed in dots.
Existing compiler output and physical send code are unchanged. New tests
compare reconstructed black pixels with synthetic 640×1120 raster jobs,
including cropped bands, embedded CR/LF, row padding, invalid lengths,
invalid encodings and immutable input bytes.

Acceptance pending: run Core unit tests and analyzer/API snapshot generator,
Flutter example tests, exact Thnam byte replay for all four label types,
and physical printer checks. Source review alone is not verification.

## Calibrated preview profiles (next stage)

Use the existing immutable `PrinterProfile` catalog, not a second device
registry. `paperWidth` is physical media width; `dotsPerLine` is the printable
head width and must be configured independently. Optional `paperHeightMm`,
`dotsPerMm`, `tsplBitmapInverted`, `connectionKind`, `chunkSize`,
`chunkDelayMs`, `speed` and `density` allow applications to keep one
configuration per verified printer without changing existing defaults.

```dart
const profile = PrinterProfile(
  name: 'My calibrated label printer',
  vendor: 'Custom',
  language: 'tsc',
  paperWidth: 80,
  dotsPerLine: 640,
  dpi: 203,
  dotsPerMm: 8,
  paperHeightMm: 140,
  tsplBitmapInverted: true, // only after verifying this printer's polarity
  connectionKind: PrinterConnectionKind.bluetoothLowEnergy,
  chunkSize: 512,
  chunkDelayMs: 0,
  speed: 4,
  density: 8,
  features: PrinterFeatures(),
);
final preview = previewFromBytes(bytes, printerProfile: profile);
```

203 DPI is nominal; a configured pitch of 8 produces exactly 640×1120 dots
for 80×140 mm. At a configured pitch of 12 the same dimensions produce
960×1680 dots. At 11.8 they produce 944×1652. TSC's
[TE Series specifications](https://fs.tscprinters.com/system/files/te_series_en_web_20261016.pdf)
list nominal 8/12 dots/mm; the [user manual](https://fs.tscprinters.com/system/files/31-0650003-00_te200_user_manual_en_c.pdf)
also lists 11.8 for the 300 DPI dot size, so customize the pitch against the
actual device. Do not infer pitch from media width or bitmap size.

The preview preserves the old no-profile path. Explicit profile pitch is
used for TSPL physical SIZE units; dot units and binary data are not rescaled.
TSPL inversion operates on a decoded pixel copy, never input bytes.
ZPL preserves explicit dot geometry and uses profile DPI for metadata.
CPCL preserves the session DPI and WIDTH; ESC/POS uses configured printable
head width instead of a nominal paper-width approximation. Width and fixed
stock clipping risk is diagnostic, not a hidden crop or automatic rewrite.

Connection, speed and density are metadata until an application explicitly
selects a compatible transport and compiler configuration; they do not
modify existing compiled jobs. Virtual transport honors configured chunks
and bounded delay, never sends to hardware, and reports local throughput
separately from a successful physical transport write. No model/connection
compatibility is inferred. Do not change Thnam's executor, template geometry
or physical defaults before physical UAT.

The new synthetic fixture tests exercise delivery (640×1120), invoice
(576×1600), prescription (400×240) and product (320×160) across four protocols
and normal/compact modes (32 cases). They preserve full ink positions,
including CR/LF inside raster data and trailing blank receipt stripes. These
are representative wire fixtures, not exact replay of all Thnam workflows;
exact source replay and hardware checks remain separate required acceptance.
