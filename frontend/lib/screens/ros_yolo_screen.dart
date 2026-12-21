import 'package:flutter/material.dart';
import '../config/topics.dart';
import '../services/app_state.dart';
import '../utils/activity_style.dart';
import '../widgets/activity_badge.dart';
import '../widgets/ros_image_view.dart';
import '../widgets/start_process_hint.dart';

/// YOLO tab: annotated detection feed + current activity + recent episodes.
class RosYoloScreen extends StatefulWidget {
  const RosYoloScreen({super.key});
  @override
  State<RosYoloScreen> createState() => _RosYoloScreenState();
}

class _RosYoloScreenState extends State<RosYoloScreen> {
  static bool _showCorner = false;

  @override
  Widget build(BuildContext context) {
    final log = AppState.instance.activity;
    final topic =
        _showCorner ? Topics.yoloCornerAnnotated : Topics.yoloAnnotated;
    return LayoutBuilder(builder: (context, c) {
      final feed = Column(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Wrap(
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.videocam),
                    label: Text('Overhead'),
                  ),
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.switch_video),
                    label: Text('Corner'),
                  ),
                ],
                selected: {_showCorner},
                onSelectionChanged: (s) =>
                    setState(() => _showCorner = s.first),
              ),
              Text(
                topic.name,
                style: TextStyle(
                  fontFamily: 'Consolas',
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: RosImageView(
            key: ValueKey(topic.name),
            topic: topic,
            throttleMs: 150, // ~6 fps max: keeps the WebSocket responsive
            placeholder: StartProcessHint(
              icon: Icons.person_search,
              title: 'No YOLO frames yet',
              topic: topic.name,
              message: "Comes from the YOLO teammate's node (Phase 6). "
                  'To test now, start ROS Bridge and Mock Data.',
              providers: const ['rosbridge', 'yolo', 'mock'],
            ),
          ),
        ),
      ]);
      final panel = ListenableBuilder(
        listenable: log,
        builder: (context, _) => _panel(context, log),
      );
      return c.maxWidth >= 900
          ? Row(children: [
              Expanded(child: feed),
              SizedBox(width: 340, child: panel),
            ])
          : Column(children: [
              Expanded(child: feed),
              SizedBox(height: c.maxHeight * 0.45, child: panel),
            ]);
    });
  }

  Widget _panel(BuildContext context, ActivityLog log) {
    final now = DateTime.now();
    final recent = log.entries.reversed.take(6).toList();
    return ListView(padding: const EdgeInsets.all(12), children: [
      ActivityBadge(current: log.current(now)),
      const SizedBox(height: 8),
      const TargetCard(),
      const SizedBox(height: 16),
      Text('Episodes this session',
          style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 8),
      Row(children: [
        for (final l in kActivityLabels)
          Expanded(child: _count(l, log.counts[l] ?? 0)),
      ]),
      const SizedBox(height: 16),
      Text('Recent', style: Theme.of(context).textTheme.titleSmall),
      if (recent.isEmpty)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text('Nothing yet.'),
        ),
      for (final e in recent)
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(ActivityStyle.of(e.label).icon,
              color: ActivityStyle.of(e.label).color),
          title: Text(e.label),
          subtitle: Text(
              '${formatTime(e.start)} · ${formatDuration(e.duration)}'),
          trailing: e.alerted
              ? const Icon(Icons.warning_amber, color: Colors.redAccent)
              : null,
        ),
    ]);
  }

  Widget _count(String label, int n) {
    final s = ActivityStyle.of(label);
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(children: [
          Icon(s.icon, color: s.color),
          Text('$n',
              style: TextStyle(
                  fontSize: 20, fontWeight: FontWeight.bold, color: s.color)),
          Text(label, style: const TextStyle(fontSize: 12)),
        ]),
      ),
    );
  }
}

/// "Active target details" (App Doc fig. 21): the latest goal the robot was
/// sent to, normally the staying person's position published by YOLO.
class TargetCard extends StatelessWidget {
  const TargetCard({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<DispatchGoal?>(
      valueListenable: AppState.instance.lastGoal,
      builder: (context, g, _) {
        final muted = TextStyle(color: Theme.of(context).colorScheme.outline);
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              Icon(Icons.my_location,
                  color: g == null ? Colors.grey : Colors.redAccent),
              const SizedBox(width: 10),
              Expanded(
                child: g == null
                    ? Text('No target yet. A goal appears here when a person '
                        'stays 5 s and the robot is dispatched.', style: muted)
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Current target',
                              style: Theme.of(context).textTheme.titleSmall),
                          Text('Robot sent to x ${g.x.toStringAsFixed(2)} m, '
                              'y ${g.y.toStringAsFixed(2)} m'),
                          Text('at ${formatTime(g.time)}', style: muted),
                        ],
                      ),
              ),
            ]),
          ),
        );
      },
    );
  }
}
