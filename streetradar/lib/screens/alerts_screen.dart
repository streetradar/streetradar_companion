import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/radar_data.dart';
import '../services/alert_controller.dart';

class AlertsScreen extends StatefulWidget {
  const AlertsScreen({super.key});

  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends State<AlertsScreen> {
  AlertSeverity? _filter;

  @override
  Widget build(BuildContext context) {
    final svc = context.watch<AlertController>();
    final alerts = _filter == null
        ? svc.alerts
        : svc.alerts.where((a) => a.severity == _filter).toList();

    final critical = svc.alerts
        .where((a) => a.severity == AlertSeverity.critical)
        .length;
    final warnings = svc.alerts
        .where((a) => a.severity == AlertSeverity.warning)
        .length;
    final info = svc.alerts
        .where((a) => a.severity == AlertSeverity.info)
        .length;

    return Scaffold(
      backgroundColor: Colors.grey.shade50,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  Text(
                    'Alert History',
                    style: TextStyle(
                      color: Colors.grey.shade900,
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const Spacer(),
                  if (svc.alerts.isNotEmpty)
                    TextButton.icon(
                      onPressed: () => setState(() => _filter = null),
                      icon: Icon(Icons.filter_list, color: Colors.grey.shade600, size: 16),
                      label: Text(
                        _filter == null ? 'Filter' : 'Clear',
                        style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                      ),
                      style: TextButton.styleFrom(
                        minimumSize: Size.zero,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  _StatBadge(
                    label: 'Critical',
                    count: critical,
                    color: Colors.red,
                    selected: _filter == AlertSeverity.critical,
                    onTap: () => setState(
                      () => _filter = _filter == AlertSeverity.critical
                          ? null
                          : AlertSeverity.critical,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _StatBadge(
                    label: 'Warnings',
                    count: warnings,
                    color: Colors.orange,
                    selected: _filter == AlertSeverity.warning,
                    onTap: () => setState(
                      () => _filter = _filter == AlertSeverity.warning
                          ? null
                          : AlertSeverity.warning,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _StatBadge(
                    label: 'Info',
                    count: info,
                    color: Colors.blue,
                    selected: _filter == AlertSeverity.info,
                    onTap: () => setState(
                      () => _filter = _filter == AlertSeverity.info
                          ? null
                          : AlertSeverity.info,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: alerts.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.check_circle_outline,
                            color: Colors.green.withValues(alpha: 0.6),
                            size: 48,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            svc.alerts.isEmpty
                                ? 'No alerts yet'
                                : 'No alerts match this filter',
                            style: TextStyle(
                              color: Colors.grey.shade500,
                              fontSize: 14,
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      itemCount: alerts.length,
                      itemBuilder: (ctx, i) => _AlertRow(alert: alerts[i]),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---- Stat badge (tappable filter) ------------------------------------------
class _StatBadge extends StatelessWidget {
  final String label;
  final int count;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  const _StatBadge({
    required this.label,
    required this.count,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: selected ? color.withValues(alpha: 0.1) : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? color.withValues(alpha: 0.6) : Colors.grey.shade200,
            ),
          ),
          child: Column(
            children: [
              Text(
                '$count',
                style: TextStyle(
                  color: color,
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                label,
                style: TextStyle(color: Colors.grey.shade500, fontSize: 10),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---- Individual alert row --------------------------------------------------
class _AlertRow extends StatelessWidget {
  final AlertEvent alert;
  const _AlertRow({required this.alert});

  Color get _color => switch (alert.severity) {
    AlertSeverity.critical => Colors.red,
    AlertSeverity.warning => Colors.orange,
    AlertSeverity.info => Colors.blue,
  };

  IconData get _icon => switch (alert.severity) {
    AlertSeverity.critical => Icons.warning_rounded,
    AlertSeverity.warning => Icons.notification_important_rounded,
    AlertSeverity.info => Icons.info_outline_rounded,
  };

  String _time(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inSeconds < 60) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border(
          left: BorderSide(color: _color, width: 3),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: _color.withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: Icon(_icon, color: _color, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      alert.title,
                      style: TextStyle(
                        color: Colors.grey.shade900,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      _time(alert.timestamp),
                      style: TextStyle(color: Colors.grey.shade400, fontSize: 11),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  alert.subtitle,
                  style: TextStyle(color: Colors.grey.shade500, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
