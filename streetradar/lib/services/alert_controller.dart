import 'package:flutter/foundation.dart';

import '../models/radar_data.dart';
import 'esp32_service.dart';

class AlertController extends ChangeNotifier {
  final List<AlertEvent> _alerts = [];
  List<AlertEvent> get alerts => List.unmodifiable(_alerts);

  Esp32Service? _device;
  bool _disposed = false;
  DateTime? _lastAlertAt;
  AlertSeverity? _lastSeverity;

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
    if (target == null) {
      _lastSeverity = null;
      return;
    }

    final distM = target.distance;
    final speed = target.speedKmh;
    final ttc = target.ttcSeconds;

    // Highway-oriented severity (TTC first, distance bands), with hysteresis.
    final severity = classifySeverity(target, previous: _lastSeverity);
    _lastSeverity = severity;
    if (severity == null) return;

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
