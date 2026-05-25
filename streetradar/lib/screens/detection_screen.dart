import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/detection_models.dart';
import '../models/radar_data.dart';
import '../services/esp32_service.dart';
import '../services/yolo_controller.dart';
import '../widgets/bbox_painter.dart';
import 'calibration_screen.dart';

class DetectionScreen extends StatefulWidget {
  const DetectionScreen({super.key});

  @override
  State<DetectionScreen> createState() => _DetectionScreenState();
}

class _DetectionScreenState extends State<DetectionScreen>
    with AutomaticKeepAliveClientMixin {
  int? _tappedIndex;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<YoloController>().init();
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final device = context.watch<Esp32Service>();

    return Scaffold(
      backgroundColor: const Color(0xFF0D1117),
      body: Consumer<YoloController>(
        builder: (ctx, ctrl, _) {
          if (!device.isConnected) {
            return const _StateView(
              icon: Icons.wifi_off_rounded,
              title: 'Connect to the StreetRadar board',
              message:
                  'Join StreetRadar_AP from the Home tab, then return here to start the ESP32 camera + YOLO pipeline.',
            );
          }

          if (ctrl.error != null && ctrl.latestFrameBytes == null) {
            return _StateView(
              icon: Icons.error_outline,
              title: 'Detection unavailable',
              message: ctrl.error!,
            );
          }

          if (ctrl.latestFrameBytes == null) {
            return const _StateView(
              icon: Icons.photo_camera_back_outlined,
              title: 'Waiting for camera frames',
              message:
                  'The mobile app is connected. Starting remote capture and loading the YOLO session...',
              loading: true,
            );
          }

          return SafeArea(
            child: Column(
              children: [
                // Camera feed
                AspectRatio(
                  aspectRatio: ctrl.frameAspectRatio,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.memory(
                        ctrl.latestFrameBytes!,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                        filterQuality: FilterQuality.low,
                      ),
                      _BboxOverlay(
                        detections: ctrl.frame.detections,
                        imageWidth: ctrl.frame.imageWidth,
                        imageHeight: ctrl.frame.imageHeight,
                        fit: BoxFit.cover,
                        highlightIndex: _tappedIndex,
                        onTap: (i, det) {
                          setState(() => _tappedIndex = i);
                          _showCalibrationSheet(ctx, ctrl, det);
                        },
                      ),
                      _HudBar(
                        captureMs: ctrl.frame.captureMs,
                        inferenceMs: ctrl.frame.inferenceMs,
                        count: ctrl.frame.detections.length,
                        radarBackedCount: ctrl.frame.detections
                            .where((d) => d.isRadarBacked)
                            .length,
                      ),
                      _CalibrationButton(
                        onTap: () => _openCalibrationScreen(ctx),
                      ),
                    ],
                  ),
                ),
                // Live radar range profile
                Expanded(
                  child: _RangeProfilePanel(data: device.latestData),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showCalibrationSheet(
    BuildContext context,
    YoloController ctrl,
    Detection det,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF141B2D),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => _CalibrationSheet(
        detection: det,
        onSave: (distM) {
          ctrl.calibrate(det.classId, distM, det.bboxHeightNorm);
          Navigator.pop(context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Calibrated ${det.label} @ ${distM.toStringAsFixed(1)} m',
              ),
              duration: const Duration(seconds: 2),
            ),
          );
        },
      ),
    );
  }

  void _openCalibrationScreen(BuildContext context) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const CalibrationScreen()));
  }
}

class _BboxOverlay extends StatelessWidget {
  final List<Detection> detections;
  final int imageWidth;
  final int imageHeight;
  final BoxFit fit;
  final int? highlightIndex;
  final void Function(int index, Detection det) onTap;

  const _BboxOverlay({
    required this.detections,
    required this.imageWidth,
    required this.imageHeight,
    required this.fit,
    required this.highlightIndex,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (details) => _handleTap(details, context),
      child: CustomPaint(
        painter: BboxPainter(
          detections: detections,
          imageSize: Size(imageWidth.toDouble(), imageHeight.toDouble()),
          fit: fit,
          highlightIndex: highlightIndex,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }

  void _handleTap(TapDownDetails details, BuildContext context) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) {
      return;
    }

    final size = box.size;
    final imageRect = fittedImageRect(
      imageSize: Size(imageWidth.toDouble(), imageHeight.toDouble()),
      outputSize: size,
      fit: fit,
    );
    final pt = details.localPosition;
    for (int i = 0; i < detections.length; i++) {
      final rect = detectionPaintRect(detections[i].bbox, imageRect);
      if (rect.contains(pt)) {
        onTap(i, detections[i]);
        return;
      }
    }
  }
}

class _HudBar extends StatelessWidget {
  final int captureMs;
  final int inferenceMs;
  final int count;
  final int radarBackedCount;

