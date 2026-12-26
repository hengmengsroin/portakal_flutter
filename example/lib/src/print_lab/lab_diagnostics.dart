import 'dart:math' as math;

import 'package:portakal_core/portakal_core.dart';

typedef _Bounds = ({double left, double top, double right, double bottom});

_Bounds _box(double x, double y, double w, double h, [int rotation = 0]) {
  final angle = rotation * math.pi / 180;
  final cos = math.cos(angle);
  final sin = math.sin(angle);
  final corners = [
    (0.0, 0.0), (w, 0.0), (0.0, h), (w, h),
  ];
  final xs = corners.map((p) => x + p.$1 * cos - p.$2 * sin);
  final ys = corners.map((p) => y + p.$1 * sin + p.$2 * cos);
  return (left: xs.reduce((a, b) => math.min(a, b)), top: ys.reduce((a, b) => math.min(a, b)),
      right: xs.reduce((a, b) => math.max(a, b)), bottom: ys.reduce((a, b) => math.max(a, b)));
}

_Bounds? _bounds(PreviewItem item) => switch (item) {
  PreviewBitmapItem() => _box(item.x, item.y, item.width, item.height),
  PreviewQrItem() => _box(item.x, item.y, item.width, item.height, item.rotation),
  PreviewBarcodeItem() => _box(item.x, item.y, item.width, item.height, item.rotation),
  PreviewPlaceholderItem() => _box(item.x, item.y, item.width, item.height, item.rotation),
  PreviewRectItem() => _box(item.x, item.y, item.width, item.height),
  PreviewLineItem() => (
    left: math.min(item.x1, item.x2), top: math.min(item.y1, item.y2),
    right: math.max(item.x1, item.x2), bottom: math.max(item.y1, item.y2),
  ),
  PreviewCircleItem() => _box(item.cx - item.radius, item.cy - item.radius,
      item.radius * 2, item.radius * 2),
  PreviewOvalItem() => _box(item.cx - item.rx, item.cy - item.ry,
      item.rx * 2, item.ry * 2),
  // Printer-resident font metrics are not authoritative. Check anchors only.
  PreviewTextItem() => _box(item.x, item.y, 0, 0),
};

bool _outside(_Bounds b, double w, double h) =>
    !b.left.isFinite || !b.top.isFinite || !b.right.isFinite || !b.bottom.isFinite ||
    b.left < -0.000001 || b.top < -0.000001 ||
    b.right > w + 0.000001 || b.bottom > h + 0.000001;

bool _intersects(_Bounds a, _Bounds b) =>
    a.left < b.right && a.right > b.left &&
    a.top < b.bottom && a.bottom > b.top;

/// Heuristics, not a barcode verifier. Never claim hardware scan success.
List<String> inspectLabScene(PreviewScene scene, {PrinterProfile? profile}) {
  final messages = <String>[];
  final width = math.min(scene.widthDots,
      profile?.dotsPerLine ?? scene.widthDots).toDouble();
  final mediaHeight = profile?.paperHeightMm;
  final pitch = profile?.dotsPerMm ?? (profile?.dpi ?? scene.dpi) / 25.4;
  final height = mediaHeight != null && pitch.isFinite && pitch > 0
      ? math.min(scene.heightDots.toDouble(), mediaHeight * pitch)
      : scene.heightDots.toDouble();

  // Bound the diagnostic workload for imported/untrusted jobs.
  final items = scene.items.take(512).toList();
  final bounds = items.map(_bounds).toList();
  var clipped = 0;
  var codeCount = 0;
  var risks = 0;
  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    final b = bounds[i];
    if (b != null && _outside(b, width, height)) clipped++;
    if (item is PreviewPlaceholderItem) {
      risks++;
      continue;
    }
    if (item is PreviewQrItem || item is PreviewBarcodeItem) {
      codeCount++;
      if (item is PreviewQrItem && (item.moduleSize < 2 || item.quietZone < 4)) {
        risks++;
      }
      if (item is PreviewBarcodeItem &&
          (item.quietZone <= 0 || item.bars.any((bar) => bar.targetWidth < 1))) {
        risks++;
      }
      if (b != null && codeCount <= 64) {
        for (var j = 0; j < items.length; j++) {
          if (i == j || bounds[j] == null) continue;
          final other = items[j];
          final ob = bounds[j]!;
          // A surrounding outline is not a filled background; avoid flagging
          // every code inside an ordinary label frame.
          if (other is PreviewRectItem && !other.isFilled &&
              b.left > ob.left && b.right < ob.right &&
              b.top > ob.top && b.bottom < ob.bottom) continue;
          final overlap = other is PreviewTextItem
              ? other.x > b.left && other.x < b.right &&
                  other.y > b.top && other.y < b.bottom
              : _intersects(b, ob);
          if (overlap) {
            risks++;
            break;
          }
        }
      }
    }
  }
  if (clipped > 0) messages.add('Clipping risk: $clipped visual items or text anchors cross the canvas or printhead.');
  if (risks > 0) messages.add('Barcode/QR layout risk: $risks warnings (size, whitespace, overlap or unsupported encoding).');
  if (scene.items.length > items.length || codeCount > 64) {
    messages.add('Inspection bounded; remaining items require manual review.');
  }
  if (codeCount == 0 && items.any((e) => e is PreviewBitmapItem)) {
    messages.add('Raster-only artwork: embedded barcodes cannot be assessed structurally.');
  }
  messages.add('Text extents and physical barcode scannability still need device checks.');
  return List.unmodifiable(messages);
}
