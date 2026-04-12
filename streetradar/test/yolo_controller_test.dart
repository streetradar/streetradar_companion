import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:streetradar/models/detection_models.dart';
import 'package:streetradar/models/radar_data.dart';
import 'package:streetradar/services/yolo_controller.dart';
import 'package:ultralytics_yolo/ultralytics_yolo.dart';

void main() {
  test(
    'mapYoloResultsToDetections keeps relevant classes and normalizes boxes',
    () {
      final results = [
        YOLOResult(
          classIndex: 2,
          className: 'car',
          confidence: 0.91,
          boundingBox: const Rect.fromLTWH(64, 48, 128, 96),
          normalizedBox: const Rect.fromLTWH(0.1, 0.1, 0.2, 0.2),
        ),
        YOLOResult(
          classIndex: 16,
          className: 'dog',
          confidence: 0.88,
          boundingBox: const Rect.fromLTWH(32, 32, 32, 32),
          normalizedBox: const Rect.fromLTWH(0.05, 0.05, 0.05, 0.05),
        ),
      ];

      final detections = mapYoloResultsToDetections(
        results,
        640,
        480,
        (_, bboxHeightNorm) => bboxHeightNorm * 10,
      );

      expect(detections, hasLength(1));
      expect(detections.single.classId, 2);
      expect(detections.single.bbox, const Rect.fromLTWH(0.1, 0.1, 0.2, 0.2));
      expect(detections.single.modelDistanceM, closeTo(2.0, 0.001));
    },
  );

  test(
    'fuseRadarDistance assigns radar distance to the strongest central detection',
    () {
      final detections = [
        Detection(
          bbox: const Rect.fromLTRB(0.05, 0.2, 0.25, 0.7),
          classId: 0,
          confidence: 0.88,
        ),
        Detection(
          bbox: const Rect.fromLTRB(0.35, 0.1, 0.8, 0.95),
          classId: 2,
          confidence: 0.91,
        ),
      ];

      final radar = RadarData(
        gateCount: 9,
        movingGates: const [0, 0, 0, 0, 0, 0, 0, 0, 0],
        staticGates: const [0, 0, 0, 0, 0, 0, 0, 0, 0],
        targetState: TargetState.moving,
        movingDistCm: 240,
        movingEnergy: 50,
        staticDistCm: 0,
        staticEnergy: 0,
      );

      final fused = fuseRadarDistance(detections, radar);

      expect(fused[0].radarDistanceM, isNull);
      expect(fused[1].radarDistanceM, closeTo(2.4, 0.001));
    },
  );

  test(
    'alertForDetection emits a critical alert for close radar-backed person',
    () {
      final detection = Detection(
        bbox: const Rect.fromLTRB(0.2, 0.1, 0.6, 0.9),
        classId: 0,
        confidence: 0.93,
        radarDistanceM: 1.4,
      );

      final alert = alertForDetection(detection, DateTime(2026, 4, 11));

      expect(alert, isNotNull);
      expect(alert!.severity, AlertSeverity.critical);
      expect(alert.objectLabel, 'person');
      expect(alert.usesRadarDistance, isTrue);
    },
  );
}
