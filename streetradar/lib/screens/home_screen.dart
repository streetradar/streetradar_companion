import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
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
    if (svc.connState == DeviceConnectionState.scanning) {
      await svc.stopScan();
      return;
    }
    if (svc.connState == DeviceConnectionState.connecting) {
      await svc.disconnect();
      return;
    }
    if (svc.connState != DeviceConnectionState.disconnected) return;
    await svc.startScan();
  }

  @override
  Widget build(BuildContext context) {
    final scanning = svc.connState == DeviceConnectionState.scanning;
    final connecting = svc.connState == DeviceConnectionState.connecting;
    final busy = scanning || connecting;

    return GestureDetector(
      onTap: () => _onTap(context),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: svc.isConnected
              ? Colors.green.shade50
              : busy
              ? Colors.blue.shade50
              : Colors.blue.shade700,
          borderRadius: BorderRadius.circular(20),
          border: svc.isConnected
              ? Border.all(color: Colors.green.shade300)
              : null,
        ),
        child: busy
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.blue.shade700,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    connecting ? 'Cancel' : 'Stop',
                    style: TextStyle(
                      color: Colors.blue.shade700,
                      fontSize: 13,
                    ),
                  ),
                ],
              )
            : Text(
                svc.isConnected ? 'Disconnect' : 'Scan',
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
        _StatChip(
          label: 'Alerts',
          value: '$total',
          color: Colors.grey.shade700,
        ),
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
                  color: connected ? Colors.green.shade50 : Colors.red.shade50,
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
                    'StreetRadar ESP32',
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
                  style: TextStyle(color: Colors.grey.shade400, fontSize: 12),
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
          if (!connected) _DeviceList(svc: svc),
        ],
      ),
    );
  }
}

// ---- Device list -----------------------------------------------------------
class _DeviceList extends StatelessWidget {
  final Esp32Service svc;
  const _DeviceList({required this.svc});

  @override
  Widget build(BuildContext context) {
    final devices = svc.scannedDevices;
    final scanning = svc.connState == DeviceConnectionState.scanning;

    if (!scanning && devices.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Text(
                    'Tap Scan, then Connect on StreetRadar (not HLK-LD2451).',
          style: TextStyle(color: Colors.grey.shade500, fontSize: 12),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        Text(
          scanning ? 'Nearby devices' : 'Found devices',
          style: TextStyle(
            color: Colors.grey.shade700,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        if (scanning && devices.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(
              children: [
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.blue.shade700,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'Searching…',
                  style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                ),
              ],
            ),
          ),
        ...devices.map((d) => _DeviceRow(device: d, svc: svc)),
      ],
    );
  }
}

class _DeviceRow extends StatelessWidget {
  final BluetoothDevice device;
  final Esp32Service svc;
  const _DeviceRow({required this.device, required this.svc});

  String get _uuid => device.remoteId.str;

  @override
  Widget build(BuildContext context) {
    final connecting =
        svc.connState == DeviceConnectionState.connecting &&
        svc.scannedDevices.contains(device);

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Row(
        children: [
          Icon(Icons.bluetooth, color: Colors.blue.shade400, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  svc.labelFor(device),
                  style: TextStyle(
                    color: Colors.grey.shade900,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'MAC: $_uuid',
                  style: TextStyle(
                    color: Colors.grey.shade500,
                    fontSize: 10,
                    fontFamily: 'monospace',
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          GestureDetector(
            onTap: connecting ? null : () => svc.connectToDevice(device),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: connecting ? Colors.blue.shade50 : Colors.blue.shade700,
                borderRadius: BorderRadius.circular(16),
              ),
              child: connecting
                  ? SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.blue.shade700,
                      ),
                    )
                  : Text(
                      'Connect',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
            ),
          ),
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
