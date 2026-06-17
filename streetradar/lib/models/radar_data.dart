// StreetRadar data models

enum TargetState { none, moving, stationary, both }

class RadarData {
  /// Number of distance gates reported by the sensor.
  /// LD2410C = 9,  LD2420 = 16
  final int gateCount;

  final List<int> movingGates; // per-gate moving energy   (0-100)
  final List<int>
  staticGates; // per-gate stationary energy (0-100; zeros for LD2420)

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
    final stateVal = (json['state'] as num? ?? 0).toInt().clamp(0, 3);
    final gn = (json['gn'] as num? ?? 5).toInt();
    List<int> gateList(String key, int count) {
      final raw = json[key];
      if (raw is! List) return List.filled(count, 0);
      return raw.map((e) => (e as num).toInt()).toList();
    }

    return RadarData(
      gateCount: gn,
      movingGates: gateList('mg', gn),
      staticGates: gateList('sg', gn),
      targetState: TargetState.values[stateVal],
      movingDistCm: (json['md'] as num?)?.toInt() ?? 0,
      movingEnergy: (json['me'] as num?)?.toInt() ?? 0,
      staticDistCm: (json['sd'] as num?)?.toInt() ?? 0,
      staticEnergy: (json['se'] as num?)?.toInt() ?? 0,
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
    final gateDist = _distanceFromGates(movingGates);
    if (gateDist > 0) return gateDist;
    return _distanceFromGates(staticGates);
  }

  /// True when the sensor reports any energy above the noise floor.
  bool get hasDetection =>
      nearestDistanceM > 0 ||
      movingEnergy > 0 ||
      staticEnergy > 0 ||
      movingGates.any((e) => e > 5) ||
      staticGates.any((e) => e > 5);

  double _distanceFromGates(List<int> gates) {
    var bestGate = -1;
    var bestEnergy = 0;
    for (var g = 0; g < gates.length; g++) {
      if (gates[g] > bestEnergy) {
        bestEnergy = gates[g];
        bestGate = g;
      }
    }
    if (bestGate < 0 || bestEnergy <= 5) return 0;
    return (bestGate + 0.5) * gateWidthM;
  }

  bool get hasMovingTarget =>
      targetState == TargetState.moving || targetState == TargetState.both;
}

// ---- Alert event -----------------------------------------------------------

enum AlertSeverity { info, warning, critical }

class AlertEvent {
  final DateTime timestamp;
  final String objectLabel;
  final double distanceM;
  final double confidence;
  final bool usesRadarDistance;
  final AlertSeverity severity;

  const AlertEvent({
    required this.timestamp,
    required this.objectLabel,
    required this.distanceM,
    required this.confidence,
    required this.usesRadarDistance,
    required this.severity,
  });

  String get title {
    switch (severity) {
      case AlertSeverity.critical:
        return '$objectLabel dangerously close';
      case AlertSeverity.warning:
        return '$objectLabel nearby';
      case AlertSeverity.info:
        return '$objectLabel detected';
    }
  }

  String get subtitle =>
      '${distanceM.toStringAsFixed(1)} m away, ${(confidence * 100).toStringAsFixed(0)}% confidence'
      '${usesRadarDistance ? ", radar-backed" : ", vision-estimated"}';
}
