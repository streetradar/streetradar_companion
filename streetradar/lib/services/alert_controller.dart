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

    // Only alert on moving targets (approaching vehicles)
    if (data.targetState != TargetState.moving &&
        data.targetState != TargetState.both) {
      return;
    }

    if (data.movingDistCm <= 0) return;

    final distM = data.movingDistCm / 100.0;

    final AlertSeverity severity;
    if (distM < 2.0) {
      severity = AlertSeverity.critical;
    } else if (distM < 4.0) {
      severity = AlertSeverity.warning;
    } else if (distM < 7.0) {
      severity = AlertSeverity.info;
    } else {
      return; // Far enough, no alert
    }

    // Cooldown: avoid spamming alerts
    final cooldown = severity == AlertSeverity.critical
        ? const Duration(seconds: 2)
        : const Duration(seconds: 5);
    if (_lastAlertAt != null && now.difference(_lastAlertAt!) < cooldown) {
      return;
    }

    _lastAlertAt = now;
    _alerts.insert(
      0,
      AlertEvent(
        timestamp: now,
        objectLabel: 'Vehicle',
        distanceM: distM,
        confidence: data.movingEnergy / 100.0,
        usesRadarDistance: true,
        severity: severity,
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
