import 'package:flutter/material.dart';

/// Colours and icons for activity labels, shared by YOLO and Activity tabs.
class ActivityStyle {
  final Color color;
  final IconData icon;
  const ActivityStyle(this.color, this.icon);

  static ActivityStyle of(String label) => switch (label) {
        'Walking' => const ActivityStyle(Color(0xFF4CAF50), Icons.directions_walk),
        'Running' => const ActivityStyle(Color(0xFFFF9800), Icons.directions_run),
        'Staying' => const ActivityStyle(Color(0xFFF44336), Icons.accessibility_new),
        _ => const ActivityStyle(Color(0xFF9E9E9E), Icons.help_outline),
      };
}

String formatTime(DateTime t) =>
    '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';

String formatDuration(Duration d) => d.inMinutes >= 1
    ? '${d.inMinutes}m ${_two(d.inSeconds % 60)}s'
    : '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s';

String _two(int n) => n.toString().padLeft(2, '0');
