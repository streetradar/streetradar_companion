import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/detection_models.dart';
import '../services/yolo_controller.dart';

class CalibrationScreen extends StatelessWidget {
  const CalibrationScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0F1E),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A0F1E),
        foregroundColor: Colors.white,
        title: const Text('Calibrations'),
        actions: [
          IconButton(
            icon: const Icon(Icons.help_outline, size: 20),
            tooltip: 'How calibration works',
            onPressed: () => _showHelp(context),
          ),
        ],
      ),
      body: Consumer<YoloController>(
        builder: (ctx, ctrl, _) {
          final cals = ctrl.calibrations;
          if (cals.isEmpty) {
            return const _EmptyState();
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: cals.length,
            separatorBuilder: (_, index) => const SizedBox(height: 8),
            itemBuilder: (_, i) => _CalibrationTile(
              entry: cals[i],
              onDelete: () => ctrl.removeCalibration(cals[i].classId),
            ),
          );
        },
      ),
    );
  }

  void _showHelp(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF141B2D),
        title: const Text(
          'How distance estimation works',
          style: TextStyle(color: Colors.white, fontSize: 15),
        ),
        content: const Text(
          'When you tap a bounding box and enter a known distance, the app '
          'stores a reference ratio (distance × box height).\n\n'
          'For future detections of the same class:\n'
          '  estimated distance = reference ratio ÷ box height\n\n'
          'For best results, calibrate at a typical real-world distance '
          '(e.g. 5 m for a person). One calibration per class is stored.',
          style: TextStyle(color: Colors.white70, fontSize: 13, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text(
              'Got it',
              style: TextStyle(color: Colors.blueAccent),
            ),
          ),
        ],
      ),
    );
  }
}

class _CalibrationTile extends StatelessWidget {
  final CalibrationEntry entry;
  final VoidCallback onDelete;

  const _CalibrationTile({required this.entry, required this.onDelete});

  @override
  Widget build(BuildContext context) {
    final color = colorForClass(entry.classId);
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF141B2D),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: color.withValues(alpha: 0.2),
          child: Icon(Icons.label_outline, color: color, size: 18),
        ),
        title: Text(
          entry.className,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Text(
          'Reference ratio: ${entry.referenceRatio.toStringAsFixed(4)}  ·  '
          'Added ${_formatDate(entry.createdAt)}',
          style: const TextStyle(color: Colors.white54, fontSize: 12),
        ),
        trailing: IconButton(
          icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
          onPressed: onDelete,
        ),
      ),
    );
  }

  String _formatDate(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return '${diff.inHours}h ago';
    return '${dt.day}/${dt.month}/${dt.year}';
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: const [
          Icon(Icons.tune, color: Colors.white24, size: 56),
          SizedBox(height: 16),
          Text(
            'No calibrations yet',
            style: TextStyle(color: Colors.white54, fontSize: 16),
          ),
          SizedBox(height: 8),
          Text(
            'Tap any bounding box in the Detect\nscreen and enter a known distance.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white38, fontSize: 13),
          ),
        ],
      ),
    );
  }
}
