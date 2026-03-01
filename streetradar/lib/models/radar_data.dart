// StreetRadar data models

enum TargetState { none, moving, stationary, both }

class RadarData {
  // 9 gate energy values (gates 0-8, each gate = 0.75 m → max range ≈ 6.75 m)
  final List<int> movingGates;
  final List<int> staticGates;

  final TargetState targetState;
  final int movingDistCm;   // distance of moving target (cm)
  final int movingEnergy;   // overall moving energy (0-100)
  final int staticDistCm;   // distance of stationary target (cm)
  final int staticEnergy;   // overall stationary energy (0-100)

  static const double gateWidthM = 0.75; // metres per gate

  const RadarData({
    required this.movingGates,
    required this.staticGates,
    required this.targetState,
    required this.movingDistCm,
    required this.movingEnergy,
    required this.staticDistCm,
    required this.staticEnergy,
  });

  factory RadarData.fromJson(Map<String, dynamic> json) {
    final stateVal = (json['state'] as int? ?? 0).clamp(0, 3);
    return RadarData(
      movingGates: List<int>.from(json['mg'] as List),
      staticGates: List<int>.from(json['sg'] as List),
      targetState: TargetState.values[stateVal],
      movingDistCm: json['md'] as int? ?? 0,
      movingEnergy: json['me'] as int? ?? 0,
      staticDistCm: json['sd'] as int? ?? 0,
      staticEnergy: json['se'] as int? ?? 0,
    );
  }

  // Nearest detected distance in metres (0 = nothing detected)
  double get nearestDistanceM {
    if (movingDistCm > 0) return movingDistCm / 100.0;
    if (staticDistCm > 0) return staticDistCm / 100.0;
    return 0;
  }

  bool get hasMovingTarget =>
      targetState == TargetState.moving || targetState == TargetState.both;
}

// ---- Alert event -----------------------------------------------------------

enum AlertSeverity { info, warning, critical }

class AlertEvent {
  final DateTime timestamp;
  final int distanceCm;
  final bool isMoving;
  final AlertSeverity severity;

  const AlertEvent({
    required this.timestamp,
    required this.distanceCm,
    required this.isMoving,
    required this.severity,
  });

  String get title {
    switch (severity) {
      case AlertSeverity.critical:
        return 'Close Object Detected';
      case AlertSeverity.warning:
        return 'Object Approaching';
      case AlertSeverity.info:
        return 'Object Detected';
    }
  }

  String get subtitle =>
      '${isMoving ? "Moving" : "Stationary"} object ${(distanceCm / 100).toStringAsFixed(1)} m away';
}
