// Runs a recorded radar log through the app's real TargetTracker and prints
// one JSON line per packet with both the raw and the smoothed targets.
//
//   cd streetradar && dart run tool/replay_tracker.dart <recording.jsonl>
//
// Output line: {"ts": ms, "raw": {...as recorded...},
//               "smoothed": {"alarm": 0|1, "tg": [{"id","a","d","dir","v","snr"}]}}
// Used by scripts/rerun_replay.py; pure Dart, no Flutter needed.
import 'dart:convert';
import 'dart:io';

import 'package:streetradar/models/radar_data.dart';
import 'package:streetradar/services/target_tracker.dart';

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln('usage: dart run tool/replay_tracker.dart <recording.jsonl>');
    exit(64);
  }
  final tracker = TargetTracker();
  for (final line in File(args.single).readAsLinesSync()) {
    if (line.trim().isEmpty) continue;
    final rec = jsonDecode(line) as Map<String, dynamic>;
    final ts = (rec['ts'] as num).toInt();
    final raw = Map<String, dynamic>.from(rec['raw'] as Map);
    final out = tracker.update(
      RadarData.fromJson(raw),
      DateTime.fromMillisecondsSinceEpoch(ts),
    );
    stdout.writeln(jsonEncode({
      'ts': ts,
      'raw': raw,
      'smoothed': {
        'alarm': out.alarm ? 1 : 0,
        'tg': [
          for (final t in out.targets)
            {
              'id': t.trackId,
              'a': t.angle,
              'd': t.distance,
              'dir': t.isApproaching ? 0 : 1,
              'v': t.speedKmh,
              'snr': t.snr,
            },
        ],
      },
    }));
  }
}
