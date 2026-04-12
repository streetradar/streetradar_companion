import 'package:flutter/material.dart';

import '../models/detection_models.dart';

class BboxPainter extends CustomPainter {
  final List<Detection> detections;
  final int? highlightIndex; // tapped detection index

  BboxPainter({required this.detections, this.highlightIndex});

  @override
  void paint(Canvas canvas, Size size) {
    for (int i = 0; i < detections.length; i++) {
      final det = detections[i];
      final color = colorForClass(det.classId);
      final isHighlighted = i == highlightIndex;

      final rect = Rect.fromLTRB(
        det.bbox.left * size.width,
        det.bbox.top * size.height,
        det.bbox.right * size.width,
        det.bbox.bottom * size.height,
      );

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
      old.detections != detections || old.highlightIndex != highlightIndex;
}
