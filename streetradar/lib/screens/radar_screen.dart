import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/radar_data.dart';
import '../services/esp32_service.dart';
import '../widgets/radar_painter.dart';

class RadarScreen extends StatelessWidget {
  const RadarScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final svc = context.watch<Esp32Service>();
    final data = svc.latestData;

    return Scaffold(
      backgroundColor: const Color(0xFF0D1117),
      body: SafeArea(
        child: Column(
          children: [
            _Header(svc: svc),
            Expanded(
              child: _RadarCanvas(data: data, sensitivity: svc.sensitivity),
            ),
            _NearbyList(data: data),
            _SensitivityBar(svc: svc),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

// ---- Header ----------------------------------------------------------------
class _Header extends StatelessWidget {
  final Esp32Service svc;
  const _Header({required this.svc});

  @override
  Widget build(BuildContext context) {
    final isActive = svc.isConnected;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          const Text(
            'Live Radar',
            style: TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.bold,
            ),
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: isActive
                  ? const Color(0xFF1A3A1A)
                  : const Color(0xFF3A1A1A),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: isActive ? Colors.greenAccent : Colors.redAccent,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  isActive ? 'Active' : 'Offline',
                  style: TextStyle(
                    color: isActive ? Colors.greenAccent : Colors.redAccent,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---- Radar canvas ----------------------------------------------------------
class _RadarCanvas extends StatelessWidget {
  final RadarData? data;
  final int sensitivity;
  const _RadarCanvas({required this.data, required this.sensitivity});

  @override
  Widget build(BuildContext context) {
    // Gate energy threshold: scale from 5 (sensitive) to 50 (insensitive)
    final energyThreshold = (5 + (100 - sensitivity) * 45 ~/ 100);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: AspectRatio(
        aspectRatio: 1,
        child: CustomPaint(
          painter: RadarPainter(
            data: data,
            sensitivityThreshold: energyThreshold,
          ),
        ),
      ),
    );
  }
}

// ---- Nearby objects list ---------------------------------------------------
class _NearbyList extends StatelessWidget {
  final RadarData? data;
  const _NearbyList({required this.data});

  @override
  Widget build(BuildContext context) {
    if (data == null || data!.targetState == TargetState.none) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Text(
          'No objects detected',
          style: TextStyle(color: Colors.blueGrey.shade400, fontSize: 13),
        ),
      );
    }

    final items = <_ObjectItem>[];
    if (data!.movingDistCm > 0) {
      items.add(
        _ObjectItem(
          label: 'Moving Object',
          distM: data!.movingDistCm / 100.0,
          energy: data!.movingEnergy,
          isMoving: true,
        ),
      );
    }
    if (data!.staticDistCm > 0) {
      items.add(
        _ObjectItem(
          label: 'Stationary Object',
          distM: data!.staticDistCm / 100.0,
          energy: data!.staticEnergy,
          isMoving: false,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 4, 0, 4),
          child: Text(
            'Nearby Objects',
            style: TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        ...items.map((it) => _ObjectRow(item: it)),
      ],
    );
  }
}

class _ObjectItem {
  final String label;
  final double distM;
  final int energy;
  final bool isMoving;
  const _ObjectItem({
    required this.label,
    required this.distM,
    required this.energy,
    required this.isMoving,
  });
}

class _ObjectRow extends StatelessWidget {
  final _ObjectItem item;
  const _ObjectRow({required this.item});

  @override
  Widget build(BuildContext context) {
    final color = item.isMoving ? Colors.redAccent : Colors.blueAccent;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF141B2D),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(
            item.isMoving ? Icons.directions_run : Icons.radio_button_on,
            color: color,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              item.label,
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
          ),
          Text(
            '${item.distM.toStringAsFixed(1)} m',
            style: TextStyle(
              color: color,
              fontSize: 13,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(width: 10),
          // Energy bar
          SizedBox(
            width: 50,
            child: LinearProgressIndicator(
              value: item.energy / 100.0,
              backgroundColor: color.withValues(alpha: 0.2),
              color: color,
              minHeight: 4,
            ),
          ),
        ],
      ),
    );
  }
}

// ---- Sensitivity control ---------------------------------------------------
class _SensitivityBar extends StatelessWidget {
  final Esp32Service svc;
  const _SensitivityBar({required this.svc});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                'Radar Sensitivity',
                style: TextStyle(color: Colors.white70, fontSize: 13),
              ),
              const Spacer(),
              Text(
                '${svc.sensitivity}%',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
              ),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: Colors.blueAccent,
              inactiveTrackColor: const Color(0xFF1E2D4A),
              thumbColor: Colors.white,
              overlayColor: Colors.blueAccent.withValues(alpha: 0.2),
              trackHeight: 4,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
            ),
            child: Slider(
              value: svc.sensitivity.toDouble(),
              min: 0,
              max: 100,
              divisions: 20,
              onChanged: (v) => svc.setSensitivity(v.round()),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Less sensitive',
                style: TextStyle(color: Colors.blueGrey.shade500, fontSize: 10),
              ),
              Text(
                'More sensitive',
                style: TextStyle(color: Colors.blueGrey.shade500, fontSize: 10),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
