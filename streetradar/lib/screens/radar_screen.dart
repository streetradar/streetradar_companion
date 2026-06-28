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
            Expanded(child: _RearRadarVisualization(data: data)),
            SizedBox(height: 120, child: _NearbyList(data: data)),
            const SizedBox(height: 16),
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

// Shared layout for rear radar scene (lane track vs your-car footer).
class _RadarSceneLayout {
  static const double topPad = 36;
  static const double footerH = 48;
  static const double approachBlockH = 68;

  static double laneBottom(double h) => h - footerH;
  static double trackHeight(double h) => laneBottom(h) - topPad;
}

// ---- Rear radar scene ------------------------------------------------------
// Top-down rear lane: your car at bottom, detected vehicle slides in by distance.
class _RearRadarVisualization extends StatefulWidget {
  final RadarData? data;
  const _RearRadarVisualization({required this.data});

  @override
  State<_RearRadarVisualization> createState() =>
      _RearRadarVisualizationState();
}

class _RearRadarVisualizationState extends State<_RearRadarVisualization>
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
  void didUpdateWidget(_RearRadarVisualization old) {
    super.didUpdateWidget(old);
    _syncAnimations();
  }

  void _syncAnimations() {
    final distM = widget.data?.nearestDistanceM ?? 0.0;
    final hasTarget = distM > 0;
    final isClose = hasTarget && distM < 3.0;
    final isApproaching = hasTarget && distM >= 3.0 && distM < 6.0;

    if (isClose) {
      if (!_pulseCtrl.isAnimating) {
        _pulseCtrl.repeat(reverse: true);
      }
      _scanCtrl.stop();
    } else if (isApproaching) {
      _pulseCtrl.stop();
      _pulseCtrl.value = 0;
      if (!_scanCtrl.isAnimating) _scanCtrl.repeat();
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
      child: AnimatedBuilder(
        animation: _pulseAnim,
        builder: (context, child) {
          final glowAlpha = (connected && hasTarget && distM < 3.0)
              ? 0.08 + _pulseAnim.value * 0.18
              : 0.1;
          final borderAlpha = (connected && hasTarget && distM < 3.0)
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
                  blurRadius: (connected && hasTarget && distM < 3.0)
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
                      maxLines: 1,
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (connected)
                    Flexible(
                      child: Text(
                        hasTarget
                            ? '${distM.toStringAsFixed(1)} m'
                            : 'No target',
                        style: TextStyle(
                          color: Colors.grey.shade700,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(14),
                ),
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: distM),
                  duration: const Duration(milliseconds: 350),
                  curve: Curves.easeOutCubic,
                  builder: (context, animDist, _) {
                    return LayoutBuilder(
                      builder: (context, constraints) {
                        final sceneH = constraints.maxHeight;
                        return Stack(
                          fit: StackFit.expand,
                          clipBehavior: Clip.none,
                          children: [
                            AnimatedBuilder(
                              animation: _scanCtrl,
                              builder: (context, _) => CustomPaint(
                                painter: _RearLanePainter(
                                  maxRangeM: maxRange,
                                  statusColor: statusColor,
                                  scanning: connected && !hasTarget,
                                  scanProgress: _scanCtrl.value,
                                  distM: hasTarget ? animDist : null,
                                ),
                              ),
                            ),
                            const _YourCar(),
                            if (connected && hasTarget)
                              _ApproachingCar(
                                distM: animDist,
                                maxRangeM: maxRange,
                                color: statusColor,
                                energy: energy,
                                pulseAnim: _pulseAnim,
                                sceneHeight: sceneH,
                              ),
                            Positioned(
                              left: 8,
                              top: 8,
                              child: _RangeLegend(maxRangeM: maxRange),
                            ),
                          ],
                        );
                      },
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

// ---------------------------------------------------------------------------
// Lane painter — road stripes, distance rings, optional sweep line.
// ---------------------------------------------------------------------------
class _RearLanePainter extends CustomPainter {
  final double maxRangeM;
  final Color statusColor;
  final bool scanning;
  final double scanProgress; // 0..1 repeating
  final double? distM; // non-null when a target is present

  const _RearLanePainter({
    required this.maxRangeM,
    required this.statusColor,
    required this.scanning,
    required this.scanProgress,
    this.distM,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final laneBottom = _RadarSceneLayout.laneBottom(size.height);
    final topPad = _RadarSceneLayout.topPad;
    if (laneBottom <= topPad) return;
    final trackH = laneBottom - topPad;
    final laneW = size.width;

    // ---- Background --------------------------------------------------------
    final bgPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [const Color(0xFF1A2030), const Color(0xFF151B24)],
      ).createShader(Rect.fromLTWH(0, topPad, laneW, laneBottom - topPad));
    canvas.drawRect(Rect.fromLTRB(0, topPad, laneW, laneBottom), bgPaint);

    // ---- Lane markings (dashed center lines) --------------------------------
    final dashPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.10)
      ..strokeWidth = 2;

    void drawDashedLine(double x) {
      const dashH = 18.0;
      const gapH = 14.0;
      double y = topPad + 8;
      while (y < laneBottom - 8) {
        canvas.drawLine(Offset(x, y), Offset(x, y + dashH), dashPaint);
        y += dashH + gapH;
      }
    }

    drawDashedLine(laneW * 1 / 3);
    drawDashedLine(laneW * 2 / 3);

    // ---- Distance rings ----------------------------------------------------
    const ringCount = 4;
    for (int i = 1; i <= ringCount; i++) {
      final fraction = i / ringCount;
      // fraction=1 → top of lane (max range), fraction=0 → bottom (near you)
      final y = topPad + trackH * (1.0 - fraction);
      final distLabel = (maxRangeM * fraction).toStringAsFixed(1);

      // Ring line
      final ringPaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.07)
        ..strokeWidth = 1;
      canvas.drawLine(Offset(0, y), Offset(laneW, y), ringPaint);

      // Label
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

    // ---- Proximity danger gradient (when target present) -------------------
    if (distM != null && distM! > 0) {
      final fraction = (distM! / maxRangeM).clamp(0.0, 1.0);
      // Danger zone from "your car" up to where the target is
      final targetY = topPad + trackH * (1.0 - fraction);
      final dangerAlpha = ((1.0 - fraction) * 0.28).clamp(0.0, 0.28);

      final dangerPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          stops: const [0.0, 1.0],
          colors: [
            statusColor.withValues(alpha: dangerAlpha),
            statusColor.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromLTRB(0, targetY, laneW, laneBottom));
      canvas.drawRect(
        Rect.fromLTRB(0, targetY, laneW, laneBottom),
        dangerPaint,
      );
    }

    // ---- Sweep line (only when scanning / no target) -----------------------
    if (scanning) {
      // Sweeps top-to-bottom then fades out
      final sweepY = topPad + trackH * scanProgress;

      // Glow leading edge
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

      // Hard leading line
      final linePaint = Paint()
        ..color = statusColor.withValues(alpha: 0.65)
        ..strokeWidth = 1.5;
      canvas.drawLine(Offset(0, sweepY), Offset(laneW, sweepY), linePaint);
    }
  }

  @override
  bool shouldRepaint(_RearLanePainter old) =>
      old.scanProgress != scanProgress ||
      old.statusColor != statusColor ||
      old.scanning != scanning ||
      old.distM != distM ||
      old.maxRangeM != maxRangeM;
}

// ---------------------------------------------------------------------------
// Your car — fixed footer strip.
// ---------------------------------------------------------------------------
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

// ---------------------------------------------------------------------------
// Approaching car — positioned by distance, with pulse glow when close.
// ---------------------------------------------------------------------------
class _ApproachingCar extends StatelessWidget {
  final double distM;
  final double maxRangeM;
  final Color color;
  final int energy;
  final Animation<double> pulseAnim;
  final double sceneHeight;

  const _ApproachingCar({
    required this.distM,
    required this.maxRangeM,
    required this.color,
    required this.energy,
    required this.pulseAnim,
    required this.sceneHeight,
  });

  @override
  Widget build(BuildContext context) {
    final laneBottom = _RadarSceneLayout.laneBottom(sceneHeight);
    final track = _RadarSceneLayout.trackHeight(sceneHeight);
    final topPad = _RadarSceneLayout.topPad;
    if (laneBottom <= topPad || track <= 0) return const SizedBox.shrink();

    final fraction = (distM / maxRangeM).clamp(0.05, 1.0);
    final centerY = topPad + track * (1.0 - fraction);

    const blockH = _RadarSceneLayout.approachBlockH;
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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Distance badge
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
              // Car icon (rotated 180° = facing toward viewer)
              Transform.rotate(
                angle: 3.14159265,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 5,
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
                    size: 32,
                  ),
                ),
              ),
              // Energy bar
              if (energy > 0) ...[
                const SizedBox(height: 6),
                SizedBox(
                  width: 64,
                  child: LinearProgressIndicator(
                    value: (energy / 100.0).clamp(0.0, 1.0),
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

// ---- Nearby objects list ---------------------------------------------------
class _NearbyList extends StatelessWidget {
  final RadarData? data;
  const _NearbyList({required this.data});

  @override
  Widget build(BuildContext context) {
    final hasTarget = data != null && data!.targetState != TargetState.none;
    final items = <_ObjectItem>[];
    if (data != null) {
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
        SizedBox(
          height: 90,
          child: hasTarget
              ? Column(
                  children: items.map((it) => _ObjectRow(item: it)).toList(),
                )
              : Center(
                  child: Text(
                    'No objects detected in range',
                    style: TextStyle(color: Colors.grey.shade500, fontSize: 13),
                  ),
                ),
        ),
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
