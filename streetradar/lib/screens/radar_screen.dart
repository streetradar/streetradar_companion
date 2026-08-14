import 'dart:math' as math;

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
        child: Column(
          children: [
            _Header(svc: svc),
            Expanded(child: _VehicleRadarVisualization(data: data)),
            SizedBox(height: 140, child: _TargetList(data: data)),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}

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
            'Vehicle Radar',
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
              color: isActive ? Colors.green.shade50 : Colors.red.shade50,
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
                    color: isActive
                        ? Colors.green.shade700
                        : Colors.red.shade700,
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

class _RadarSceneLayout {
  static const double topPad = 28;
  static const double footerH = 48;
  static double laneBottom(double h) => h - footerH;
  static double trackHeight(double h) => laneBottom(h) - topPad;
}

class _VehicleRadarVisualization extends StatefulWidget {
  final RadarData? data;
  const _VehicleRadarVisualization({required this.data});

  @override
  State<_VehicleRadarVisualization> createState() =>
      _VehicleRadarVisualizationState();
}

class _VehicleRadarVisualizationState extends State<_VehicleRadarVisualization>
    with TickerProviderStateMixin {
  late final AnimationController _pulseCtrl;
  late final AnimationController _scanCtrl;
  late final Animation<double> _pulseAnim;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    _pulseAnim = CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut);
    _scanCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat();
    _syncAnimations();
  }

  @override
  void didUpdateWidget(_VehicleRadarVisualization old) {
    super.didUpdateWidget(old);
    _syncAnimations();
  }

  void _syncAnimations() {
    final nearest = widget.data?.nearestApproaching;
    final distM = nearest?.distanceM.toDouble() ?? 0;
    final ttc = nearest?.ttcSeconds;
    final critical = nearest != null &&
        ((ttc != null && ttc < 2.0) || distM < 15);

    if (critical) {
      if (!_pulseCtrl.isAnimating) _pulseCtrl.repeat(reverse: true);
      _scanCtrl.stop();
    } else {
      _pulseCtrl.stop();
      _pulseCtrl.value = 0;
      if (!_scanCtrl.isAnimating) _scanCtrl.repeat();
    }
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _scanCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final connected = data != null;
    final maxRange = data?.maxRangeM ?? 100.0;
    final nearest = data?.nearestApproaching ?? data?.nearest;
    final distM = nearest?.distanceM.toDouble() ?? 0.0;
    final hasTarget = nearest != null;
    final speed = nearest?.speedKmh ?? 0;
    final ttc = nearest?.ttcSeconds;

    final Color statusColor;
    final String statusLabel;

    if (!connected) {
      statusColor = Colors.grey;
      statusLabel = 'Waiting for data…';
    } else if (!hasTarget) {
      statusColor = Colors.green;
      statusLabel = 'Clear behind';
    } else if ((ttc != null && ttc < 2.0) || distM < 15) {
      statusColor = Colors.red;
      statusLabel = 'Closing fast';
    } else if ((ttc != null && ttc < 4.0) || distM < 40) {
      statusColor = Colors.orange;
      statusLabel = 'Vehicle approaching';
    } else {
      statusColor = Colors.green;
      statusLabel = 'Traffic in range';
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: AnimatedBuilder(
        animation: _pulseAnim,
        builder: (context, child) {
          final glowAlpha = (connected && hasTarget && statusColor == Colors.red)
              ? 0.08 + _pulseAnim.value * 0.18
              : 0.1;
          final borderAlpha =
              (connected && hasTarget && statusColor == Colors.red)
                  ? 0.35 + _pulseAnim.value * 0.45
                  : 0.35;

          return Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: statusColor.withValues(alpha: borderAlpha),
                width: 2,
              ),
              boxShadow: [
                BoxShadow(
                  color: statusColor.withValues(alpha: glowAlpha),
                  blurRadius: statusColor == Colors.red
                      ? 18 + _pulseAnim.value * 12
                      : 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: child,
          );
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: Row(
                children: [
                  Icon(Icons.sensors, color: statusColor, size: 18),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      statusLabel,
                      style: TextStyle(
                        color: statusColor,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (connected && hasTarget) ...[
                    const SizedBox(width: 6),
                    Text(
                      '${distM.toStringAsFixed(0)} m'
                      '${speed > 0 ? ' · $speed km/h' : ''}',
                      style: TextStyle(
                        color: Colors.grey.shade700,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(14),
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final sceneH = constraints.maxHeight;
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        AnimatedBuilder(
                          animation: _scanCtrl,
                          builder: (context, _) => CustomPaint(
                            painter: _RearLanePainter(
                              maxRangeM: maxRange,
                              statusColor: statusColor,
                              scanning: connected && !hasTarget,
                              scanProgress: _scanCtrl.value,
                              targets: data?.targets ?? const [],
                            ),
                          ),
                        ),
                        const _YourCar(),
                        if (data != null)
                          ..._buildTargetMarkers(
                            data.targets,
                            maxRange,
                            sceneH,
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

  List<Widget> _buildTargetMarkers(
    List<VehicleTarget> targets,
    double maxRange,
    double sceneH,
  ) {
    final sorted = [...targets]
      ..sort((a, b) => b.distanceM.compareTo(a.distanceM));
    return [
      for (final t in sorted)
        _VehicleMarker(
          target: t,
          maxRangeM: maxRange,
          pulseAnim: _pulseAnim,
          sceneHeight: sceneH,
        ),
    ];
  }
}

class _RearLanePainter extends CustomPainter {
  final double maxRangeM;
  final Color statusColor;
  final bool scanning;
  final double scanProgress;
  final List<VehicleTarget> targets;

  const _RearLanePainter({
    required this.maxRangeM,
    required this.statusColor,
    required this.scanning,
    required this.scanProgress,
    required this.targets,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final laneBottom = _RadarSceneLayout.laneBottom(size.height);
    final topPad = _RadarSceneLayout.topPad;
    if (laneBottom <= topPad) return;
    final trackH = laneBottom - topPad;
    final laneW = size.width;

    final bgPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFF1A2030), Color(0xFF151B24)],
      ).createShader(Rect.fromLTWH(0, topPad, laneW, laneBottom - topPad));
    canvas.drawRect(Rect.fromLTRB(0, topPad, laneW, laneBottom), bgPaint);

    final dashPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.10)
      ..strokeWidth = 2;

    void drawDashedLine(double x) {
      const dashH = 18.0;
      const gapH = 14.0;
      var y = topPad + 8;
      while (y < laneBottom - 8) {
        canvas.drawLine(Offset(x, y), Offset(x, y + dashH), dashPaint);
        y += dashH + gapH;
      }
    }

    drawDashedLine(laneW * 1 / 3);
    drawDashedLine(laneW * 2 / 3);

    const ringCount = 5;
    for (var i = 1; i <= ringCount; i++) {
      final fraction = i / ringCount;
      final y = topPad + trackH * (1.0 - fraction);
      final distLabel = (maxRangeM * fraction).toStringAsFixed(0);

      canvas.drawLine(
        Offset(0, y),
        Offset(laneW, y),
        Paint()
          ..color = Colors.white.withValues(alpha: 0.07)
          ..strokeWidth = 1,
      );

      final tp = TextPainter(
        text: TextSpan(
          text: '${distLabel}m',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.22),
            fontSize: 9,
            fontWeight: FontWeight.w500,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(laneW - tp.width - 6, y - tp.height - 2));
    }

    // Closest approaching danger wash
    VehicleTarget? closest;
    for (final t in targets) {
      if (!t.isApproaching) continue;
      if (closest == null || t.distanceM < closest.distanceM) closest = t;
    }
    if (closest != null) {
      final fraction = (closest.distanceM / maxRangeM).clamp(0.0, 1.0);
      final targetY = topPad + trackH * (1.0 - fraction);
      final dangerAlpha = ((1.0 - fraction) * 0.28).clamp(0.0, 0.28);
      final color = (closest.ttcSeconds != null && closest.ttcSeconds! < 2.0) ||
              closest.distanceM < 15
          ? Colors.red
          : statusColor;
      final dangerPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            color.withValues(alpha: dangerAlpha),
            color.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromLTRB(0, targetY, laneW, laneBottom));
      canvas.drawRect(
        Rect.fromLTRB(0, targetY, laneW, laneBottom),
        dangerPaint,
      );
    }

    if (scanning) {
      final sweepY = topPad + trackH * scanProgress;
      final glowPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            statusColor.withValues(alpha: 0.0),
            statusColor.withValues(alpha: 0.18),
            statusColor.withValues(alpha: 0.5),
          ],
          stops: const [0.0, 0.7, 1.0],
        ).createShader(Rect.fromLTWH(0, sweepY - 36, laneW, 36));
      canvas.drawRect(Rect.fromLTWH(0, sweepY - 36, laneW, 36), glowPaint);
      canvas.drawLine(
        Offset(0, sweepY),
        Offset(laneW, sweepY),
        Paint()
          ..color = statusColor.withValues(alpha: 0.65)
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(_RearLanePainter old) =>
      old.scanProgress != scanProgress ||
      old.statusColor != statusColor ||
      old.scanning != scanning ||
      old.maxRangeM != maxRangeM ||
      old.targets != targets;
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

class _VehicleMarker extends StatelessWidget {
  final VehicleTarget target;
  final double maxRangeM;
  final Animation<double> pulseAnim;
  final double sceneHeight;

  const _VehicleMarker({
    required this.target,
    required this.maxRangeM,
    required this.pulseAnim,
    required this.sceneHeight,
  });

  @override
  Widget build(BuildContext context) {
    final laneBottom = _RadarSceneLayout.laneBottom(sceneHeight);
    final track = _RadarSceneLayout.trackHeight(sceneHeight);
    final topPad = _RadarSceneLayout.topPad;
    if (laneBottom <= topPad || track <= 0) return const SizedBox.shrink();

    final fraction = (target.distanceM / maxRangeM).clamp(0.05, 1.0);
    final centerY = topPad + track * (1.0 - fraction);
    // Map ±20° FOV across the lane width.
    final angleNorm = (target.angleDeg / 20.0).clamp(-1.0, 1.0);
    final centerX = 0.5 + angleNorm * 0.35;

    final color = !target.isApproaching
        ? Colors.blue.shade400
        : ((target.ttcSeconds != null && target.ttcSeconds! < 2.0) ||
                target.distanceM < 15)
            ? Colors.red
            : Colors.orange;

    const blockH = 72.0;
    final top = (centerY - blockH / 2).clamp(
      topPad.toDouble(),
      (laneBottom - blockH).clamp(topPad.toDouble(), double.infinity),
    );

    return AnimatedBuilder(
      animation: pulseAnim,
      builder: (context, _) {
        final glowRadius = 10.0 + pulseAnim.value * 16.0;
        final glowAlpha = 0.35 + pulseAnim.value * 0.35;
        return Positioned(
          top: top,
          left: 0,
          right: 0,
          child: Align(
            alignment: Alignment(centerX * 2 - 1, 0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: color.withValues(alpha: 0.5)),
                  ),
                  child: Text(
                    '${target.distanceM} m'
                    '${target.speedKmh > 0 ? ' · ${target.speedKmh} km/h' : ''}',
                    style: TextStyle(
                      color: color,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Transform.rotate(
                  angle: math.pi,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: [
                        BoxShadow(
                          color: color.withValues(alpha: glowAlpha),
                          blurRadius: glowRadius,
                          spreadRadius: pulseAnim.value * 2,
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.directions_car,
                      color: Colors.white,
                      size: 28,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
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
          _legendRow(Colors.red, '< 15 m / TTC < 2 s'),
          const SizedBox(height: 2),
          _legendRow(Colors.orange, '< 40 m'),
          const SizedBox(height: 2),
          _legendRow(Colors.blue.shade300, 'Receding'),
          const SizedBox(height: 4),
          Text(
            'max ${maxRangeM.toStringAsFixed(0)} m · LD2451',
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

class _TargetList extends StatelessWidget {
  final RadarData? data;
  const _TargetList({required this.data});

  @override
  Widget build(BuildContext context) {
    final targets = data?.targets ?? const <VehicleTarget>[];
    final sorted = [...targets]
      ..sort((a, b) => a.distanceM.compareTo(b.distanceM));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 0, 4),
          child: Text(
            'Detected Vehicles',
            style: TextStyle(
              color: Colors.grey.shade800,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Expanded(
          child: sorted.isEmpty
              ? Center(
                  child: Text(
                    'No vehicles in range',
                    style: TextStyle(color: Colors.grey.shade500, fontSize: 13),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: sorted.length,
                  itemBuilder: (context, i) => _TargetRow(target: sorted[i]),
                ),
        ),
      ],
    );
  }
}

class _TargetRow extends StatelessWidget {
  final VehicleTarget target;
  const _TargetRow({required this.target});

  @override
  Widget build(BuildContext context) {
    final color = target.isApproaching
        ? Colors.red.shade600
        : Colors.blue.shade600;
    final ttc = target.ttcSeconds;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Row(
        children: [
          Icon(Icons.directions_car, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  target.directionLabel,
                  style: TextStyle(color: Colors.grey.shade800, fontSize: 13),
                ),
                Text(
                  '${target.angleDeg > 0 ? '+' : ''}${target.angleDeg}° · SNR ${target.snr}'
                  '${ttc != null ? ' · TTC ${ttc.toStringAsFixed(1)}s' : ''}',
                  style: TextStyle(color: Colors.grey.shade500, fontSize: 11),
                ),
              ],
            ),
          ),
          Text(
            '${target.distanceM} m',
            style: TextStyle(
              color: color,
              fontSize: 13,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(width: 10),
          Text(
            '${target.speedKmh} km/h',
            style: TextStyle(
              color: Colors.grey.shade700,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
