import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/radar_data.dart';
import '../services/esp32_service.dart';
import '../services/alert_controller.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final svc = context.watch<Esp32Service>();
    final alerts = context.watch<AlertController>();
    return Scaffold(
      backgroundColor: Colors.grey.shade50,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Greeting(svc: svc),
              const SizedBox(height: 16),
              _SafetyScoreCard(alerts: alerts.alerts),
              const SizedBox(height: 16),
              _StatsRow(alerts: alerts.alerts),
              const SizedBox(height: 16),
              _DeviceStatusCard(svc: svc),
              const SizedBox(height: 12),
              if (svc.errorMessage != null) _ErrorBanner(svc: svc),
            ],
          ),
        ),
      ),
    );
  }
}

// ---- Greeting --------------------------------------------------------------
class _Greeting extends StatelessWidget {
  final Esp32Service svc;
  const _Greeting({required this.svc});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Good ${_timeOfDay()},',
              style: TextStyle(color: Colors.grey.shade500, fontSize: 13),
            ),
            Text(
              'StreetRadar',
              style: TextStyle(
                color: Colors.grey.shade900,
                fontSize: 24,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        const Spacer(),
        _ConnectButton(svc: svc),
      ],
    );
  }

  String _timeOfDay() {
    final h = DateTime.now().hour;
    if (h < 12) return 'morning';
    if (h < 17) return 'afternoon';
    return 'evening';
  }
}

class _ConnectButton extends StatelessWidget {
  final Esp32Service svc;
  const _ConnectButton({required this.svc});

  Future<void> _onTap(BuildContext context) async {
    if (svc.isConnected) {
      await svc.disconnect();
      return;
    }
    if (svc.connState != DeviceConnectionState.disconnected) return;
    await svc.connect();
  }

  @override
  Widget build(BuildContext context) {
    final connecting = svc.connState == DeviceConnectionState.scanning ||
        svc.connState == DeviceConnectionState.connecting;

    return GestureDetector(
      onTap: connecting ? null : () => _onTap(context),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: svc.isConnected
              ? Colors.green.shade50
              : connecting
              ? Colors.blue.shade50
              : Colors.blue.shade700,
          borderRadius: BorderRadius.circular(20),
          border: svc.isConnected
              ? Border.all(color: Colors.green.shade300)
              : null,
        ),
        child: connecting
            ? SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.blue.shade700,
                ),
              )
            : Text(
                svc.isConnected ? 'Disconnect' : 'Connect',
                style: TextStyle(
                  color: svc.isConnected ? Colors.green.shade700 : Colors.white,
                  fontSize: 13,
                ),
              ),
      ),
    );
  }
}

// ---- Safety score ----------------------------------------------------------
class _SafetyScoreCard extends StatelessWidget {
  final List<AlertEvent> alerts;
  const _SafetyScoreCard({required this.alerts});

  int _score() {
    if (alerts.isEmpty) return 100;
    final recent = alerts
        .where((a) => DateTime.now().difference(a.timestamp).inMinutes < 30)
        .length;
    return (100 - (recent * 5).clamp(0, 60)).clamp(40, 100);
  }

  @override
  Widget build(BuildContext context) {
    final score = _score();
    final color = score >= 80
        ? Colors.green
        : score >= 60
        ? Colors.orange
        : Colors.red;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.3)),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.06),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                "Today's Safety Score",
                style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
              ),
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '$score',
                    style: TextStyle(
                      color: color,
                      fontSize: 48,
                      fontWeight: FontWeight.bold,
                      height: 1,
                    ),
                  ),
                  Text(
                    '/100',
                    style: TextStyle(color: Colors.grey.shade400, fontSize: 16),
                  ),
                ],
              ),
            ],
          ),
          const Spacer(),
          Icon(Icons.shield_outlined, color: color, size: 48),
        ],
      ),
    );
  }
}

// ---- Stats row -------------------------------------------------------------
class _StatsRow extends StatelessWidget {
  final List<AlertEvent> alerts;
  const _StatsRow({required this.alerts});

  @override
  Widget build(BuildContext context) {
    final total = alerts.length;
    final critical = alerts
        .where((a) => a.severity == AlertSeverity.critical)
        .length;
    final warnings = alerts
        .where((a) => a.severity == AlertSeverity.warning)
        .length;

    return Row(
      children: [
        _StatChip(label: 'Alerts', value: '$total', color: Colors.grey.shade700),
        const SizedBox(width: 10),
        _StatChip(label: 'Critical', value: '$critical', color: Colors.red),
        const SizedBox(width: 10),
        _StatChip(label: 'Warnings', value: '$warnings', color: Colors.orange),
      ],
    );
  }
}

class _StatChip extends StatelessWidget {
  final String label, value;
  final Color color;
  const _StatChip({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.grey.shade200),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: TextStyle(
                color: color,
                fontSize: 24,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(color: Colors.grey.shade500, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

// ---- Device status card ----------------------------------------------------
class _DeviceStatusCard extends StatelessWidget {
  final Esp32Service svc;
  const _DeviceStatusCard({required this.svc});

  @override
  Widget build(BuildContext context) {
    final connected = svc.isConnected;
    final stateLabel = switch (svc.connState) {
      DeviceConnectionState.disconnected => 'Disconnected',
      DeviceConnectionState.scanning => 'Scanning…',
      DeviceConnectionState.connecting => 'Connecting…',
      DeviceConnectionState.connected => 'Connected',
    };

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Device Status',
            style: TextStyle(
              color: Colors.grey.shade900,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: connected
                      ? Colors.green.shade50
                      : Colors.red.shade50,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.sensors,
                  color: connected ? Colors.green : Colors.red,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'StreetRadar XIAO',
                    style: TextStyle(
                      color: Colors.grey.shade900,
                      fontWeight: FontWeight.w500,
                      fontSize: 14,
                    ),
                  ),
                  Text(
                    stateLabel,
                    style: TextStyle(
                      color: connected
                          ? Colors.green.shade700
                          : Colors.grey.shade500,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
              const Spacer(),
              if (connected)
                Text(
                  'BLE',
                  style: TextStyle(
                    color: Colors.grey.shade400,
                    fontSize: 12,
                  ),
                ),
            ],
          ),
          if (connected) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(Icons.bluetooth, color: Colors.grey.shade500, size: 14),
                const SizedBox(width: 6),
                Text(
                  'Bluetooth connected',
                  style: TextStyle(color: Colors.grey.shade500, fontSize: 12),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// ---- Error banner ----------------------------------------------------------
class _ErrorBanner extends StatelessWidget {
  final Esp32Service svc;
  const _ErrorBanner({required this.svc});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.red.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.red.shade200),
      ),
      child: Row(
        children: [
          Icon(Icons.warning_amber, color: Colors.red.shade700, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              svc.errorMessage!,
              style: TextStyle(color: Colors.red.shade700, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
