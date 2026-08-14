// StreetRadar data models — HLK-LD2451 vehicle radar

/// Motion direction relative to the radar module.
enum TargetDirection { approaching, receding }

class VehicleTarget {
  /// Angle in degrees (typically ±15…±20° FOV). Signed: raw − 0x80.
  final int angleDeg;

  /// Distance in metres (0–100).
  final int distanceM;

  final TargetDirection direction;

  /// Speed in km/h (0–120).
  final int speedKmh;

  /// Signal-to-noise ratio (0–255).
  final int snr;

  const VehicleTarget({
    required this.angleDeg,
    required this.distanceM,
    required this.direction,
    required this.speedKmh,
    required this.snr,
  });

  factory VehicleTarget.fromJson(Map<String, dynamic> json) {
    final dirVal = (json['dir'] as num?)?.toInt() ?? 0;
    return VehicleTarget(
      angleDeg: (json['a'] as num?)?.toInt() ?? 0,
      distanceM: (json['d'] as num?)?.toInt() ?? 0,
      direction: dirVal == 0
          ? TargetDirection.approaching
          : TargetDirection.receding,
      speedKmh: (json['v'] as num?)?.toInt() ?? 0,
      snr: (json['snr'] as num?)?.toInt() ?? 0,
    );
  }

  bool get isApproaching => direction == TargetDirection.approaching;

  /// Time-to-collision in seconds for approaching targets; null otherwise.
  double? get ttcSeconds {
    if (!isApproaching || speedKmh <= 0 || distanceM <= 0) return null;
    final speedMps = speedKmh * (1000.0 / 3600.0);
    return distanceM / speedMps;
  }

  String get directionLabel =>
      isApproaching ? 'Approaching' : 'Receding';
}

class RadarData {
  /// Module alarm flag: at least one approaching target.
  final bool alarm;

  final List<VehicleTarget> targets;

  /// Sensor identity for UI copy.
  final String sensorName;

  /// Max detection range used for visualization (metres).
  final double maxRangeM;

  const RadarData({
    required this.alarm,
    required this.targets,
    this.sensorName = 'HLK-LD2451',
    this.maxRangeM = 100.0,
  });

  factory RadarData.empty() => const RadarData(alarm: false, targets: []);

  /// Parse BLE JSON. Supports:
  /// - `t:"v"` LD2451 vehicle schema (primary)
  /// - `t:"r"` legacy LD2410 gate schema (best-effort mapping)
  factory RadarData.fromJson(Map<String, dynamic> json) {
    final t = json['t']?.toString();
    if (t == 'v') {
      final raw = json['tg'];
      final list = <VehicleTarget>[];
      if (raw is List) {
        for (final e in raw) {
          if (e is Map<String, dynamic>) {
            list.add(VehicleTarget.fromJson(e));
          } else if (e is Map) {
            list.add(VehicleTarget.fromJson(Map<String, dynamic>.from(e)));
          }
        }
      }
      return RadarData(
        alarm: (json['alarm'] as num?)?.toInt() == 1,
        targets: list,
      );
    }

    // Legacy LD2410C/LD2420 presence frame → synthetic single target.
    final md = (json['md'] as num?)?.toInt() ?? 0;
    final me = (json['me'] as num?)?.toInt() ?? 0;
    final state = (json['state'] as num?)?.toInt() ?? 0;
    if (md <= 0 || (state != 1 && state != 3)) {
      return RadarData.empty();
    }
    return RadarData(
      alarm: true,
      targets: [
        VehicleTarget(
          angleDeg: 0,
          distanceM: (md / 100).round().clamp(1, 100),
          direction: TargetDirection.approaching,
          speedKmh: 0,
          snr: me.clamp(0, 255),
        ),
      ],
      sensorName: 'Legacy presence radar',
      maxRangeM: 8.0,
    );
  }

  bool get hasDetection => targets.isNotEmpty;

  bool get hasApproaching =>
      alarm || targets.any((t) => t.isApproaching);

  VehicleTarget? get nearestApproaching {
    VehicleTarget? best;
    for (final t in targets) {
      if (!t.isApproaching) continue;
      if (best == null || t.distanceM < best.distanceM) best = t;
    }
    return best;
  }

  VehicleTarget? get nearest {
    if (targets.isEmpty) return null;
    return targets.reduce(
      (a, b) => a.distanceM <= b.distanceM ? a : b,
    );
  }

  double get nearestDistanceM => (nearest?.distanceM ?? 0).toDouble();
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
  final int? speedKmh;
  final double? ttcSeconds;

  const AlertEvent({
    required this.timestamp,
    required this.objectLabel,
    required this.distanceM,
    required this.confidence,
    required this.usesRadarDistance,
    required this.severity,
    this.speedKmh,
    this.ttcSeconds,
  });

  String get title {
    switch (severity) {
      case AlertSeverity.critical:
        return '$objectLabel closing fast';
      case AlertSeverity.warning:
        return '$objectLabel approaching';
      case AlertSeverity.info:
        return '$objectLabel detected';
    }
  }

  String get subtitle {
    final parts = <String>[
      '${distanceM.toStringAsFixed(0)} m',
    ];
    if (speedKmh != null && speedKmh! > 0) {
      parts.add('$speedKmh km/h');
    }
    if (ttcSeconds != null) {
      parts.add('TTC ${ttcSeconds!.toStringAsFixed(1)} s');
    }
    parts.add('${(confidence * 100).toStringAsFixed(0)}% SNR');
    return parts.join(' · ');
  }
}
