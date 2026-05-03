import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/radar_data.dart';
import '../services/esp32_service.dart';
import '../services/yolo_controller.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final svc = context.watch<Esp32Service>();
    final yolo = context.watch<YoloController>();
    return Scaffold(
      backgroundColor: const Color(0xFF0D1117),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Greeting(svc: svc),
              const SizedBox(height: 16),
              _SafetyScoreCard(alerts: yolo.alerts),
              const SizedBox(height: 16),
              _StatsRow(alerts: yolo.alerts),
              const SizedBox(height: 16),
              _DeviceStatusCard(svc: svc, yolo: yolo),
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
              style: TextStyle(color: Colors.blueGrey.shade400, fontSize: 13),
            ),
            const Text(
              'StreetRadar',
              style: TextStyle(
                color: Colors.white,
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

    // // Request location permission required for Wi-Fi scanning on Android.
    // final status = await Permission.locationWhenInUse.request();
    // if (!status.isGranted) {
    //   if (context.mounted) {
    //     ScaffoldMessenger.of(context).showSnackBar(
    //       const SnackBar(
    //         content: Text(
    //           'Location permission is required to scan for Wi-Fi networks.',
    //         ),
    //       ),
    //     );
    //   }
    //   return;
    // }
    await svc.connect();
  }

  @override
  Widget build(BuildContext context) {
    final connecting =
        svc.connState == DeviceConnectionState.connectingWifi ||
        svc.connState == DeviceConnectionState.connectingWs;

    return GestureDetector(
      onTap: connecting ? null : () => _onTap(context),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: svc.isConnected
              ? const Color(0xFF1A3A1A)
              : connecting
              ? const Color(0xFF1A2A3A)
              : const Color(0xFF1565C0),
          borderRadius: BorderRadius.circular(20),
        ),
        child: connecting
            ? const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white70,
                ),
              )
            : Text(
                svc.isConnected ? 'Disconnect' : 'Connect',
                style: const TextStyle(color: Colors.white, fontSize: 13),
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
        ? Colors.greenAccent
        : score >= 60
        ? Colors.orangeAccent
        : Colors.redAccent;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [color.withValues(alpha: 0.25), const Color(0xFF141B2D)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                "Today's Safety Score",
                style: TextStyle(color: Colors.white70, fontSize: 12),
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
                  const Text(
                    '/100',
                    style: TextStyle(color: Colors.white54, fontSize: 16),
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
        _StatChip(label: 'Alerts', value: '$total', color: Colors.white),
        const SizedBox(width: 10),
        _StatChip(
          label: 'Critical',
          value: '$critical',
          color: Colors.redAccent,
        ),
        const SizedBox(width: 10),
        _StatChip(
          label: 'Warnings',
          value: '$warnings',
          color: Colors.orangeAccent,
        ),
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
          color: const Color(0xFF141B2D),
          borderRadius: BorderRadius.circular(12),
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
              style: TextStyle(color: Colors.blueGrey.shade400, fontSize: 11),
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
  final YoloController yolo;
  const _DeviceStatusCard({required this.svc, required this.yolo});

  @override
  Widget build(BuildContext context) {
    final connected = svc.isConnected;
    final stateLabel = switch (svc.connState) {
      DeviceConnectionState.disconnected => 'Disconnected',
      DeviceConnectionState.connectingWifi => 'Connecting to Wi-Fi…',
      DeviceConnectionState.connectingWs => 'Opening WebSocket…',
      DeviceConnectionState.connected => 'Connected',
    };

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF141B2D),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Device Status',
            style: TextStyle(
              color: Colors.white,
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
                      ? const Color(0xFF1A3A1A)
                      : const Color(0xFF2A1A1A),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.sensors,
                  color: connected ? Colors.greenAccent : Colors.redAccent,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'StreetRadar XIAO',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w500,
                      fontSize: 14,
                    ),
                  ),
                  Text(
                    stateLabel,
                    style: TextStyle(
                      color: connected
                          ? Colors.greenAccent
                          : Colors.blueGrey.shade400,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
              const Spacer(),
              if (connected)
                Text(
                  'v1.0',
                  style: TextStyle(
                    color: Colors.blueGrey.shade400,
                    fontSize: 12,
                  ),
                ),
            ],
          ),
          if (connected) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(Icons.wifi, color: Colors.blueGrey.shade400, size: 14),
                const SizedBox(width: 6),
                Text(
                  'StreetRadar_AP  •  192.168.4.1',
                  style: TextStyle(
                    color: Colors.blueGrey.shade400,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(
                  Icons.photo_camera,
                  color: Colors.blueGrey.shade400,
                  size: 14,
                ),
                const SizedBox(width: 6),
                Text(
                  yolo.isRunning
                      ? 'ESP32 camera feed active'
                      : 'Connect and open Detect to start vision',
                  style: TextStyle(
                    color: Colors.blueGrey.shade400,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
            if (svc.deviceHealth != null) ...[
              const SizedBox(height: 8),
              Text(
                'Board: ${svc.deviceHealth!['board']}  |  Radar: ${svc.deviceHealth!['sensor']}',
                style: TextStyle(color: Colors.blueGrey.shade400, fontSize: 11),
              ),
            ],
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
        color: const Color(0xFF3A1A1A),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.redAccent.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          const Icon(Icons.warning_amber, color: Colors.redAccent, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              svc.errorMessage!,
              style: const TextStyle(color: Colors.redAccent, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
