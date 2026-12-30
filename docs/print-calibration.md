# Physical calibration and byte-stream simulation

Print Lab → Calibration builds the same software raster for ESC/POS, TSPL,
CPCL and ZPL. Choose the **actual printable head width** (whole bytes,
not nominal paper width), 203/300 DPI and exact dots/mm if known. The
default calibration pitches are 8 or 12 dots/mm; some devices are different.
Use media at least 40 mm tall for this job. Configure label sensor, direction
and media individually before running the target. Do not send to a device
with a mismatched protocol.

```dart
final target = createPrintCalibrationTarget(widthDots: 576, dpi: 203);
final bytes = target.compile(PreviewByteProtocol.escpos);
// Inspect the exact bytes. No printer is connected by this call.
final report = preflightPrintJob(bytes, protocol: PreviewByteProtocol.escpos);
```

- Inspect/export the actual compiled bytes in Virtual Print Lab. For TSPL,
  set the same bitmap polarity for encoding and preview; match real paper.
- Open Physical Bench to run the explicit calibration case with a connected
  printer. The demo doesn't initiate a write merely by navigating.
- Verify that the edge marks and inset frame are not clipped, black/white
  polarity is correct, fine lines are distinct, and QR and Code 128 both
  decode to `CAL-01`. Record both scans in the notes (one scan is not enough).
- Measure the two ruler spans **between their endpoint tick centers**. Use
  the expected span shown in the example. Enter the two actual measurements
  independently; the suggested horizontal and vertical pitch are advisory.
  Don't automatically apply them to profiles, speed, density or firmware.
- Compare the actual output to the raster. The simulator diagnoses command
  framing, geometry, clipping and barcode layout, but paper sensors,
  cut offsets, printer-specific fonts and hardware timing cannot be inferred
  from simulated output.

ESC/POS direct cut framing now preserves the next opcode. Explicit feed
commands are parsed and visual offsets approximate default motion units/line
spacing; physical feed and cutter offsets are not simulated. See the official
[Epson feed reference](https://download4.epson.biz/sec_pubs/pos/reference_en/escpos/esc_cj.html),
[line feed reference](https://download4.epson.biz/sec_pubs/pos/reference_en/escpos/esc_ld.html),
and [cut reference](https://download4.epson.biz/sec_pubs/pos/reference_en/escpos/gs_cv.html).
The software uses bounded decoding and does not send hardware commands,
retry print jobs, or set persistent configuration.
