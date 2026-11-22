import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:streetradar/models/radar_data.dart';
import 'package:streetradar/services/target_tracker.dart';

VehicleTarget det(
  int d, {
  int a = 0,
  bool approaching = true,
  int v = 40,
  int snr = 20,
}) => VehicleTarget(
  angleDeg: a,
  distanceM: d,
  direction: approaching
      ? TargetDirection.approaching
      : TargetDirection.receding,
  speedKmh: v,
  snr: snr,
);

RadarData frame(List<VehicleTarget> t) =>
    RadarData(alarm: t.any((x) => x.isApproaching), targets: t);

double stdDev(List<double> xs) {
  final m = xs.reduce((a, b) => a + b) / xs.length;
  return math.sqrt(
    xs.map((x) => (x - m) * (x - m)).reduce((a, b) => a + b) / xs.length,
  );
}

void main() {
  final t0 = DateTime(2026, 1, 1);
  DateTime at(int i) => t0.add(Duration(milliseconds: 100 * i));

  test('smooths jittery steady approach', () {
    final tracker = TargetTracker();
    final rnd = math.Random(42);
    final rawErr = <double>[];
    final smoothErr = <double>[];
    final rawAngle = <double>[];
    final smoothAngle = <double>[];
    // Car approaching at 36 km/h (10 m/s) from 80 m, 1 m per 100 ms frame.
    for (var i = 0; i < 50; i++) {
      final truth = 80.0 - i;
      final d = (truth + rnd.nextInt(5) - 2).round();
      final a = rnd.nextInt(11) - 5;
      final out = tracker.update(frame([det(d, a: a, v: 36)]), at(i));
      if (i >= 10) {
        expect(out.targets, hasLength(1));
        final t = out.targets.single;
        rawErr.add(d - truth);
        smoothErr.add(t.distance - truth);
        rawAngle.add(a.toDouble());
        smoothAngle.add(t.angle);
      }
    }
    expect(stdDev(smoothErr), lessThan(stdDev(rawErr) * 0.75));
    expect(stdDev(smoothAngle), lessThan(stdDev(rawAngle) * 0.6));
  });

  test('keeps track id and target through a single dropout', () {
    final tracker = TargetTracker();
    int? id;
    for (var i = 0; i < 20; i++) {
      final input = i == 10 ? frame([]) : frame([det(60 - i, v: 36)]);
      final out = tracker.update(input, at(i));
      if (i >= 1) {
        expect(out.targets, hasLength(1), reason: 'frame $i');
        id ??= out.targets.single.trackId;
        expect(out.targets.single.trackId, id);
        expect(out.alarm, isTrue);
      }
    }
  });

  test('drops target after coast duration', () {
    final tracker = TargetTracker();
    for (var i = 0; i < 5; i++) {
      tracker.update(frame([det(60, v: 10)]), at(i));
    }
    expect(tracker.update(frame([]), at(8)).targets, hasLength(1));
    expect(tracker.update(frame([]), at(12)).targets, isEmpty);
  });

  test('single-frame ghost is never shown', () {
    final tracker = TargetTracker();
    expect(tracker.update(frame([det(70, a: 10)]), at(0)).targets, isEmpty);
    for (var i = 1; i < 10; i++) {
      expect(tracker.update(frame([]), at(i)).targets, isEmpty);
    }
  });

  test('distant target is confirmed on the second frame', () {
    final tracker = TargetTracker();
    expect(tracker.update(frame([det(70)]), at(0)).targets, isEmpty);
    expect(tracker.update(frame([det(69)]), at(1)).targets, hasLength(1));
  });

  test('close approaching target is shown immediately', () {
    final tracker = TargetTracker();
    final out = tracker.update(frame([det(10)]), at(0));
    expect(out.targets, hasLength(1));
    expect(out.alarm, isTrue);
    expect(classifySeverity(out.nearestApproaching), AlertSeverity.critical);
  });

  test('two cars keep stable ids when list order shuffles', () {
    final tracker = TargetTracker();
    final ids = <int, int>{}; // lane sign -> id
    for (var i = 0; i < 30; i++) {
      final left = det(70 - i, a: -10, v: 36);
      final right = det(40 - (i ~/ 2), a: 10, v: 18);
      final list = i.isEven ? [left, right] : [right, left];
      final out = tracker.update(frame(list), at(i));
      if (i < 1) continue;
      expect(out.targets, hasLength(2));
      for (final t in out.targets) {
        final lane = t.angle < 0 ? -1 : 1;
        ids.putIfAbsent(lane, () => t.trackId!);
        expect(t.trackId, ids[lane], reason: 'frame $i lane $lane');
      }
    }
  });

  test('does not associate across directions', () {
    final tracker = TargetTracker();
    for (var i = 0; i < 3; i++) {
      tracker.update(frame([det(50)]), at(i));
    }
    final out = tracker.update(frame([det(50, approaching: false)]), at(3));
    // Approaching track coasts; receding one is new and unconfirmed.
    expect(out.targets, hasLength(1));
    expect(out.targets.single.isApproaching, isTrue);
  });

  group('classifySeverity hysteresis', () {
    VehicleTarget at(double d) => VehicleTarget(
      angleDeg: 0,
      distanceM: d.round(),
      direction: TargetDirection.approaching,
      speedKmh: 0,
      snr: 10,
      smoothedDistanceM: d,
    );

    test('entry thresholds unchanged', () {
      expect(classifySeverity(at(14.9)), AlertSeverity.critical);
      expect(classifySeverity(at(15.1)), AlertSeverity.warning);
      expect(classifySeverity(at(39.9)), AlertSeverity.warning);
      expect(classifySeverity(at(40.1)), AlertSeverity.info);
      expect(classifySeverity(at(80.1)), isNull);
    });

    test('holds critical until clearly past exit threshold', () {
      const c = AlertSeverity.critical;
      expect(classifySeverity(at(16), previous: c), c);
      expect(classifySeverity(at(17.9), previous: c), c);
      expect(classifySeverity(at(18.1), previous: c), AlertSeverity.warning);
    });

    test('receding ignored unless requireApproaching is false', () {
      final r = VehicleTarget(
        angleDeg: 0,
        distanceM: 10,
        direction: TargetDirection.receding,
        speedKmh: 20,
        snr: 10,
      );
      expect(classifySeverity(r), isNull);
      expect(
        classifySeverity(r, requireApproaching: false),
        AlertSeverity.critical,
      );
    });
  });
}
