import 'package:flutter/material.dart';

// ── YOLO config ──────────────────────────────────────────────────────────────

class YoloConfig {
  static const int inputSize = 640;
  static const double confThreshold = 0.25;
  static const double iouThreshold = 0.45;
  static const int numClasses = 6;

  /// Custom classes from assets/yolo/data.yaml.
  static const Set<int> relevantClasses = {
    0, // 0
    1, // 1
    2, // bus
    3, // head
    4, // helmet
    5, // person
  };
}

// ── Detection result ──────────────────────────────────────────────────────────

class Detection {
  /// Normalised bounding box [0..1] in image space.
  final Rect bbox; // left, top, right, bottom all normalised
  final int classId;
  final double confidence;
  final double? modelDistanceM;
  final double? radarDistanceM;

  const Detection({
    required this.bbox,
    required this.classId,
    required this.confidence,
    this.modelDistanceM,
    this.radarDistanceM,
  });

  String get label => yoloClasses[classId];

  /// Normalised box height (0..1) used for distance estimation.
  double get bboxHeightNorm => bbox.height;

  double? get estimatedDistanceM => radarDistanceM ?? modelDistanceM;

  bool get isRadarBacked => radarDistanceM != null;

  Detection copyWith({
    Rect? bbox,
    int? classId,
    double? confidence,
    double? modelDistanceM,
    double? radarDistanceM,
  }) {
    return Detection(
      bbox: bbox ?? this.bbox,
      classId: classId ?? this.classId,
      confidence: confidence ?? this.confidence,
      modelDistanceM: modelDistanceM ?? this.modelDistanceM,
      radarDistanceM: radarDistanceM ?? this.radarDistanceM,
    );
  }
}

class DetectionFrame {
  final List<Detection> detections;
  final int inferenceMs;
  final int captureMs;
  final int imageWidth;
  final int imageHeight;

  const DetectionFrame({
    required this.detections,
    required this.inferenceMs,
    required this.captureMs,
    required this.imageWidth,
    required this.imageHeight,
  });

  static const DetectionFrame empty = DetectionFrame(
    detections: [],
    inferenceMs: 0,
    captureMs: 0,
    imageWidth: 0,
    imageHeight: 0,
  );
}

// ── Calibration ───────────────────────────────────────────────────────────────

/// One calibration sample: stores the product (distanceM × bboxHeightNorm).
/// At runtime: estimatedDistance = referenceRatio / currentBboxHeightNorm.
class CalibrationEntry {
  final int classId;
  final double referenceRatio; // distanceM × bboxHeightNorm
  final DateTime createdAt;

  CalibrationEntry({
    required this.classId,
    required this.referenceRatio,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  String get className => yoloClasses[classId];
}

// ── YOLO class names ──────────────────────────────────────────────────────────

const List<String> yoloClasses = ['0', '1', 'bus', 'head', 'helmet', 'person'];

// ── Class colours ─────────────────────────────────────────────────────────────

const List<Color> classColors = [
  Color(0xFFFF3B30),
  Color(0xFFFF9500),
  Color(0xFFFFCC00),
  Color(0xFF34C759),
  Color(0xFF30B0C7),
  Color(0xFF007AFF),
  Color(0xFF5856D6),
  Color(0xFFFF2D55),
  Color(0xFFAF52DE),
  Color(0xFF00C7BE),
  Color(0xFF32ADE6),
  Color(0xFF64D2FF),
  Color(0xFFFF6B6B),
  Color(0xFFFFE66D),
  Color(0xFF4ECDC4),
  Color(0xFF45B7D1),
];

Color colorForClass(int classId) => classColors[classId % classColors.length];
