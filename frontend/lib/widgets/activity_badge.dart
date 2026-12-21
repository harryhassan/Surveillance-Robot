import 'package:flutter/material.dart';
import '../services/activity_monitor.dart';
import '../services/app_state.dart';
import '../utils/activity_style.dart';

/// Big "current activity" badge: label, how long, and for Staying a bar
/// filling up towards the 5 s alert threshold.
class ActivityBadge extends StatelessWidget {
  final ActivityEntry? current;
  const ActivityBadge({super.key, required this.current});

  @override
  Widget build(BuildContext context) {
    final e = current;
    if (e == null) {
      return _frame(
        context,
        color: Colors.grey,
        icon: Icons.person_off_outlined,
        title: 'No person detected',
        subtitle: 'Waiting for /person_activity',
      );
    }
    final s = ActivityStyle.of(e.label);
    final staying = e.label == 'Staying';
    final limit = ActivityMonitor.stayAlertAfter.inMilliseconds;
    final progress = (e.duration.inMilliseconds / limit).clamp(0.0, 1.0);
    return _frame(
      context,
      color: s.color,
      icon: s.icon,
      title: 'DETECTED: ${e.label.toUpperCase()}',
      subtitle: e.isKnown
          ? 'for ${formatDuration(e.duration)}'
          : 'Not a contract value (Walking / Running / Staying)',
      footer: staying
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const SizedBox(height: 10),
              LinearProgressIndicator(
                value: progress,
                color: s.color,
                backgroundColor: s.color.withValues(alpha: 0.2),
                minHeight: 6,
                borderRadius: BorderRadius.circular(3),
              ),
              const SizedBox(height: 4),
              Text(
                  progress >= 1
                      ? '⚠ Alert raised: robot should be dispatched'
                      : 'Alert at ${ActivityMonitor.stayAlertAfter.inSeconds} s',
                  style: TextStyle(color: s.color, fontSize: 12)),
            ])
          : null,
    );
  }

  Widget _frame(BuildContext context,
          {required Color color,
          required IconData icon,
          required String title,
          required String subtitle,
          Widget? footer}) =>
      AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.15),
          border: Border.all(color: color, width: 2),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, color: color, size: 34),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: TextStyle(
                            color: color,
                            fontWeight: FontWeight.bold,
                            fontSize: 16)),
                    Text(subtitle),
                  ]),
            ),
          ]),
          ?footer,
        ]),
      );
}
