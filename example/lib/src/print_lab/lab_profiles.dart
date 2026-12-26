import 'package:portakal_core/portakal_core.dart';

/// Synthetic presets are deliberately not claims about a specific physical device.
const _labPresets = <String, PrinterProfile>{
  'virtual-tspl-203': PrinterProfile(
    name: 'Virtual TSPL 203 DPI / 8 dots/mm',
    vendor: 'Virtual',
    language: 'tsc',
    paperWidth: 80,
    dotsPerLine: 640,
    dpi: 203,
    dotsPerMm: 8,
    chunkSize: 512,
    chunkDelayMs: 0,
    features: PrinterFeatures(),
  ),
  'virtual-tspl-300': PrinterProfile(
    name: 'Virtual TSPL 300 DPI / 12 dots/mm',
    vendor: 'Virtual',
    language: 'tsc',
    paperWidth: 80,
    dotsPerLine: 960,
    dpi: 300,
    dotsPerMm: 12,
    chunkSize: 512,
    chunkDelayMs: 0,
    features: PrinterFeatures(),
  ),
};

final labProfiles = Map<String, PrinterProfile>.unmodifiable({
  ..._labPresets,
  for (final entry in printerProfiles.entries)
    if (const {'tsc', 'cpcl', 'zpl', 'escpos'}.contains(entry.value.language))
      entry.key: entry.value,
});

/// Return a new profile: do not mutate a shared model preset.
PrinterProfile profileWithPreviewOverrides(
  PrinterProfile base, {
  double? dotsPerMm,
  bool? tsplBitmapInverted,
  int? chunkSize,
  int? chunkDelayMs,
}) => PrinterProfile(
  name: base.name,
  vendor: base.vendor,
  language: base.language,
  paperWidth: base.paperWidth,
  dotsPerLine: base.dotsPerLine,
  dpi: base.dpi,
  usbVendorId: base.usbVendorId,
  features: base.features,
  dotsPerMm: dotsPerMm ?? base.dotsPerMm,
  paperHeightMm: base.paperHeightMm,
  tsplBitmapInverted: tsplBitmapInverted ?? base.tsplBitmapInverted,
  connectionKind: base.connectionKind,
  chunkSize: chunkSize ?? base.chunkSize,
  chunkDelayMs: chunkDelayMs ?? base.chunkDelayMs,
  speed: base.speed,
  density: base.density,
);
