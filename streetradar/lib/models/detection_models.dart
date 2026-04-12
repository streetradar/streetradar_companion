import 'package:flutter/material.dart';

// ── YOLO config ──────────────────────────────────────────────────────────────

class YoloConfig {
  static const int inputSize = 640;
  static const double confThreshold = 0.25;
  static const double iouThreshold = 0.45;
  // YOLOv8n output: [1, 84, 8400]  (4 coords + 80 class scores)
  static const int numClasses = 80;
  static const int numDetections = 8400;

  /// COCO classes relevant to cyclist proximity safety.
  static const Set<int> relevantClasses = {
    0, // person
    1, // bicycle
    2, // car
    3, // motorcycle
    5, // bus
    7, // truck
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

  String get label => cocoClasses[classId];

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

  const DetectionFrame({
    required this.detections,
    required this.inferenceMs,
    required this.captureMs,
  });

  static const DetectionFrame empty = DetectionFrame(
    detections: [],
    inferenceMs: 0,
    captureMs: 0,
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

  String get className => cocoClasses[classId];
}

// ── COCO class names ──────────────────────────────────────────────────────────

const List<String> cocoClasses = [
  'person',
  'bicycle',
  'car',
  'motorcycle',
  'airplane',
  'bus',
  'train',
  'truck',
  'boat',
  'traffic light',
  'fire hydrant',
  'stop sign',
  'parking meter',
  'bench',
  'bird',
  'cat',
  'dog',
  'horse',
  'sheep',
  'cow',
  'elephant',
  'bear',
  'zebra',
  'giraffe',
  'backpack',
  'umbrella',
  'handbag',
  'tie',
  'suitcase',
  'frisbee',
  'skis',
  'snowboard',
  'sports ball',
  'kite',
  'baseball bat',
  'baseball glove',
  'skateboard',
  'surfboard',
  'tennis racket',
  'bottle',
  'wine glass',
  'cup',
  'fork',
  'knife',
  'spoon',
  'bowl',
  'banana',
  'apple',
  'sandwich',
  'orange',
  'broccoli',
  'carrot',
  'hot dog',
  'pizza',
  'donut',
  'cake',
  'chair',
  'couch',
  'potted plant',
  'bed',
  'dining table',
  'toilet',
  'tv',
  'laptop',
  'mouse',
  'remote',
  'keyboard',
  'cell phone',
  'microwave',
  'oven',
  'toaster',
  'sink',
  'refrigerator',
  'book',
  'clock',
  'vase',
  'scissors',
  'teddy bear',
  'hair drier',
  'toothbrush',
];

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
