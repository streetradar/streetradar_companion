import 'package:flutter/material.dart';

import '../models/detection_models.dart';

class BboxPainter extends CustomPainter {
  final List<Detection> detections;
  final Size imageSize;
  final BoxFit fit;
  final int? highlightIndex; // tapped detection index

  BboxPainter({
    required this.detections,
    required this.imageSize,
    this.fit = BoxFit.contain,
    this.highlightIndex,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final imageRect = fittedImageRect(
      imageSize: imageSize,
      outputSize: size,
      fit: fit,
    );
    for (int i = 0; i < detections.length; i++) {
      final det = detections[i];
      final color = colorForClass(det.classId);
      final isHighlighted = i == highlightIndex;

      final rect = detectionPaintRect(det.bbox, imageRect);

      // Box stroke
      canvas.drawRect(
        rect,
        Paint()
          ..color = color.withValues(alpha: isHighlighted ? 1.0 : 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = isHighlighted ? 3.0 : 2.0,
      );

      // Label background
      final label = _buildLabel(det);
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            color: Colors.white,
            fontSize: 11,
            fontWeight: FontWeight.w600,
            shadows: const [Shadow(blurRadius: 2)],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width);

      const padH = 3.0, padV = 2.0;
      final bgRect = Rect.fromLTWH(
        rect.left,
        rect.top - tp.height - padV * 2,
        tp.width + padH * 2,
        tp.height + padV * 2,
      );
      canvas.drawRect(bgRect, Paint()..color = color.withValues(alpha: 0.85));
      tp.paint(canvas, Offset(bgRect.left + padH, bgRect.top + padV));
    }
  }

  String _buildLabel(Detection det) {
    final conf = (det.confidence * 100).toStringAsFixed(0);
    final base = '${det.label} $conf%';
    if (det.estimatedDistanceM != null) {
      final d = det.estimatedDistanceM!.toStringAsFixed(1);
      return '$base  ${d}m';
    }
    return base;
  }

  @override
  bool shouldRepaint(BboxPainter old) =>
      old.detections != detections ||
      old.imageSize != imageSize ||
      old.fit != fit ||
      old.highlightIndex != highlightIndex;
}

Rect fittedImageRect({
  required Size imageSize,
  required Size outputSize,
  required BoxFit fit,
}) {
  if (imageSize.width <= 0 ||
      imageSize.height <= 0 ||
      outputSize.width <= 0 ||
      outputSize.height <= 0) {
    return Offset.zero & outputSize;
  }

  final fitted = applyBoxFit(fit, imageSize, outputSize);
  final destination = Alignment.center.inscribe(
    fitted.destination,
    Offset.zero & outputSize,
  );
  return destination;
}

Rect detectionPaintRect(Rect normalizedBox, Rect imageRect) {
  return Rect.fromLTRB(
    imageRect.left + normalizedBox.left * imageRect.width,
    imageRect.top + normalizedBox.top * imageRect.height,
    imageRect.left + normalizedBox.right * imageRect.width,
    imageRect.top + normalizedBox.bottom * imageRect.height,
  );
}
