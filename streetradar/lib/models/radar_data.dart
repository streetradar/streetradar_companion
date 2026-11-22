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

  /// Stable identity assigned by [TargetTracker]; null for raw frames.
  final int? trackId;

  /// Smoothed sub-metre distance / angle from the tracker; null for raw frames.
  final double? smoothedDistanceM;
  final double? smoothedAngleDeg;

  const VehicleTarget({
    required this.angleDeg,
    required this.distanceM,
    required this.direction,
    required this.speedKmh,
    required this.snr,
    this.trackId,
    this.smoothedDistanceM,
    this.smoothedAngleDeg,
  });

  /// Best available distance (smoothed if tracked, else raw integer metres).
  double get distance => smoothedDistanceM ?? distanceM.toDouble();

  /// Best available angle (smoothed if tracked, else raw degrees).
  double get angle => smoothedAngleDeg ?? angleDeg.toDouble();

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
    if (!isApproaching || speedKmh <= 0 || distance <= 0) return null;
    final speedMps = speedKmh * (1000.0 / 3600.0);
    return distance / speedMps;
  }

  String get directionLabel => isApproaching ? 'Approaching' : 'Receding';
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

  bool get hasApproaching => alarm || targets.any((t) => t.isApproaching);

  VehicleTarget? get nearestApproaching {
    VehicleTarget? best;
    for (final t in targets) {
      if (!t.isApproaching) continue;
      if (best == null || t.distance < best.distance) best = t;
    }
    return best;
  }

  VehicleTarget? get nearest {
    if (targets.isEmpty) return null;
    return targets.reduce((a, b) => a.distance <= b.distance ? a : b);
  }

  double get nearestDistanceM => nearest?.distance ?? 0;
}

// ---- Severity --------------------------------------------------------------

enum AlertSeverity { info, warning, critical }

/// Severity of an approaching target, with hysteresis.
///
/// Entry thresholds are unchanged from the original UI (critical: <15 m or
/// TTC <2 s; warning: <40 m or TTC <4 s; info: <80 m or TTC <8 s). Once a
/// level is reached ([previous]), it is held until the target is clearly
/// past a slightly wider exit threshold, so values hovering on a boundary
/// don't flicker between colours. Returns null when below info / receding.
///
/// With [requireApproaching] false, distance bands also apply to receding
/// targets (TTC is null for them), matching the radar screen's colours.
AlertSeverity? classifySeverity(
  VehicleTarget? target, {
  AlertSeverity? previous,
  bool requireApproaching = true,
}) {
  if (target == null) return null;
  if (requireApproaching && !target.isApproaching) return null;
  final d = target.distance;
  final ttc = target.ttcSeconds;

  bool within(double distM, double ttcS) =>
      d < distM || (ttc != null && ttc < ttcS);

  final prevRank = previous?.index ?? -1;

  if (within(15, 2.0) ||
      (prevRank >= AlertSeverity.critical.index && within(18, 2.5))) {
    return AlertSeverity.critical;
  }
  if (within(40, 4.0) ||
      (prevRank >= AlertSeverity.warning.index && within(45, 4.5))) {
    return AlertSeverity.warning;
  }
  if (within(80, 8.0) ||
      (prevRank >= AlertSeverity.info.index && within(85, 8.5))) {
    return AlertSeverity.info;
  }
  return null;
}

// ---- Alert event -----------------------------------------------------------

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
    final parts = <String>['${distanceM.toStringAsFixed(0)} m'];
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
