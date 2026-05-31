import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/radar_data.dart';
import '../services/esp32_service.dart';

class RadarScreen extends StatelessWidget {
  const RadarScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final svc = context.watch<Esp32Service>();
    final data = svc.latestData;

    return Scaffold(
      backgroundColor: Colors.grey.shade50,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(child: _Header(svc: svc)),
            SliverToBoxAdapter(child: _RearProximityCard(data: data)),
            SliverToBoxAdapter(
              child: _SectionLabel(label: 'Range Profile'),
            ),
            SliverToBoxAdapter(child: _GateEnergyChart(data: data)),
            SliverToBoxAdapter(child: _NearbyList(data: data)),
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
          Text(
            'Rear Radar',
            style: TextStyle(
              color: Colors.grey.shade900,
              fontSize: 22,
              fontWeight: FontWeight.bold,
            ),
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: isActive
                  ? Colors.green.shade50
                  : Colors.red.shade50,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: isActive ? Colors.green : Colors.red,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  isActive ? 'Active' : 'Offline',
                  style: TextStyle(
                    color: isActive ? Colors.green.shade700 : Colors.red.shade700,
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

// ---- Rear proximity card ---------------------------------------------------
// Big, prominent distance display — the primary car-centric view.
class _RearProximityCard extends StatelessWidget {
  final RadarData? data;
  const _RearProximityCard({required this.data});

  @override
  Widget build(BuildContext context) {
    final hasTarget = data != null &&
        (data!.targetState == TargetState.moving ||
         data!.targetState == TargetState.both);

    final distM = hasTarget ? data!.movingDistCm / 100.0 : 0.0;
    final energy = hasTarget ? data!.movingEnergy : 0;

    final Color statusColor;
    final String statusLabel;
    final IconData statusIcon;

    if (!hasTarget || distM == 0) {
      statusColor = Colors.green;
      statusLabel = 'Clear';
      statusIcon = Icons.check_circle;
    } else if (distM < 3.0) {
      statusColor = Colors.red;
      statusLabel = 'Too Close';
      statusIcon = Icons.warning;
    } else if (distM < 6.0) {
      statusColor = Colors.orange;
      statusLabel = 'Approaching';
      statusIcon = Icons.info;
    } else {
      statusColor = Colors.green;
      statusLabel = 'Safe Distance';
      statusIcon = Icons.check_circle;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: statusColor.withValues(alpha: 0.3), width: 2),
          boxShadow: [
            BoxShadow(
              color: statusColor.withValues(alpha: 0.08),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          children: [
            Icon(statusIcon, color: statusColor, size: 36),
            const SizedBox(height: 8),
            Text(
              statusLabel,
              style: TextStyle(
                color: statusColor,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              hasTarget ? distM.toStringAsFixed(1) : '—',
              style: TextStyle(
                color: Colors.grey.shade900,
                fontSize: 64,
                fontWeight: FontWeight.bold,
                height: 1,
              ),
            ),
            Text(
              'meters behind',
              style: TextStyle(color: Colors.grey.shade500, fontSize: 14),
            ),
            if (hasTarget && energy > 0) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: 120,
                child: LinearProgressIndicator(
                  value: energy / 100.0,
                  backgroundColor: statusColor.withValues(alpha: 0.15),
                  color: statusColor,
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Signal strength: $energy%',
                style: TextStyle(color: Colors.grey.shade500, fontSize: 11),
              ),
            ],
          ],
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
        padding: const EdgeInsets.all(16),
        child: Text(
          'No objects detected in range',
          style: TextStyle(color: Colors.grey.shade500, fontSize: 13),
        ),
      );
    }

    final items = <_ObjectItem>[];
    if (data!.movingDistCm > 0) {
      items.add(
        _ObjectItem(
          label: 'Moving Vehicle',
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
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 0, 4),
          child: Text(
            'Detected Objects',
            style: TextStyle(
              color: Colors.grey.shade800,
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
    final color = item.isMoving ? Colors.red.shade600 : Colors.blue.shade600;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Row(
        children: [
          Icon(
            item.isMoving ? Icons.directions_car : Icons.circle,
            color: color,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              item.label,
              style: TextStyle(color: Colors.grey.shade800, fontSize: 13),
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
          SizedBox(
            width: 50,
            child: LinearProgressIndicator(
              value: item.energy / 100.0,
              backgroundColor: color.withValues(alpha: 0.15),
              color: color,
              minHeight: 4,
              borderRadius: BorderRadius.circular(2),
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
        style: TextStyle(
          color: Colors.grey.shade800,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

// ---- Gate energy bar chart -------------------------------------------------
class _GateEnergyChart extends StatelessWidget {
  final RadarData? data;
  const _GateEnergyChart({required this.data});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _LegendDot(color: Colors.red.shade400, label: 'Moving'),
              const SizedBox(width: 16),
              _LegendDot(color: Colors.blue.shade400, label: 'Static'),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 120,
            child: data == null
                ? Center(
                    child: Text(
                      'Awaiting radar data…',
                      style: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                    ),
                  )
                : CustomPaint(
                    size: const Size(double.infinity, 120),
                    painter: _GateBarPainter(data: data!),
                  ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('0 m', style: TextStyle(color: Colors.grey.shade400, fontSize: 9)),
              Text('← Distance behind →',
                  style: TextStyle(color: Colors.grey.shade400, fontSize: 9)),
              Text(
                data != null ? '${data!.maxRangeM.toStringAsFixed(1)} m' : '— m',
                style: TextStyle(color: Colors.grey.shade400, fontSize: 9),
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
        Text(label, style: TextStyle(color: Colors.grey.shade500, fontSize: 11)),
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

    final gridPaint = Paint()
      ..color = Colors.grey.shade200
      ..strokeWidth = 0.5;

    for (final pct in [0.25, 0.5, 0.75, 1.0]) {
      final y = topPad + chartH * (1 - pct);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    for (int g = 0; g < gates; g++) {
      final movE = data.movingGates[g].clamp(0, 100) / 100.0;
      final staE = data.staticGates[g].clamp(0, 100) / 100.0;
      final groupX = g * barGroupWidth;

      final movH = movE * chartH;
      if (movH > 0) {
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(groupX + gap, topPad + chartH - movH, barWidth, movH),
            topLeft: const Radius.circular(2),
            topRight: const Radius.circular(2),
          ),
          Paint()..color = Color.lerp(Colors.red.shade100, Colors.red.shade600, movE)!,
        );
      }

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
          Paint()..color = Color.lerp(Colors.blue.shade50, Colors.blue.shade400, staE)!,
        );
      }

      if (g % 2 == 0) {
        final distM = (g + 1) * data.gateWidthM;
        final label = distM.toStringAsFixed(1);
        final tp = TextPainter(
          text: TextSpan(
            text: label,
            style: TextStyle(color: Colors.grey.shade400, fontSize: 8),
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
