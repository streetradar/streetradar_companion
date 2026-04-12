import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../models/radar_data.dart';

// ============================================================================
// RadarPainter
//
// Draws a bird's-eye radar view centred on the cyclist.
// The LD2410 is rear-facing, so detections appear in the bottom half.
//
// Layout:
//   • 9 concentric rings, one per gate (gate n = n×0.75 m from sensor)
//   • Ring colour = opacity based on max gate energy (moving=red, static=blue)
//   • A cyclist icon (circle + line) sits at the centre
//   • Distance labels on every other ring
// ============================================================================
class RadarPainter extends CustomPainter {
  final RadarData? data;
  final int sensitivityThreshold; // gates below this energy are ignored

  const RadarPainter({this.data, this.sensitivityThreshold = 15});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final maxR = math.min(cx, cy) * 0.92;
    final gates = data?.gateCount ?? 9;
    final gateR = maxR / gates; // pixels per gate

    // Background
    canvas.drawCircle(
      Offset(cx, cy),
      maxR,
      Paint()..color = const Color(0xFF0A0F1E),
    );

    // ---- Gate rings --------------------------------------------------------
    for (int g = gates; g >= 1; g--) {
      final r = gateR * g;

      // Base grid ring
      canvas.drawCircle(
        Offset(cx, cy),
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = const Color(0xFF1E2D4A)
          ..strokeWidth = 1,
      );

      if (data == null) continue;

      final movE = data!.movingGates[g - 1].clamp(0, 100);
      final staE = data!.staticGates[g - 1].clamp(0, 100);

      // Glowing fill for moving targets (red arc in rear half)
      if (movE > sensitivityThreshold) {
        final alpha = ((movE / 100.0) * 180).toInt().clamp(0, 200);
        _drawArc(
          canvas,
          cx,
          cy,
          r - gateR * 0.5,
          gateR * 0.85,
          const Color(0xFFE53935),
          alpha,
        );
      }

      // Glowing fill for stationary targets (blue arc in rear half)
      if (staE > sensitivityThreshold) {
        final alpha = ((staE / 100.0) * 140).toInt().clamp(0, 160);
        _drawArc(
          canvas,
          cx,
          cy,
          r - gateR * 0.5,
          gateR * 0.85,
          const Color(0xFF1565C0),
          alpha,
        );
      }
    }

    // ---- Radial guide lines ------------------------------------------------
    for (int i = 0; i < 8; i++) {
      final angle = (math.pi / 8) * i + math.pi / 2;
      canvas.drawLine(
        Offset(cx, cy),
        Offset(cx + math.cos(angle) * maxR, cy + math.sin(angle) * maxR),
        Paint()
          ..color = const Color(0xFF1E2D4A)
          ..strokeWidth = 0.5,
      );
    }

    // ---- Distance labels ---------------------------------------------------
    final gateWidthM = data?.gateWidthM ?? 0.75;
    final labelStyle = TextStyle(color: Colors.blueGrey.shade400, fontSize: 9);
    for (int g = 2; g <= gates; g += 2) {
      final r = gateR * g;
      final label = '${(g * gateWidthM).toStringAsFixed(1)} m';
      final tp = TextPainter(
        text: TextSpan(text: label, style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(cx + r - tp.width - 3, cy - tp.height - 2));
    }

    // ---- Nearest object dot ------------------------------------------------
    if (data != null && data!.nearestDistanceM > 0) {
      final distM = data!.nearestDistanceM.clamp(0.0, data!.maxRangeM);
      final dotR = (distM / data!.maxRangeM) * maxR;
      // Place dot directly "behind" the cyclist (bottom of canvas = rear)
      final dotY = cy + dotR;

      final color = data!.hasMovingTarget
          ? const Color(0xFFE53935)
          : const Color(0xFF42A5F5);

      // Outer glow
      canvas.drawCircle(
        Offset(cx, dotY),
        12,
        Paint()..color = color.withValues(alpha: 0.3),
      );
      // Inner dot
      canvas.drawCircle(Offset(cx, dotY), 6, Paint()..color = color);
    }

    // ---- Cyclist icon (centre) ---------------------------------------------
    _drawCyclist(canvas, cx, cy, 16);
  }

  // Semi-circle arc in the rear half (bottom) at radius [innerR, innerR+width]
  void _drawArc(
    Canvas canvas,
    double cx,
    double cy,
    double innerR,
    double width,
    Color color,
    int alpha,
  ) {
    final rect = Rect.fromCircle(
      center: Offset(cx, cy),
      radius: innerR + width,
    );
    canvas.drawArc(
      rect,
      0, // start at right
      math.pi, // half circle (bottom)
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = color.withValues(alpha: alpha / 255.0),
    );
  }

  void _drawCyclist(Canvas canvas, double cx, double cy, double size) {
    final bodyPaint = Paint()..color = const Color(0xFF4FC3F7);
    // Head
    canvas.drawCircle(Offset(cx, cy - size * 0.7), size * 0.28, bodyPaint);
    // Body
    canvas.drawLine(
      Offset(cx, cy - size * 0.42),
      Offset(cx, cy + size * 0.3),
      bodyPaint..strokeWidth = 2.5,
    );
    // Arms
    canvas.drawLine(
      Offset(cx - size * 0.5, cy),
      Offset(cx + size * 0.5, cy),
      bodyPaint..strokeWidth = 2.5,
    );
    // Legs
    canvas.drawLine(
      Offset(cx, cy + size * 0.3),
      Offset(cx - size * 0.35, cy + size * 0.75),
      bodyPaint..strokeWidth = 2.5,
    );
    canvas.drawLine(
      Offset(cx, cy + size * 0.3),
      Offset(cx + size * 0.35, cy + size * 0.75),
      bodyPaint..strokeWidth = 2.5,
    );
  }

  @override
  bool shouldRepaint(RadarPainter old) =>
      old.data != data || old.sensitivityThreshold != sensitivityThreshold;
}
