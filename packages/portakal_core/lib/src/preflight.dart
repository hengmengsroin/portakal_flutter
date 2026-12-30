import 'dart:math' as math;

import 'dart:typed_data';

import 'preview_from_bytes.dart';
import 'preview_scene.dart';
import 'profiles.dart';
import 'transport.dart';

typedef _Bounds = ({double left, double top, double right, double bottom});

_Bounds _box(double x, double y, double w, double h, [int rotation = 0]) {
  final angle = rotation * math.pi / 180;
  final cos = math.cos(angle);
  final sin = math.sin(angle);
  final corners = [(0.0, 0.0), (w, 0.0), (0.0, h), (w, h)];
  final xs = corners.map((p) => x + p.$1 * cos - p.$2 * sin);
  final ys = corners.map((p) => y + p.$1 * sin + p.$2 * cos);
  return (
    left: xs.reduce((a, b) => math.min(a, b)),
    top: ys.reduce((a, b) => math.min(a, b)),
    right: xs.reduce((a, b) => math.max(a, b)),
    bottom: ys.reduce((a, b) => math.max(a, b)),
  );
}

_Bounds? _bounds(PreviewItem item) => switch (item) {
      PreviewBitmapItem() => _box(item.x, item.y, item.width, item.height),
      PreviewQrItem() => _box(
          item.x,
          item.y,
          item.width,
          item.height,
          item.rotation,
        ),
      PreviewBarcodeItem() => _box(
          item.x,
          item.y,
          item.width,
          item.height,
          item.rotation,
        ),
      PreviewPlaceholderItem() => _box(
          item.x,
          item.y,
          item.width,
          item.height,
          item.rotation,
        ),
      PreviewRectItem() => _box(item.x, item.y, item.width, item.height),
      PreviewLineItem() => (
          left: math.min(item.x1, item.x2),
          top: math.min(item.y1, item.y2),
          right: math.max(item.x1, item.x2),
          bottom: math.max(item.y1, item.y2),
        ),
      PreviewCircleItem() => _box(
          item.cx - item.radius,
          item.cy - item.radius,
          item.radius * 2,
          item.radius * 2,
        ),
      PreviewOvalItem() => _box(
          item.cx - item.rx,
          item.cy - item.ry,
          item.rx * 2,
          item.ry * 2,
        ),
      // Printer-resident font metrics are not authoritative. Check anchors only.
      PreviewTextItem() => _box(item.x, item.y, 0, 0),
    };

bool _outside(_Bounds b, double w, double h) =>
    !b.left.isFinite ||
    !b.top.isFinite ||
    !b.right.isFinite ||
    !b.bottom.isFinite ||
    b.left < -0.000001 ||
    b.top < -0.000001 ||
    b.right > w + 0.000001 ||
    b.bottom > h + 0.000001;

bool _intersects(_Bounds a, _Bounds b) =>
    a.left < b.right &&
    a.right > b.left &&
    a.top < b.bottom &&
    a.bottom > b.top;

/// Advisory diagnostic category for simulated preflight inspection.
enum PrintPreflightCode {
  invalidGeometry,
  clippedItem,
  unsupportedCode,
  smallQrModule,
  inadequateQuietZone,
  narrowBarcodeBar,
  overlappingCode,
  inspectionLimited,
  rasterCodesUnknown,
  textAndHardwareUnverified,
  previewTooLarge,
}

/// A typed inspection finding; [itemIndex] is the zero-based scene item index.
class PrintPreflightIssue {
  final PrintPreflightCode code;
  final String message;
  final int? itemIndex;

  const PrintPreflightIssue(this.code, this.message, {this.itemIndex});
}

/// A bounded advisory inspection. No finding certifies physical scannability.
class PrintSceneInspection {
  final List<PrintPreflightIssue> issues;
  final int inspectedItems;
  final int codeCount;
  final int clippedItems;
  final int barcodeRisks;

  PrintSceneInspection._(
    List<PrintPreflightIssue> issues, {
    required this.inspectedItems,
    required this.codeCount,
    required this.clippedItems,
    required this.barcodeRisks,
  }) : issues = List.unmodifiable(issues);
}

