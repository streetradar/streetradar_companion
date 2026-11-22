// Replays recorded drives (from the app's Record button) through the tracker.
//
// Copy `streetradar_*.jsonl` files into test/fixtures/, then:
//   flutter test test/replay_test.dart --reporter expanded
// Prints raw vs smoothed jitter and flicker stats per file, so TrackerConfig
// can be tuned offline without another road test.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:streetradar/models/radar_data.dart';
import 'package:streetradar/services/target_tracker.dart';

class ReplayStats {
  int frames = 0;
  int countChanges = 0; // times the number of shown targets changed
  int emptyFlashes = 0; // target → none → target within 3 frames
  int severityChanges = 0; // nearest-approaching severity flips
  double jitterSum = 0; // |Δ nearest distance| per frame
  int jitterN = 0;

  @override
  String toString() =>
      'frames=$frames countChanges=$countChanges '
      'emptyFlashes=$emptyFlashes severityChanges=$severityChanges '
      'meanNearestJitter=${(jitterN == 0 ? 0 : jitterSum / jitterN).toStringAsFixed(2)} m';
}

List<(DateTime, RadarData)> loadRecording(File file) {
  final out = <(DateTime, RadarData)>[];
  for (final line in file.readAsLinesSync()) {
    if (line.trim().isEmpty) continue;
    final m = jsonDecode(line) as Map<String, dynamic>;
    final ts = DateTime.fromMillisecondsSinceEpoch((m['ts'] as num).toInt());
    final raw = Map<String, dynamic>.from(m['raw'] as Map);
    out.add((ts, RadarData.fromJson(raw)));
  }
  return out;
}

ReplayStats measure(Iterable<RadarData> frames) {
  final s = ReplayStats();
  int? prevCount;
  double? prevNearest;
  AlertSeverity? prevSev;
  final recentEmpty = <bool>[];
  for (final f in frames) {
    s.frames++;
    final n = f.targets.length;
    if (prevCount != null && n != prevCount) s.countChanges++;
    prevCount = n;

    recentEmpty.add(n == 0);
    if (recentEmpty.length > 3) recentEmpty.removeAt(0);
    if (recentEmpty.length == 3 &&
        !recentEmpty[0] &&
        recentEmpty[1] &&
        !recentEmpty[2]) {
      s.emptyFlashes++;
    }

    final near = f.nearestApproaching;
    if (near != null && prevNearest != null) {
      s.jitterSum += (near.distance - prevNearest).abs();
      s.jitterN++;
    }
    prevNearest = near?.distance;

    final sev = classifySeverity(near, previous: prevSev);
    if (sev != prevSev) s.severityChanges++;
    prevSev = sev;
  }
  return s;
}

void main() {
  final dir = Directory('test/fixtures');
  final files = dir.existsSync()
      ? (dir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.jsonl'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path)))
      : <File>[];

  if (files.isEmpty) {
    test('replay recorded drives', () {}, skip: 'no test/fixtures/*.jsonl');
    return;
  }

  for (final file in files) {
    test('replay ${file.uri.pathSegments.last}', () {
      final rec = loadRecording(file);
      final tracker = TargetTracker();
      final smoothed = [for (final (ts, d) in rec) tracker.update(d, ts)];
      final raw = measure(rec.map((e) => e.$2));
      final smooth = measure(smoothed);
      // ignore: avoid_print
      print('${file.path}\n  raw:      $raw\n  smoothed: $smooth');
      expect(smooth.frames, raw.frames);
    });
  }
}
