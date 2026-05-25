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
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(child: _Header(svc: svc)),
            SliverToBoxAdapter(
              child: _RadarCanvas(data: data, sensitivity: svc.sensitivity),
            ),
            SliverToBoxAdapter(child: _NearbyList(data: data)),
            SliverToBoxAdapter(
              child: _SectionLabel(label: 'Range Profile'),
            ),
            SliverToBoxAdapter(child: _GateEnergyChart(data: data)),
            SliverToBoxAdapter(child: _SensitivityBar(svc: svc)),
            const SliverToBoxAdapter(child: SizedBox(height: 16)),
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

// ---- Section label ---------------------------------------------------------
class _SectionLabel extends StatelessWidget {
  final String label;
  const _SectionLabel({required this.label});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

// ---- Gate energy bar chart -------------------------------------------------
// Displays the raw per-gate energy profile from the mmWave sensor.
// Each gate represents ~0.75 m (LD2410C) or ~0.70 m (LD2420).
// Red bars = moving energy, blue bars = stationary energy, stacked side-by-side.
class _GateEnergyChart extends StatelessWidget {
  final RadarData? data;
  const _GateEnergyChart({required this.data});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      decoration: BoxDecoration(
        color: const Color(0xFF0A0F1E),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF1E2D4A)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Legend
          Row(
            children: [
              _LegendDot(color: const Color(0xFFE53935), label: 'Moving'),
              const SizedBox(width: 16),
              _LegendDot(color: const Color(0xFF1565C0), label: 'Static'),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 120,
            child: data == null
                ? Center(
                    child: Text(
                      'Awaiting radar data…',
                      style: TextStyle(
                        color: Colors.blueGrey.shade500,
                        fontSize: 12,
                      ),
                    ),
                  )
                : CustomPaint(
                    size: const Size(double.infinity, 120),
                    painter: _GateBarPainter(data: data!),
                  ),
          ),
          const SizedBox(height: 4),
          // X-axis label
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '0 m',
                style: TextStyle(color: Colors.blueGrey.shade500, fontSize: 9),
              ),
              Text(
                '← Distance from sensor →',
                style: TextStyle(color: Colors.blueGrey.shade500, fontSize: 9),
              ),
              Text(
                data != null
                    ? '${data!.maxRangeM.toStringAsFixed(1)} m'
                    : '— m',
                style: TextStyle(color: Colors.blueGrey.shade500, fontSize: 9),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;
  const _LegendDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(color: Colors.blueGrey.shade400, fontSize: 11),
        ),
      ],
    );
  }
}

class _GateBarPainter extends CustomPainter {
  final RadarData data;
  const _GateBarPainter({required this.data});

  @override
  void paint(Canvas canvas, Size size) {
    final gates = data.gateCount;
    final barGroupWidth = size.width / gates;
    final barWidth = barGroupWidth * 0.38;
    final gap = barGroupWidth * 0.04;
    const topPad = 4.0;
    final chartH = size.height - topPad;

    final movPaint = Paint()..color = const Color(0xFFE53935);
    final staPaint = Paint()..color = const Color(0xFF1565C0);
    final gridPaint = Paint()
      ..color = const Color(0xFF1E2D4A)
      ..strokeWidth = 0.5;

    // Horizontal grid lines at 25%, 50%, 75%, 100%
    for (final pct in [0.25, 0.5, 0.75, 1.0]) {
      final y = topPad + chartH * (1 - pct);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    for (int g = 0; g < gates; g++) {
      final movE = data.movingGates[g].clamp(0, 100) / 100.0;
      final staE = data.staticGates[g].clamp(0, 100) / 100.0;
      final groupX = g * barGroupWidth;

      // Moving bar (left of pair)
      final movH = movE * chartH;
      if (movH > 0) {
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(
              groupX + gap,
              topPad + chartH - movH,
              barWidth,
              movH,
            ),
            topLeft: const Radius.circular(2),
            topRight: const Radius.circular(2),
          ),
          movPaint
            ..color = Color.lerp(
              const Color(0xFF5C1010),
              const Color(0xFFFF5252),
              movE,
            )!,
        );
      }

      // Static bar (right of pair)
      final staH = staE * chartH;
      if (staH > 0) {
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(
              groupX + gap + barWidth + gap,
              topPad + chartH - staH,
              barWidth,
              staH,
            ),
            topLeft: const Radius.circular(2),
            topRight: const Radius.circular(2),
          ),
          staPaint
            ..color = Color.lerp(
              const Color(0xFF0D1A3A),
              const Color(0xFF42A5F5),
              staE,
            )!,
        );
      }

      // Gate distance tick label (every other gate)
      if (g % 2 == 0) {
        final distM = (g + 1) * data.gateWidthM;
        final label = distM.toStringAsFixed(1);
        final tp = TextPainter(
          text: TextSpan(
            text: label,
            style: TextStyle(
              color: Colors.blueGrey.shade600,
              fontSize: 8,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(
          canvas,
          Offset(groupX + barGroupWidth / 2 - tp.width / 2, size.height - tp.height),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_GateBarPainter old) => old.data != data;
}

// ---- Sensitivity control ---------------------------------------------------
// Uses local state so the knob tracks the finger immediately,
// but only sends the command to the sensor on release (onChangeEnd)
// to avoid hammering the httpd task with blocking UART config sequences.
class _SensitivityBar extends StatefulWidget {
  final Esp32Service svc;
  const _SensitivityBar({required this.svc});

  @override
  State<_SensitivityBar> createState() => _SensitivityBarState();
}

class _SensitivityBarState extends State<_SensitivityBar> {
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final committed = widget.svc.sensitivity.toDouble();
    final display = _dragging ?? committed;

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
                '${display.round()}%',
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
              value: display,
              min: 0,
              max: 100,
              divisions: 20,
              onChanged: (v) => setState(() => _dragging = v),
              onChangeEnd: (v) {
                setState(() => _dragging = null);
                widget.svc.setSensitivity(v.round());
              },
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