/// Inspect a simulated scene for printhead clipping and barcode layout risks.
///
/// Printer-resident text metrics are unknown, so only text anchors are checked.
/// Raster-embedded barcodes cannot be assessed structurally. At most 512 scene
/// items and 64 code overlap checks are inspected, as in Print Lab.
PrintSceneInspection inspectPrintScene(
  PreviewScene scene, {
  PrinterProfile? printerProfile,
}) {
  final issues = <PrintPreflightIssue>[];
  final width = math
      .min(scene.widthDots, printerProfile?.dotsPerLine ?? scene.widthDots)
      .toDouble();
  final mediaHeight = printerProfile?.paperHeightMm;
  final pitch =
      printerProfile?.dotsPerMm ?? (printerProfile?.dpi ?? scene.dpi) / 25.4;
  final height = mediaHeight == null
      ? scene.heightDots.toDouble()
      : math.min(scene.heightDots.toDouble(), mediaHeight * pitch);
  if (width <= 0 ||
      scene.dpi <= 0 ||
      (mediaHeight != null && (!mediaHeight.isFinite || mediaHeight <= 0)) ||
      height <= 0 ||
      !height.isFinite ||
      !pitch.isFinite ||
      pitch <= 0) {
    return PrintSceneInspection._(
      [
        const PrintPreflightIssue(
          PrintPreflightCode.invalidGeometry,
          'Scene or profile geometry is invalid.',
        ),
      ],
      inspectedItems: 0,
      codeCount: 0,
      clippedItems: 0,
      barcodeRisks: 0,
    );
  }

  final items = scene.items.take(512).toList();
  final bounds = items.map(_bounds).toList();
  var clipped = 0;
  var codeCount = 0;
  var risks = 0;
  void risk(PrintPreflightCode code, String message, int index) {
    risks++;
    issues.add(PrintPreflightIssue(code, message, itemIndex: index));
  }

  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    final b = bounds[i];
    if (b != null && _outside(b, width, height)) {
      clipped++;
      issues.add(
        PrintPreflightIssue(
          PrintPreflightCode.clippedItem,
          'Item or text anchor crosses the printable canvas.',
          itemIndex: i,
        ),
      );
    }
    if (item is PreviewPlaceholderItem) {
      risk(
        PrintPreflightCode.unsupportedCode,
        'Preview cannot represent this item.',
        i,
      );
      continue;
    }
    if (item is PreviewQrItem || item is PreviewBarcodeItem) {
      codeCount++;
      if (item is PreviewQrItem) {
        if (item.moduleSize < 2) {
          risk(
            PrintPreflightCode.smallQrModule,
            'QR module is below 2 dots.',
            i,
          );
        }
        if (item.quietZone < 4) {
          risk(
            PrintPreflightCode.inadequateQuietZone,
            'QR quiet zone is below 4 modules.',
            i,
          );
        }
      }
      if (item is PreviewBarcodeItem) {
        if (item.quietZone <= 0) {
          risk(
            PrintPreflightCode.inadequateQuietZone,
            'Barcode has no quiet zone.',
            i,
          );
        }
        if (item.bars.any((bar) => bar.targetWidth < 1)) {
          risk(
            PrintPreflightCode.narrowBarcodeBar,
            'Barcode has a bar below 1 dot.',
            i,
          );
        }
      }
      if (b != null && codeCount <= 64) {
        for (var j = 0; j < items.length; j++) {
          if (i == j || bounds[j] == null) continue;
          final other = items[j];
          final ob = bounds[j]!;
          // A surrounding outline is not a filled background.
          if (other is PreviewRectItem &&
              !other.isFilled &&
              b.left > ob.left &&
              b.right < ob.right &&
              b.top > ob.top &&
              b.bottom < ob.bottom) {
            continue;
          }
          final overlap = other is PreviewTextItem
              ? other.x > b.left &&
                  other.x < b.right &&
                  other.y > b.top &&
                  other.y < b.bottom
              : _intersects(b, ob);
          if (overlap) {
            risk(
              PrintPreflightCode.overlappingCode,
              'Barcode/QR overlaps item $j (text checked by anchor only).',
              i,
            );
            break;
          }
        }
      }
    }
  }

  if (scene.items.length > items.length || codeCount > 64) {
    issues.add(
      const PrintPreflightIssue(
        PrintPreflightCode.inspectionLimited,
        'Inspection bounded; remaining items require manual review.',
      ),
    );
  }
  if (items.any((e) => e is PreviewBitmapItem)) {
    issues.add(
      const PrintPreflightIssue(
        PrintPreflightCode.rasterCodesUnknown,
        'Raster artwork: embedded barcodes cannot be assessed structurally.',
      ),
    );
  }
  issues.add(
    const PrintPreflightIssue(
      PrintPreflightCode.textAndHardwareUnverified,
      'Text extents and physical barcode scannability still need device checks.',
    ),
  );
  return PrintSceneInspection._(
    issues,
    inspectedItems: items.length,
    codeCount: codeCount,
    clippedItems: clipped,
    barcodeRisks: risks,
  );
}

