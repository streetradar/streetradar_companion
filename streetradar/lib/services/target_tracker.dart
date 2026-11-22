import '../models/radar_data.dart';

/// Tunable parameters for [TargetTracker]. Defaults are conservative so a
/// real vehicle is never hidden for long; tune against recorded drives.
class TrackerConfig {
  /// Max |predicted − measured| distance to associate a detection (m).
  final double gateDistanceM;

  /// Max |Δangle| to associate a detection (deg).
  final double gateAngleDeg;

  /// EMA weights given to the new measurement (0..1, higher = less smoothing).
  final double alphaDistance;
  final double alphaAngle;
  final double alphaSpeed;

  /// A track is shown once it has [confirmHits] hits within the last
  /// [confirmWindow] frames.
  final int confirmHits;
  final int confirmWindow;

  /// Approaching detections closer than this are shown immediately.
  final double instantShowDistanceM;

  /// How long an unmatched track is kept alive (coasting).
  final Duration coastDuration;

  const TrackerConfig({
    this.gateDistanceM = 8.0,
    this.gateAngleDeg = 8.0,
    this.alphaDistance = 0.4,
    this.alphaAngle = 0.3,
    this.alphaSpeed = 0.4,
    this.confirmHits = 2,
    this.confirmWindow = 3,
    this.instantShowDistanceM = 15.0,
    this.coastDuration = const Duration(milliseconds: 600),
  });
}

class _Track {
  final int id;
  final TargetDirection direction;
  double distance;
  double angle;
  double speed;
  int snr;
  DateTime lastSeen;
  DateTime lastUpdate;
  bool confirmed;

  /// Hit history, newest last (true = matched in that frame).
  final List<bool> history;

  _Track({
    required this.id,
    required this.direction,
    required this.distance,
    required this.angle,
    required this.speed,
    required this.snr,
    required DateTime now,
    required this.confirmed,
  }) : lastSeen = now,
       lastUpdate = now,
       history = [true];

  /// Predicted distance at [now] using smoothed speed (m/s).
  double predictDistance(DateTime now) {
    final dt = now.difference(lastUpdate).inMicroseconds / 1e6;
    final mps = speed / 3.6;
    final delta = direction == TargetDirection.approaching ? -mps : mps;
    return (distance + delta * dt).clamp(0.0, 255.0);
  }
}

/// Turns noisy per-frame LD2451 snapshots into stable tracked targets.
///
/// Pure Dart, no Flutter dependency, deterministic given timestamps, so it
/// can be unit-tested and replayed against recorded drives.
class TargetTracker {
  final TrackerConfig config;
  final List<_Track> _tracks = [];
  int _nextId = 1;

  TargetTracker({this.config = const TrackerConfig()});

  void reset() {
    _tracks.clear();
    _nextId = 1;
  }

  RadarData update(RadarData raw, DateTime now) {
    // Advance unmatched tracks' predictions first so gating uses them.
    final predicted = {for (final t in _tracks) t: t.predictDistance(now)};

    // Candidate pairs, greedily matched by cost (closest first).
    final pairs = <({_Track track, int det, double cost})>[];
    for (var i = 0; i < raw.targets.length; i++) {
      final det = raw.targets[i];
      for (final tr in _tracks) {
        if (tr.direction != det.direction) continue;
        final dd = (predicted[tr]! - det.distanceM).abs();
        final da = (tr.angle - det.angleDeg).abs();
        if (dd > config.gateDistanceM || da > config.gateAngleDeg) continue;
        pairs.add((
          track: tr,
          det: i,
          cost: dd / config.gateDistanceM + da / config.gateAngleDeg,
        ));
      }
    }
    pairs.sort((a, b) => a.cost.compareTo(b.cost));

    final matchedTracks = <_Track>{};
    final matchedDets = <int>{};
    for (final p in pairs) {
      if (matchedTracks.contains(p.track) || matchedDets.contains(p.det)) {
        continue;
      }
      matchedTracks.add(p.track);
      matchedDets.add(p.det);
      _applyMeasurement(p.track, raw.targets[p.det], predicted[p.track]!, now);
    }

    // Unmatched tracks: record a miss and coast on prediction.
    for (final tr in _tracks) {
      if (matchedTracks.contains(tr)) continue;
      tr.distance = predicted[tr]!;
      tr.lastUpdate = now;
      _pushHistory(tr, false);
    }
    _tracks.removeWhere(
      (t) => now.difference(t.lastSeen) > config.coastDuration,
    );

    // Unmatched detections start new tracks.
    for (var i = 0; i < raw.targets.length; i++) {
      if (matchedDets.contains(i)) continue;
      final det = raw.targets[i];
      final close =
          det.isApproaching && det.distanceM < config.instantShowDistanceM;
      _tracks.add(
        _Track(
          id: _nextId++,
          direction: det.direction,
          distance: det.distanceM.toDouble(),
          angle: det.angleDeg.toDouble(),
          speed: det.speedKmh.toDouble(),
          snr: det.snr,
          now: now,
          confirmed: close || config.confirmHits <= 1,
        ),
      );
    }

    final out = <VehicleTarget>[
      for (final t in _tracks)
        if (t.confirmed) _toTarget(t),
    ];
    return RadarData(
      alarm: raw.alarm || out.any((t) => t.isApproaching),
      targets: out,
      sensorName: raw.sensorName,
      maxRangeM: raw.maxRangeM,
    );
  }

  void _applyMeasurement(
    _Track tr,
    VehicleTarget det,
    double predictedDistance,
    DateTime now,
  ) {
    final c = config;
    tr.distance =
        predictedDistance +
        c.alphaDistance * (det.distanceM - predictedDistance);
    tr.angle += c.alphaAngle * (det.angleDeg - tr.angle);
    tr.speed += c.alphaSpeed * (det.speedKmh - tr.speed);
    tr.snr = det.snr > tr.snr ? det.snr : ((tr.snr + det.snr) ~/ 2);
    tr.lastSeen = now;
    tr.lastUpdate = now;
    _pushHistory(tr, true);
    if (!tr.confirmed) {
      final hits = tr.history.where((h) => h).length;
      final close =
          tr.direction == TargetDirection.approaching &&
          tr.distance < c.instantShowDistanceM;
      if (hits >= c.confirmHits || close) tr.confirmed = true;
    }
  }

  void _pushHistory(_Track tr, bool hit) {
    tr.history.add(hit);
    while (tr.history.length > config.confirmWindow) {
      tr.history.removeAt(0);
    }
  }

  VehicleTarget _toTarget(_Track t) => VehicleTarget(
    angleDeg: t.angle.round(),
    distanceM: t.distance.round(),
    direction: t.direction,
    speedKmh: t.speed.round(),
    snr: t.snr,
    trackId: t.id,
    smoothedDistanceM: t.distance,
    smoothedAngleDeg: t.angle,
  );
}
