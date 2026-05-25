import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/detection_models.dart';
import '../services/esp32_service.dart';
import '../services/yolo_controller.dart';
import '../widgets/bbox_painter.dart';
import '../widgets/depth_heatmap_painter.dart';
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
      backgroundColor: Colors.black,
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
            child: Center(
              child: AspectRatio(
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
                    if (ctrl.latestDepthMap != null)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: DepthView(
                            depthMap: ctrl.latestDepthMap,
                          ),
                        ),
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
