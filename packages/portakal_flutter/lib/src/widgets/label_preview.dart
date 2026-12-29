import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:portakal_core/portakal_core.dart' hide Column;

/// Flutter widget that previews a label before printing.
///
/// Supports three construction paths:
/// 1. [LabelPreview.new] — Simple developer experience accepting a mutable [LabelBuilder].
/// 2. [LabelPreview.resolved] — Canonical preview-before-print workflow accepting an immutable [ResolvedLabel].
/// 3. [LabelPreview.scene] — Direct rendering of a canonical [PreviewScene].
class LabelPreview extends StatelessWidget {
  final PreviewScene scene;
  final Color backgroundColor;
  final Color canvasColor;
  final Color borderColor;
  final bool showMeta;

  /// Controls how the logical label is fitted to the preview canvas.
  ///
  /// [BoxFit.contain] (default) preserves the entire label's aspect ratio.
  /// Cropping or stretching modes change only the on-screen view, not the
  /// resolved print job.
  final BoxFit fit;

  /// Creates a label preview widget from a mutable [LabelBuilder].
  ///
  /// For interactive flows or preview-before-print approval dialogues, prefer
  /// [LabelPreview.resolved] with a pre-resolved [ResolvedLabel] job.
  LabelPreview({
    super.key,
    required LabelBuilder label,
    this.backgroundColor = const Color(0xFFF5F5F4),
    this.canvasColor = Colors.white,
    this.borderColor = const Color(0xFFE5E5E5),
    this.showMeta = true,
    this.fit = BoxFit.contain,
  }) : scene = PreviewScene.fromBuilder(label);

  /// Creates a label preview widget from an immutable [ResolvedLabel] job.
  ///
  /// This guarantees that the exact logical print job displayed in the preview
  /// is identical to the job compiled to printer bytes via `compileResolved(job)`.
  LabelPreview.resolved({
    super.key,
    required ResolvedLabel job,
    this.backgroundColor = const Color(0xFFF5F5F4),
    this.canvasColor = Colors.white,
    this.borderColor = const Color(0xFFE5E5E5),
    this.showMeta = true,
    this.fit = BoxFit.contain,
  }) : scene = PreviewScene.fromResolved(job);

  /// Creates a label preview widget directly from a canonical [PreviewScene].
  const LabelPreview.scene({
    super.key,
    required this.scene,
    this.backgroundColor = const Color(0xFFF5F5F4),
    this.canvasColor = Colors.white,
    this.borderColor = const Color(0xFFE5E5E5),
    this.showMeta = true,
    this.fit = BoxFit.contain,
  });

