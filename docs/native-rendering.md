# Opt-in native text/barcode rendering

The existing raster printable-widget workflow remains the default. Native fonts
are not equivalent to Flutter fonts, and the library cannot recover semantic
content from a widget image, nor prove that two authored representations match.

Use `planNativeRendering` with an equivalent raster job and an explicitly
authored list of `NativePrintField.text` and `NativePrintField.code128` entries.
The protocol and exact printer/media profile must correspond to both jobs.
Set `nativeLayoutVerified: true` only after checking native text, label geometry,
paper feed, and actual barcode scanning on that printer. For page languages,
positions are given in dots; ESC/POS is sequential and both coordinates must
remain zero. Non-ASCII text (including Khmer), unsupported punctuation,
ambiguous barcode data, overlap, clipping, unsupported profiles, or a candidate
which is no smaller all retain the original immutable raster bytes.

The result exposes the selected bytes, decision, original and candidate byte
counts, and saved bytes. For a software comparison or deliberate physical trial,
set `inspectUnverifiedCandidate: true` without setting `nativeLayoutVerified`.
Inspect `nativeCandidateBytes` (if available); `bytes` still contains the
unmodified raster. In the example app, select Widget Preview → Native comparison,
capture the sample, and inspect the unverified candidate in Virtual Print Lab. Choose once before transport. Never send the alternate
representation as an automatic retry after a failed/uncertain write.

Example for a synthetic 576×256-dot product label (ESC/POS uses zero y positions):

```dart
final plan = planNativeRendering(
  rasterBytes: existingRasterBytes,
  profile: exactPrinterProfile,
  protocol: PreviewByteProtocol.tsc,
  heightDots: 256,
  nativeLayoutVerified: physicallyAccepted,
  fields: const [
    NativePrintField.text('Order 123'),
    NativePrintField.code128('ORDER-123', y: 100),
  ],
);
```

The measured reduction for a synthetic 18,432-byte uncompressed raster *payload*
compared to the native candidates is over 99%; this is a size comparison, not
proof of visual equivalence or physical printing speed. Compare real full jobs
using the exact byte counts reported by the planner.

Preview limitations: printer-resident fonts and paper motion are approximate.
The supported CPCL inline TEXT and horizontal Code 128 subset and ESC/POS
Code Set B barcodes are now mapped, including receipt width alignment. Other
CPCL formats remain incomplete; ZPL raw preview is raster-only and explicitly
reports unsupported native fields.
Native command generation is not certified by these previews. The new CPCL
candidate uses inline text data per the
[Zebra CPCL Programming Manual, p. 27](https://www.zebra.com/content/dam/support-dam/en/documentation/unrestricted/guide/software/cpcl-pm-en.pdf#page=27);
legacy builder behavior remains unchanged. ZPL uses two-dot module width
([Zebra ^BY](https://docs.zebra.com/us/en/printers/software/zpl-pg/c-zpl-zpl-commands/r-zpl-by.html))
and [^BC](https://docs.zebra.com/us/en/printers/software/zpl-pg/c-zpl-zpl-commands/r-zpl-bc.html).