  const _HudBar({
    required this.captureMs,
    required this.inferenceMs,
    required this.count,
    required this.radarBackedCount,
  });

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 18, 12, 10),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.black.withValues(alpha: 0.72), Colors.transparent],
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'capture ${captureMs}ms  |  infer ${inferenceMs}ms  |  $count detections',
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
            const SizedBox(height: 2),
            Text(
              radarBackedCount > 0
                  ? '$radarBackedCount detection(s) currently using radar distance'
                  : 'Tap a box to calibrate vision-only distance estimates',
              style: const TextStyle(color: Colors.white54, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

class _CalibrationButton extends StatelessWidget {
  final VoidCallback onTap;
  const _CalibrationButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Positioned(
      bottom: 20,
      right: 16,
      child: FloatingActionButton.small(
        onPressed: onTap,
        backgroundColor: Colors.blueAccent.withValues(alpha: 0.85),
        tooltip: 'Calibrations',
        child: const Icon(Icons.tune, size: 18),
      ),
    );
  }
}

class _CalibrationSheet extends StatefulWidget {
  final Detection detection;
  final void Function(double distM) onSave;

  const _CalibrationSheet({required this.detection, required this.onSave});

  @override
  State<_CalibrationSheet> createState() => _CalibrationSheetState();
}

class _CalibrationSheetState extends State<_CalibrationSheet> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final insets = MediaQuery.of(context).viewInsets;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + insets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Calibrate: ${widget.detection.label}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Confidence: ${(widget.detection.confidence * 100).toStringAsFixed(1)}%',
            style: const TextStyle(color: Colors.white54, fontSize: 13),
          ),
          const SizedBox(height: 8),
          Text(
            widget.detection.isRadarBacked
                ? 'Radar is currently providing the distance. Calibration improves fallback vision estimates.'
                : 'No radar match for this object right now, so distance will be vision-estimated after calibration.',
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _ctrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            autofocus: true,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              labelText: 'Distance to object (meters)',
              labelStyle: TextStyle(color: Colors.white54),
              suffixText: 'm',
              suffixStyle: TextStyle(color: Colors.white54),
              enabledBorder: OutlineInputBorder(
                borderSide: BorderSide(color: Colors.white24),
              ),
              focusedBorder: OutlineInputBorder(
                borderSide: BorderSide(color: Colors.blueAccent),
              ),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blueAccent,
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                final val = double.tryParse(_ctrl.text.trim());
                if (val != null && val > 0) {
                  widget.onSave(val);
                }
              },
              child: const Text('Save calibration'),
            ),
          ),
        ],
      ),
    );
  }
}

// ---- Scrolling range spectrogram -------------------------------------------
// Y axis = distance gate (near at bottom, far at top).
// X axis = time, scrolling left. Each column is one radar frame.
// Colour = moving energy (thermal: black → blue → cyan → yellow → red).
// ---- Live range profile panel ----------------------------------------------
// One horizontal bar per gate. Bar width = energy (0–100%).
// Gate 0 (nearest) at the top, last gate at the bottom.
// Red = moving energy, blue = static energy, drawn side by side.
class _RangeProfilePanel extends StatelessWidget {
  final RadarData? data;
  const _RangeProfilePanel({required this.data});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF0A0F1E),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      child: data == null
          ? Center(
              child: Text(
                'No radar data',
                style: TextStyle(color: Colors.blueGrey.shade600, fontSize: 12),
              ),
            )
          : CustomPaint(
              painter: _RangeProfilePainter(data: data!),
              child: const SizedBox.expand(),
            ),
    );
  }
}

class _RangeProfilePainter extends CustomPainter {
  final RadarData data;
  const _RangeProfilePainter({required this.data});

  @override
  void paint(Canvas canvas, Size size) {
    const labelW = 36.0;
    const barGap = 1.0;
    final gates = data.gateCount;
    final rowH = size.height / gates;
    final halfH = (rowH - barGap) / 2;
    final maxBarW = size.width - labelW;

    final labelStyle = TextStyle(color: Colors.blueGrey.shade500, fontSize: 9);

    for (int g = 0; g < gates; g++) {
      final movE = data.movingGates[g].clamp(0, 100);
      final staE = data.staticGates[g].clamp(0, 100);
      final distM = (g + 1) * data.gateWidthM;
      final y = g * rowH;

      // Distance label
      final tp = TextPainter(
        text: TextSpan(text: '${distM.toStringAsFixed(1)}m', style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: labelW - 2);
      tp.paint(canvas, Offset(0, y + rowH / 2 - tp.height / 2));

      // Moving bar (top half of row)
      final movW = movE / 100.0 * maxBarW;
      if (movW > 0) {
        final intensity = 0.3 + 0.7 * (movE / 100.0);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(labelW, y, movW, halfH),
            const Radius.circular(2),
          ),
          Paint()..color = Color.lerp(const Color(0xFF4A0000), Colors.redAccent, intensity)!,
        );
      }
      // Track (background for moving)
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(labelW + movW, y, maxBarW - movW, halfH),
          const Radius.circular(2),
        ),
        Paint()..color = const Color(0xFF1A0000),
      );

      // Static bar (bottom half of row)
      final staW = staE / 100.0 * maxBarW;
      final staY = y + halfH + barGap;
      if (staW > 0) {
        final intensity = 0.3 + 0.7 * (staE / 100.0);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(labelW, staY, staW, halfH),
            const Radius.circular(2),
          ),
          Paint()..color = Color.lerp(const Color(0xFF00004A), Colors.blueAccent, intensity)!,
        );
      }
      // Track (background for static)
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(labelW + staW, staY, maxBarW - staW, halfH),
          const Radius.circular(2),
        ),
        Paint()..color = const Color(0xFF00001A),
      );
    }
  }

  @override
  bool shouldRepaint(_RangeProfilePainter old) => old.data != data;
}

class _StateView extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final bool loading;

  const _StateView({
    required this.icon,
    required this.title,
    required this.message,
    this.loading = false,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (loading)
              const CircularProgressIndicator(color: Colors.blueAccent)
            else
              Icon(icon, color: Colors.white70, size: 48),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white54, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}
