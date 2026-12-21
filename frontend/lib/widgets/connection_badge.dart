import 'package:flutter/material.dart';
import '../services/rosbridge_service.dart';

/// Dot + label showing the rosbridge connection state.
class ConnectionBadge extends StatelessWidget {
  const ConnectionBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final ros = RosBridgeService.instance;
    return ValueListenableBuilder<RosStatus>(
      valueListenable: ros.status,
      builder: (_, s, _) {
        final (color, label) = switch (s) {
          RosStatus.connected => (Colors.green, 'ROS connected'),
          RosStatus.connecting => (Colors.amber, 'Connecting…'),
          RosStatus.disconnected => (Colors.red, 'Disconnected'),
        };
        return Tooltip(
          message: s == RosStatus.connected
              ? ros.url
              : '${ros.url}\n${ros.lastError ?? 'retrying every 2 s'}',
          child: Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Row(children: [
              Icon(Icons.circle, size: 12, color: color),
              const SizedBox(width: 6),
              Text(label),
            ]),
          ),
        );
      },
    );
  }
}
