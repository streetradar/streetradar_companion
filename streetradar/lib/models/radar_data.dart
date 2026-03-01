// StreetRadar data models

enum TargetState { none, moving, stationary, both }

class RadarData {
  /// Number of distance gates reported by the sensor.
  /// LD2410C = 9,  LD2420 = 16
  final int gateCount;

  final List<int> movingGates;   // per-gate moving energy   (0-100)
  final List<int> staticGates;   // per-gate stationary energy (0-100; zeros for LD2420)

  final TargetState targetState;
  final int movingDistCm;
  final int movingEnergy;
  final int staticDistCm;
  final int staticEnergy;

  const RadarData({
    required this.gateCount,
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
    final gn = json['gn'] as int? ?? 9;
    return RadarData(
      gateCount: gn,
      movingGates: List<int>.from(json['mg'] as List),
      staticGates: List<int>.from(json['sg'] as List),
      targetState: TargetState.values[stateVal],
      movingDistCm: json['md'] as int? ?? 0,
      movingEnergy: json['me'] as int? ?? 0,
      staticDistCm: json['sd'] as int? ?? 0,
      staticEnergy: json['se'] as int? ?? 0,
    );
  }

  /// Metres per gate: 0.75 m for LD2410C, 0.70 m for LD2420.
  double get gateWidthM => gateCount == 16 ? 0.70 : 0.75;

  /// Total detection range in metres.
  double get maxRangeM => gateCount * gateWidthM;

  /// Nearest detected distance in metres (0 = nothing detected).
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