/// Pure transfer sizing; estimates are not measured transport performance.
class PrintTransferPlan {
  final int byteCount;
  final ChunkOptions chunks;
  final int chunkCount;

  /// Minimum intentional inter-chunk pacing, excluding transport latency.
  final double pacingMilliseconds;

  /// Optional estimate from caller-measured throughput plus pacing.
  final double? estimatedMilliseconds;

  const PrintTransferPlan._({
    required this.byteCount,
    required this.chunks,
    required this.chunkCount,
    required this.pacingMilliseconds,
    required this.estimatedMilliseconds,
  });
}

/// Calculate a transfer plan using explicit chunks, profile defaults,
/// or a single write (the existing writePrintJob default).
PrintTransferPlan planPrintTransfer(
  int byteCount, {
  ChunkOptions? chunks,
  PrinterProfile? printerProfile,
  double? measuredBytesPerSecond,
}) {
  if (byteCount < 0) throw ArgumentError.value(byteCount, 'byteCount');
  final selected = chunks ??
      ChunkOptions(
        chunkSize: printerProfile?.chunkSize ?? math.max(byteCount, 1),
        chunkDelay: printerProfile?.chunkDelayMs,
      );
  if (selected.chunkSize <= 0 || (selected.chunkDelay ?? 0) < 0) {
    throw ArgumentError('Chunk size must be positive and delay non-negative.');
  }
  if (measuredBytesPerSecond != null &&
      (!measuredBytesPerSecond.isFinite || measuredBytesPerSecond <= 0)) {
    throw ArgumentError.value(measuredBytesPerSecond, 'measuredBytesPerSecond');
  }
  final count = byteCount == 0 ? 0 : 1 + (byteCount - 1) ~/ selected.chunkSize;
  final pacing = math.max(0, count - 1).toDouble() * (selected.chunkDelay ?? 0);
  final estimate = measuredBytesPerSecond == null
      ? null
      : byteCount / measuredBytesPerSecond * 1000 + pacing;
  if (estimate != null && !estimate.isFinite) {
    throw ArgumentError.value(
      measuredBytesPerSecond,
      'measuredBytesPerSecond',
      'Transfer duration is not finite.',
    );
  }
  return PrintTransferPlan._(
    byteCount: byteCount,
    chunks: selected,
    chunkCount: count,
    pacingMilliseconds: pacing,
    estimatedMilliseconds: estimate,
  );
}

/// Preflight result. Parser fidelity stays separate from advisory geometry.
class PrintPreflightReport {
  final PrintTransferPlan transfer;
  final PreviewFromBytesResult? preview;
  final PrintSceneInspection? inspection;
  final List<PrintPreflightIssue> issues;

  PrintPreflightReport._(
    this.transfer,
    this.preview,
    this.inspection,
    List<PrintPreflightIssue> issues,
  ) : issues = List.unmodifiable(issues);
}

/// Inspect a raw job without sending it, changing bytes, or claiming hardware
/// success. Above 256 KiB the transfer plan remains available but preview is
/// skipped to bound work on imported byte streams.
PrintPreflightReport preflightPrintJob(
  Uint8List bytes, {
  PreviewByteProtocol? protocol,
  PrinterProfile? printerProfile,
  double receiptWidthMm = kPreviewDefaultReceiptWidthMm,
  ChunkOptions? chunks,
  double? measuredBytesPerSecond,
}) {
  if (!receiptWidthMm.isFinite || receiptWidthMm <= 0) {
    throw ArgumentError.value(receiptWidthMm, 'receiptWidthMm');
  }
  final transfer = planPrintTransfer(
    bytes.length,
    chunks: chunks,
    printerProfile: printerProfile,
    measuredBytesPerSecond: measuredBytesPerSecond,
  );
  if (bytes.length > 256 * 1024) {
    return PrintPreflightReport._(transfer, null, null, [
      const PrintPreflightIssue(
        PrintPreflightCode.previewTooLarge,
        'Job exceeds 256 KiB software preflight preview limit.',
      ),
    ]);
  }
  final preview = previewFromBytes(
    bytes,
    protocol: protocol,
    receiptWidthMm: receiptWidthMm,
    printerProfile: printerProfile,
  );
  final scene = preview.scene;
  final inspection = scene == null
      ? null
      : inspectPrintScene(scene, printerProfile: printerProfile);
  return PrintPreflightReport._(
    transfer,
    preview,
    inspection,
    inspection?.issues ?? const [],
  );
}
