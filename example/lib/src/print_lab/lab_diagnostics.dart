import 'package:portakal_core/portakal_core.dart';

/// The SDK owns diagnostics; this adapter preserves the Lab's concise summaries.
List<String> inspectLabScene(PreviewScene scene, {PrinterProfile? profile}) {
  final report = inspectPrintScene(scene, printerProfile: profile);
  final messages = <String>[];
  if (report.clippedItems > 0) {
    messages.add(
      'Clipping risk: ${report.clippedItems} visual items or text anchors cross the canvas or printhead.',
    );
  }
  if (report.barcodeRisks > 0) {
    messages.add(
      'Barcode/QR layout risk: ${report.barcodeRisks} warnings (size, whitespace, overlap or unsupported encoding).',
    );
  }
  for (final issue in report.issues) {
    if (const {
      PrintPreflightCode.inspectionLimited,
      PrintPreflightCode.rasterCodesUnknown,
      PrintPreflightCode.textAndHardwareUnverified,
      PrintPreflightCode.invalidGeometry,
    }.contains(issue.code)) {
      messages.add(issue.message);
    }
  }
  return List.unmodifiable(messages);
}
