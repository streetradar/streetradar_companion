import 'package:flutter/foundation.dart';

import '../models/radar_data.dart';
import 'esp32_service.dart';

class AlertController extends ChangeNotifier {
  final List<AlertEvent> _alerts = [];
  List<AlertEvent> get alerts => List.unmodifiable(_alerts);

  Esp32Service? _device;
  bool _disposed = false;
  DateTime? _lastAlertAt;

  void attachDevice(Esp32Service device) {
    if (identical(_device, device)) return;
    _device?.removeListener(_onData);
    _device = device;
    _device?.addListener(_onData);
  }

  void _onData() {
    if (_disposed || _device == null) return;
    final data = _device!.latestData;
    if (data == null) return;
    _checkAlerts(data);
  }

  void _checkAlerts(RadarData data) {
    final now = DateTime.now();
    final target = data.nearestApproaching;
    if (target == null) return;

    final distM = target.distanceM.toDouble();
    final speed = target.speedKmh;
    final ttc = target.ttcSeconds;

    // Highway-oriented severity: prefer TTC, fall back to distance bands.
    final AlertSeverity severity;
    if (ttc != null) {
      if (ttc < 2.0 || distM < 15) {
        severity = AlertSeverity.critical;
      } else if (ttc < 4.0 || distM < 40) {
        severity = AlertSeverity.warning;
      } else if (ttc < 8.0 || distM < 80) {
        severity = AlertSeverity.info;
      } else {
        return;
      }
    } else {
      // Slow / unknown speed — distance-only (still vehicle-scale metres).
      if (distM < 15) {
        severity = AlertSeverity.critical;
      } else if (distM < 40) {
        severity = AlertSeverity.warning;
      } else if (distM < 80) {
        severity = AlertSeverity.info;
      } else {
        return;
      }
    }

    final cooldown = severity == AlertSeverity.critical
        ? const Duration(seconds: 2)
        : const Duration(seconds: 5);
    if (_lastAlertAt != null && now.difference(_lastAlertAt!) < cooldown) {
      return;
    }

    _lastAlertAt = now;
    final confidence = (target.snr / 255.0).clamp(0.0, 1.0);
    _alerts.insert(
      0,
      AlertEvent(
        timestamp: now,
        objectLabel: speed > 0 ? 'Vehicle ($speed km/h)' : 'Vehicle',
        distanceM: distM,
        confidence: confidence,
        usesRadarDistance: true,
        severity: severity,
        speedKmh: speed > 0 ? speed : null,
        ttcSeconds: ttc,
      ),
    );
    if (_alerts.length > 200) {
      _alerts.removeLast();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _device?.removeListener(_onData);
    super.dispose();
  }
}