  @override
  Widget build(BuildContext context) {
    // Raw byte previews and caller-built scenes can contain invalid geometry.
    // Do not let a malformed print job crash the surrounding merchant screen.
    if (scene.widthDots <= 0 || scene.heightDots <= 0 || scene.dpi <= 0) {
      return Semantics(
        label: 'Print preview unavailable: invalid label dimensions or DPI',
        child: const Center(
          child: Text(
            'Preview unavailable',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );
    }

    final widthDots = scene.widthDots.toDouble();
    final heightDots = scene.heightDots.toDouble();
    final canvasRatio = widthDots / heightDots;

    final widthMm = (widthDots / scene.dpi * 25.4).round();
    final heightMm = (heightDots / scene.dpi * 25.4).round();

    return Semantics(
      label:
          'Print preview, $widthMm by $heightMm millimeters, ${scene.widthDots} by ${scene.heightDots} dots',
      image: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final hasFiniteWidth = constraints.maxWidth.isFinite;
          final hasFiniteHeight = constraints.maxHeight.isFinite;

          // Reserve exactly the same space that will be laid out. Metadata is
          // optional; prefer a visible canvas if a parent has very little room.
          const metadataBarHeight = 18.0;
          final displayMeta = showMeta &&
              (!hasFiniteHeight || constraints.maxHeight > metadataBarHeight);
          final metaHeight = displayMeta ? metadataBarHeight : 0.0;
          final maxCanvasHeight = hasFiniteHeight
              ? constraints.maxHeight - metaHeight
              : double.infinity;

          double targetWidth;
          double targetCanvasHeight;

          if (hasFiniteWidth && hasFiniteHeight) {
            if (fit == BoxFit.contain) {
              targetWidth = math.min(
                constraints.maxWidth,
                maxCanvasHeight * canvasRatio,
              );
              targetCanvasHeight = math.min(
                maxCanvasHeight,
                targetWidth / canvasRatio,
              );
            } else {
              // Other BoxFit modes act on the available viewport; the painter
              // applies the actual scale and crop in logical printer dots.
              targetWidth = constraints.maxWidth;
              targetCanvasHeight = maxCanvasHeight;
            }
          } else if (hasFiniteWidth) {
            targetWidth = constraints.maxWidth;
            targetCanvasHeight = targetWidth / canvasRatio;
          } else if (hasFiniteHeight) {
            targetCanvasHeight = maxCanvasHeight;
            targetWidth = targetCanvasHeight * canvasRatio;
          } else {
            targetWidth = 320.0;
            targetCanvasHeight = targetWidth / canvasRatio;
          }

          if (targetWidth <= 0 || targetCanvasHeight <= 0) {
            return const SizedBox.shrink();
          }

          return Center(
            child: SizedBox(
              width: targetWidth,
              height: targetCanvasHeight + metaHeight,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _LabelPreviewPainter(
                          scene: scene,
                          backgroundColor: backgroundColor,
                          canvasColor: canvasColor,
                          borderColor: borderColor,
                          fit: fit,
                        ),
                      ),
                    ),
                  ),
                  if (displayMeta)
                    SizedBox(
                      height: metaHeight,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '${scene.widthDots}x${scene.heightDots} dots (${scene.dpi} DPI)',
                          maxLines: 1,
                          style: const TextStyle(
                            color: Color(0xFFA1A1AA),
                            fontSize: 10,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _LabelPreviewPainter extends CustomPainter {
  final PreviewScene scene;
  final Color backgroundColor;
  final Color canvasColor;
  final Color borderColor;
  final BoxFit fit;

  const _LabelPreviewPainter({
    required this.scene,
    required this.backgroundColor,
    required this.canvasColor,
    required this.borderColor,
    required this.fit,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final sceneSize = Size(
      scene.widthDots.toDouble(),
      scene.heightDots.toDouble(),
    );
    final viewport = Offset.zero & size;
    final fitted = applyBoxFit(fit, sceneSize, size);
    if (fitted.source.isEmpty || fitted.destination.isEmpty) return;
    final source = Alignment.center.inscribe(
      fitted.source,
      Offset.zero & sceneSize,
    );
    final destination = Alignment.center.inscribe(
      fitted.destination,
      viewport,
    );

    final bgPaint = Paint()..color = backgroundColor;
    final labelPaint = Paint()..color = canvasColor;
    final borderPaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;

    canvas.drawRect(viewport, bgPaint);
    canvas.drawRect(destination, labelPaint);
    canvas.drawRect(destination, borderPaint);

    canvas.save();
    canvas.clipRect(destination);
    canvas.translate(destination.left, destination.top);
    canvas.scale(
      destination.width / source.width,
      destination.height / source.height,
    );
    canvas.translate(-source.left, -source.top);
    canvas.clipRect(Offset.zero & sceneSize);

    for (final item in scene.items) {
      _drawItem(canvas, item);
    }

    canvas.restore();
  }

  void _drawItem(Canvas canvas, PreviewItem item) {
    switch (item) {
      case PreviewTextItem():
        _drawText(canvas, item);
      case PreviewRectItem():
        _drawRect(canvas, item);
      case PreviewLineItem():
        _drawLine(canvas, item);
      case PreviewCircleItem():
        _drawCircle(canvas, item);
      case PreviewOvalItem():
        _drawOval(canvas, item);
      case PreviewBarcodeItem():
        _drawBarcode(canvas, item);
      case PreviewQrItem():
        _drawQr(canvas, item);
      case PreviewPlaceholderItem():
        _drawPlaceholder(canvas, item);
      case PreviewBitmapItem():
        _drawBitmap(canvas, item);
    }
  }

  void _drawText(Canvas canvas, PreviewTextItem item) {
    final color = item.isReverse ? Colors.white : Colors.black;

    final textStyle = TextStyle(
      color: color,
      fontSize: item.fontSize.toDouble(),
      fontWeight: item.bold ? FontWeight.bold : FontWeight.normal,
      decoration:
          item.underline ? TextDecoration.underline : TextDecoration.none,
      fontFamily: item.font == '0' ? null : 'monospace',
    );

    // Layout in unscaled local dots; applying the scale to an already
    // positioned center/right offset moves the anchor a second time.
    final xScale = math.max(1, item.xScale).toDouble();
    final maxWidth = item.maxWidth == null
        ? double.infinity
        : math.max(0, item.maxWidth!).toDouble() / xScale;
    final painter = TextPainter(
      text: TextSpan(text: item.text, style: textStyle),
      textDirection: TextDirection.ltr,
      textAlign: switch (item.align) {
        'center' => TextAlign.center,
        'right' => TextAlign.right,
        _ => TextAlign.left,
      },
    );
    try {
      painter.layout(
        minWidth: maxWidth.isFinite ? maxWidth : 0,
        maxWidth: maxWidth,
      );
      canvas.save();
      try {
        canvas.translate(item.x, item.y);
        if (item.rotation != 0) {
          canvas.rotate((item.rotation * math.pi) / 180.0);
        }
        canvas.scale(xScale, 1.0);
        painter.paint(canvas, Offset.zero);
      } finally {
        canvas.restore();
      }
    } finally {
      painter.dispose();
    }
  }

  void _drawRect(Canvas canvas, PreviewRectItem item) {
    final color =
        item.color == PreviewColor.white ? Colors.white : Colors.black;
    final rect = Rect.fromLTWH(item.x, item.y, item.width, item.height);

    if (item.radius > 0) {
      final rrect = RRect.fromRectAndRadius(rect, Radius.circular(item.radius));
      if (item.isFilled) {
        canvas.drawRRect(rrect, Paint()..color = color);
      } else {
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = item.thickness,
        );
      }
    } else {
      if (item.isFilled) {
        canvas.drawRect(rect, Paint()..color = color);
      } else {
        canvas.drawRect(
          rect,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = item.thickness,
        );
      }
    }
  }

  void _drawLine(Canvas canvas, PreviewLineItem item) {
    final color =
        item.color == PreviewColor.white ? Colors.white : Colors.black;
    canvas.drawLine(
      Offset(item.x1, item.y1),
      Offset(item.x2, item.y2),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = item.thickness,
    );
  }

  void _drawCircle(Canvas canvas, PreviewCircleItem item) {
    final color =
        item.color == PreviewColor.white ? Colors.white : Colors.black;
    final center = Offset(item.cx, item.cy);

    if (item.isFilled) {
      canvas.drawCircle(center, item.radius, Paint()..color = color);
    } else {
      canvas.drawCircle(
        center,
        item.radius,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = item.thickness,
      );
    }
  }

  void _drawOval(Canvas canvas, PreviewOvalItem item) {
    final color =
        item.color == PreviewColor.white ? Colors.white : Colors.black;
    final rect = Rect.fromCenter(
      center: Offset(item.cx, item.cy),
      width: item.rx * 2.0,
      height: item.ry * 2.0,
    );

    canvas.drawOval(
      rect,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = item.thickness,
    );
  }

  void _drawBarcode(Canvas canvas, PreviewBarcodeItem item) {
    final isRotated = item.rotation != 0;
    if (isRotated) {
      canvas.save();
      canvas.translate(item.x, item.y);
      canvas.rotate((item.rotation * math.pi) / 180.0);
    }

    final bgPaint = Paint()..color = Colors.white;
    final bgRect = isRotated
        ? Rect.fromLTWH(0, 0, item.width, item.height)
        : Rect.fromLTWH(item.x, item.y, item.width, item.height);
    canvas.drawRect(bgRect, bgPaint);

    final barPaint = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (final bar in item.bars) {
      final rect = isRotated
          ? Rect.fromLTWH(
              bar.targetX,
              bar.targetY,
              bar.targetWidth,
              bar.targetHeight,
            )
          : Rect.fromLTWH(
              item.x + bar.targetX,
              item.y + bar.targetY,
              bar.targetWidth,
              bar.targetHeight,
            );
      canvas.drawRect(rect, barPaint);
    }

    if (item.readable) {
      final painter = TextPainter(
        text: TextSpan(
          text: item.payload,
          style: const TextStyle(
            color: Colors.black,
            fontSize: 10,
            fontFamily: 'monospace',
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      final textX = isRotated
          ? (item.width - painter.width) / 2.0
          : item.x + (item.width - painter.width) / 2.0;
      final textY = isRotated
          ? item.height - painter.height
          : item.y + item.height - painter.height;

      painter.paint(canvas, Offset(textX, textY));
      painter.dispose();
    }

    if (isRotated) {
      canvas.restore();
    }
  }

  void _drawQr(Canvas canvas, PreviewQrItem item) {
    final isRotated = item.rotation != 0;
    if (isRotated) {
      canvas.save();
      canvas.translate(item.x, item.y);
      canvas.rotate((item.rotation * math.pi) / 180.0);
    }

    final bgRect = isRotated
        ? Rect.fromLTWH(0, 0, item.width, item.height)
        : Rect.fromLTWH(item.x, item.y, item.width, item.height);
    canvas.drawRect(bgRect, Paint()..color = Colors.white);

    final modulePaint = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (final m in item.modules) {
      final rect = isRotated
          ? Rect.fromLTWH(
              m.targetX,
              m.targetY,
              m.targetWidth,
              m.targetHeight,
            )
          : Rect.fromLTWH(
              item.x + m.targetX,
              item.y + m.targetY,
              m.targetWidth,
              m.targetHeight,
            );
      canvas.drawRect(rect, modulePaint);
    }

    if (isRotated) {
      canvas.restore();
    }
  }

  void _drawPlaceholder(Canvas canvas, PreviewPlaceholderItem item) {
    final isRotated = item.rotation != 0;
    if (isRotated) {
      canvas.save();
      canvas.translate(item.x, item.y);
      canvas.rotate((item.rotation * math.pi) / 180.0);
    }

    final localRect = isRotated
        ? Rect.fromLTWH(0, 0, item.width, item.height)
        : Rect.fromLTWH(item.x, item.y, item.width, item.height);

    canvas.drawRect(localRect, Paint()..color = const Color(0xFFE4E4E7));
    canvas.drawRect(
      localRect,
      Paint()
        ..color = const Color(0xFF71717A)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );

    final textPainter = TextPainter(
      text: TextSpan(
        text: item.label,
        style: TextStyle(
          color: const Color(0xFF18181B),
          fontSize: item.kind == PreviewPlaceholderKind.barcode ? 10 : 8,
          fontFamily: 'monospace',
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: math.max(1.0, item.width - 8));

    final textOffset = isRotated
        ? Offset(
            4,
            item.kind == PreviewPlaceholderKind.barcode
                ? (item.height - textPainter.height) / 2.0
                : 4,
          )
        : Offset(
            item.x + 4,
            item.kind == PreviewPlaceholderKind.barcode
                ? item.y + (item.height - textPainter.height) / 2.0
                : item.y + 4,
          );

    textPainter.paint(canvas, textOffset);
    textPainter.dispose();

    if (isRotated) {
      canvas.restore();
    }
  }

  void _drawBitmap(Canvas canvas, PreviewBitmapItem item) {
    final paint = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (final span in item.spans) {
      canvas.drawRect(
        Rect.fromLTWH(
          span.targetX,
          span.targetY,
          span.targetWidth,
          span.targetHeight,
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _LabelPreviewPainter oldDelegate) {
    return oldDelegate.scene != scene ||
        oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.canvasColor != canvasColor ||
        oldDelegate.borderColor != borderColor ||
        oldDelegate.fit != fit;
  }
}
