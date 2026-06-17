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
            SliverToBoxAdapter(child: _RearRadarVisualization(data: data)),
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

// Shared layout for rear radar scene (lane track vs your-car footer).
class _RadarSceneLayout {
  static const double sceneHeight = 300;
  static const double topPad = 36;
  static const double footerH = 48;
  static const double approachBlockH = 68;

  static double laneBottom(double sceneHeight) => sceneHeight - footerH;
  static double trackHeight(double sceneHeight) => laneBottom(sceneHeight) - topPad;
}

// ---- Rear radar scene ------------------------------------------------------
// Top-down rear lane: your car at bottom, detected vehicle slides in by distance.
class _RearRadarVisualization extends StatelessWidget {
  final RadarData? data;
  const _RearRadarVisualization({required this.data});

  @override
  Widget build(BuildContext context) {
    final connected = data != null;
    final maxRange = data?.maxRangeM ?? 3.75;
    final distM = data?.nearestDistanceM ?? 0.0;
    final hasTarget = distM > 0;
    final energy = _peakEnergy(data);

    final Color statusColor;
    final String statusLabel;

    if (!connected) {
      statusColor = Colors.grey;
      statusLabel = 'Waiting for data…';
    } else if (!hasTarget) {
      statusColor = Colors.green;
      statusLabel = 'Clear';
    } else if (distM < 3.0) {
      statusColor = Colors.red;
      statusLabel = 'Too Close';
    } else if (distM < 6.0) {
      statusColor = Colors.orange;
      statusLabel = 'Approaching';
    } else {
      statusColor = Colors.green;
      statusLabel = 'Safe Distance';
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: statusColor.withValues(alpha: 0.35), width: 2),
          boxShadow: [
            BoxShadow(
              color: statusColor.withValues(alpha: 0.1),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: Row(
                children: [
                  Icon(Icons.sensors, color: statusColor, size: 18),
                  const SizedBox(width: 6),
                  Text(
                    statusLabel,
                    style: TextStyle(
                      color: statusColor,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  if (connected)
                    Text(
                      hasTarget
                          ? '${distM.toStringAsFixed(1)} m'
                          : 'No target',
                      style: TextStyle(
                        color: Colors.grey.shade700,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(
              height: _RadarSceneLayout.sceneHeight,
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(14),
                ),
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: distM),
                  duration: const Duration(milliseconds: 350),
                  curve: Curves.easeOutCubic,
                  builder: (context, animDist, _) {
                    return Stack(
                      fit: StackFit.expand,
                      clipBehavior: Clip.none,
                      children: [
                        CustomPaint(
                          painter: _RearLanePainter(
                            maxRangeM: maxRange,
                            statusColor: statusColor,
                            scanning: connected && !hasTarget,
                          ),
                        ),
                        const _YourCar(),
                        if (connected && hasTarget)
                          _ApproachingCar(
                            distM: animDist,
                            maxRangeM: maxRange,
                            color: statusColor,
                            energy: energy,
                          ),
                        Positioned(
                          left: 8,
                          top: 8,
                          child: _RangeLegend(maxRangeM: maxRange),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  int _peakEnergy(RadarData? d) {
    if (d == null) return 0;
    return [
      d.movingEnergy,
      d.staticEnergy,
      ...d.movingGates,
      ...d.staticGates,
    ].reduce((a, b) => a > b ? a : b);
  }
}

class _YourCar extends StatelessWidget {
  const _YourCar();

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      height: _RadarSceneLayout.footerH,
      child: ColoredBox(
        color: const Color(0xFF151B24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.directions_car,
              color: Colors.white.withValues(alpha: 0.45),
              size: 22,
            ),
            const SizedBox(height: 2),
            Text(
              'YOU',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.35),
                fontSize: 8,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ApproachingCar extends StatelessWidget {
  final double distM;
  final double maxRangeM;
  final Color color;
  final int energy;

  const _ApproachingCar({
    required this.distM,
    required this.maxRangeM,
    required this.color,
    required this.energy,
  });

  @override
  Widget build(BuildContext context) {
    final laneBottom = _RadarSceneLayout.laneBottom(_RadarSceneLayout.sceneHeight);
    final track = _RadarSceneLayout.trackHeight(_RadarSceneLayout.sceneHeight);
    final fraction = (distM / maxRangeM).clamp(0.05, 1.0);
    final top = (_RadarSceneLayout.topPad + track * (1.0 - fraction))
        .clamp(
          _RadarSceneLayout.topPad,
          laneBottom - _RadarSceneLayout.approachBlockH,
        );

    return Positioned(
      top: top,
      left: 0,
      right: 0,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: color.withValues(alpha: 0.5)),
            ),
            child: Text(
              '${distM.toStringAsFixed(1)} m',
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Transform.rotate(
            angle: 3.14159265,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(
                    color: color.withValues(alpha: 0.45),
                    blurRadius: 12,
                    spreadRadius: 1,
                  ),
                ],
              ),
              child: const Icon(
                Icons.directions_car,
                color: Colors.white,
                size: 32,
              ),
            ),
          ),
          if (energy > 0) ...[
            const SizedBox(height: 6),
            SizedBox(
              width: 64,
              child: LinearProgressIndicator(
                value: energy / 100.0,
                backgroundColor: color.withValues(alpha: 0.2),
                color: color,
                minHeight: 4,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RangeLegend extends StatelessWidget {
  final double maxRangeM;
  const _RangeLegend({required this.maxRangeM});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _legendRow(Colors.red, '< 3 m'),
          const SizedBox(height: 2),
          _legendRow(Colors.orange, '3–6 m'),
          const SizedBox(height: 2),
          _legendRow(Colors.green, '> 6 m'),
          const SizedBox(height: 4),
          Text(
            'max ${maxRangeM.toStringAsFixed(1)} m',
            style: const TextStyle(color: Colors.white70, fontSize: 8),
          ),
        ],
      ),
    );
  }

  Widget _legendRow(Color c, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: c, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(color: Colors.white, fontSize: 9)),
      ],
    );
  }
}

class _RearLanePainter extends CustomPainter {
  final double maxRangeM;
  final Color statusColor;
  final bool scanning;

  _RearLanePainter({
    required this.maxRangeM,
    required this.statusColor,
    required this.scanning,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [const Color(0xFF1A2332), const Color(0xFF2D3A4F)],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, bg);

    const topPad = _RadarSceneLayout.topPad;
    const bottomPad = _RadarSceneLayout.footerH;
    final laneBottom = size.height - bottomPad;
    final trackH = laneBottom - topPad;

    void zone(double startM, double endM, Color color) {
      final y1 = topPad + trackH * (1.0 - (endM / maxRangeM).clamp(0.0, 1.0));
      final y2 = topPad + trackH * (1.0 - (startM / maxRangeM).clamp(0.0, 1.0));
      canvas.drawRect(
        Rect.fromLTRB(0, y1, size.width, y2),
        Paint()..color = color.withValues(alpha: 0.22),
      );
    }

    zone(6.0, maxRangeM, Colors.green);
    zone(3.0, 6.0, Colors.orange);
    zone(0.0, 3.0, Colors.red);

    final laneW = size.width * 0.42;
    final laneL = (size.width - laneW) / 2;
    final laneR = laneL + laneW;

    canvas.drawRect(
      Rect.fromLTRB(laneL, topPad, laneR, laneBottom),
      Paint()..color = Colors.white.withValues(alpha: 0.06),
    );

    final dashPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.35)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;

    final centerX = size.width / 2;
    for (double y = topPad; y < laneBottom; y += 18) {
      canvas.drawLine(Offset(centerX, y), Offset(centerX, y + 10), dashPaint);
    }

    final edgePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.25)
      ..strokeWidth = 2;
    canvas.drawLine(
      Offset(laneL, topPad),
      Offset(laneL, laneBottom),
      edgePaint,
    );
    canvas.drawLine(
      Offset(laneR, topPad),
      Offset(laneR, laneBottom),
      edgePaint,
    );

    // Lane / footer divider
    canvas.drawLine(
      Offset(0, laneBottom),
      Offset(size.width, laneBottom),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.2)
        ..strokeWidth = 1,
    );

    final tickPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.45)
      ..strokeWidth = 1;
    final textStyle = TextStyle(
      color: Colors.white.withValues(alpha: 0.55),
      fontSize: 9,
    );

    for (final m in [1.0, 2.0, 3.0, 4.0, 5.0]) {
      if (m > maxRangeM) continue;
      final y = topPad + trackH * (1.0 - m / maxRangeM);
      canvas.drawLine(Offset(laneR + 4, y), Offset(laneR + 14, y), tickPaint);
      final tp = TextPainter(
        text: TextSpan(text: '${m.toStringAsFixed(0)}m', style: textStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(laneR + 16, y - tp.height / 2));
    }

    if (scanning) {
      final origin = Offset(centerX, laneBottom - 4);
      for (var i = 1; i <= 3; i++) {
        final r = 28.0 * i;
        final pulse = Paint()
          ..color = statusColor.withValues(alpha: 0.18 / i)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2;
        canvas.drawArc(
          Rect.fromCircle(center: origin, radius: r),
          -3.14159265 * 0.85,
          3.14159265 * 0.7,
          false,
          pulse,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_RearLanePainter old) =>
      old.maxRangeM != maxRangeM ||
      old.statusColor != statusColor ||
      old.scanning != scanning;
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
