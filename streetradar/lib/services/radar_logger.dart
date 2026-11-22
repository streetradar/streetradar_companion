import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Records every raw radar JSON packet (pre-tracker) to a JSONL file so
/// drives can be replayed offline through [TargetTracker].
///
/// Each line: `{"ts": <epoch ms>, "raw": {...}}`.
/// Failures never propagate: logging must not interrupt radar data.
class RadarLogger {
  IOSink? _sink;
  String? _path;
  int _lines = 0;
  String? lastError;

  bool get isRecording => _sink != null;
  String? get path => _path;
  int get lineCount => _lines;

  Future<bool> start() async {
    if (_sink != null) return true;
    lastError = null;
    try {
      final dir = await _logDirectory();
      final now = DateTime.now();
      String two(int v) => v.toString().padLeft(2, '0');
      final stamp =
          '${now.year}${two(now.month)}${two(now.day)}_'
          '${two(now.hour)}${two(now.minute)}${two(now.second)}';
      final file = File('${dir.path}/streetradar_$stamp.jsonl');
      _sink = file.openWrite(mode: FileMode.append);
      _path = file.path;
      _lines = 0;
      if (kDebugMode) debugPrint('Radar log recording to $_path');
      return true;
    } catch (e) {
      lastError = 'Could not start recording: $e';
      _sink = null;
      return false;
    }
  }

  void log(Map<String, dynamic> raw, DateTime ts) {
    final sink = _sink;
    if (sink == null) return;
    try {
      sink.writeln(jsonEncode({'ts': ts.millisecondsSinceEpoch, 'raw': raw}));
      _lines++;
    } catch (e) {
      lastError = 'Recording write failed: $e';
    }
  }

  Future<void> stop() async {
    final sink = _sink;
    _sink = null;
    if (sink == null) return;
    try {
      await sink.flush();
      await sink.close();
    } catch (e) {
      lastError = 'Recording close failed: $e';
    }
  }

  static Future<Directory> _logDirectory() async {
    if (!kIsWeb && Platform.isAndroid) {
      // App-specific external storage: readable via USB / `adb pull`
      // (Android/data/<package>/files) without extra permissions.
      final ext = await getExternalStorageDirectory();
      if (ext != null) return ext;
    }
    // iOS: Documents (exposed in the Files app via UIFileSharingEnabled).
    return getApplicationDocumentsDirectory();
  }
}
