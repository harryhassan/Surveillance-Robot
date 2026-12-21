import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/app_state.dart';
import '../utils/activity_style.dart';
import '../widgets/start_process_hint.dart';

/// Activity Log tab: every activity episode this session, newest first,
/// with per-class counters, a filter and CSV export (for the report).
class RosActivityLogScreen extends StatefulWidget {
  const RosActivityLogScreen({super.key});
  @override
  State<RosActivityLogScreen> createState() => _RosActivityLogScreenState();
}

class _RosActivityLogScreenState extends State<RosActivityLogScreen> {
  final log = AppState.instance.activity;
  String? _filter; // null = all

  String _csv() {
    final b = StringBuffer('label,start,end,duration_s,messages,alert\n');
    for (final e in log.entries) {
      b.writeln('${e.label},${e.start.toIso8601String()},'
          '${e.end.toIso8601String()},'
          '${(e.duration.inMilliseconds / 1000).toStringAsFixed(1)},'
          '${e.messages},${e.alerted ? 1 : 0}');
    }
    return b.toString();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: log,
      builder: (context, _) {
        final now = DateTime.now();
        final current = log.current(now);
        final labels = {...kActivityLabels, ...log.counts.keys};
        final items = log.entries.reversed
            .where((e) => _filter == null || e.label == _filter)
            .toList();
        return Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: Row(children: [
              for (final l in labels)
                Expanded(child: _counter(l, log.counts[l] ?? 0)),
              Expanded(
                child: _counterBox(Icons.warning_amber, Colors.redAccent,
                    '${log.entries.where((e) => e.alerted).length}', 'Alerts'),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(children: [
              // Expanded so the chips wrap on narrow windows.
              Expanded(
                  child: Wrap(spacing: 8, runSpacing: 4, children: [
                ChoiceChip(
                  label: const Text('All'),
                  selected: _filter == null,
                  onSelected: (_) => setState(() => _filter = null),
                ),
                for (final l in labels)
                  ChoiceChip(
                    avatar: Icon(ActivityStyle.of(l).icon,
                        size: 16, color: ActivityStyle.of(l).color),
                    label: Text(l),
                    selected: _filter == l,
                    onSelected: (_) => setState(() => _filter = l),
                  ),
              ])),
              Text('${log.totalMessages} messages',
                  style: Theme.of(context).textTheme.bodySmall),
              IconButton(
                tooltip: 'Copy as CSV',
                onPressed: log.entries.isEmpty
                    ? null
                    : () {
                        Clipboard.setData(ClipboardData(text: _csv()));
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text('Activity log copied as CSV')));
                      },
                icon: const Icon(Icons.table_view),
              ),
              IconButton(
                tooltip: 'Clear',
                onPressed: log.entries.isEmpty ? null : log.clear,
                icon: const Icon(Icons.delete_sweep),
              ),
            ]),
          ),
          const Divider(height: 1),
          Expanded(
            child: items.isEmpty
                ? const StartProcessHint(
                    icon: Icons.list_alt,
                    title: 'No activity yet',
                    topic: '/person_activity',
                    message: "Activity comes from the YOLO teammate's node. "
                        'To test now, start ROS Bridge and Mock Data.',
                    providers: ['rosbridge', 'yolo', 'mock'],
                    onDark: false,
                  )
                : ListView.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) =>
                        _row(items[i], live: identical(items[i], current)),
                  ),
          ),
        ]);
      },
    );
  }

  Widget _row(ActivityEntry e, {required bool live}) {
    final s = ActivityStyle.of(e.label);
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: s.color.withValues(alpha: 0.2),
        child: Icon(s.icon, color: s.color),
      ),
      title: Row(children: [
        Text(e.label,
            style: TextStyle(color: s.color, fontWeight: FontWeight.w600)),
        if (live) ...[
          const SizedBox(width: 8),
          const _LiveDot(),
        ],
        if (!e.isKnown) ...[
          const SizedBox(width: 8),
          const Tooltip(
            message: 'Not a value from INTERFACES.md',
            child: Icon(Icons.report_problem, size: 16, color: Colors.grey),
          ),
        ],
      ]),
      subtitle: Text('${formatTime(e.start)} → ${formatTime(e.end)}'
          '   ·   ${e.messages} msgs'),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(formatDuration(e.duration),
            style: const TextStyle(
                fontFeatures: [FontFeature.tabularFigures()])),
        if (e.alerted) ...[
          const SizedBox(width: 10),
          const Tooltip(
            message: 'Staying ≥ 5 s: alert raised',
            child: Icon(Icons.warning_amber, color: Colors.redAccent),
          ),
        ],
      ]),
    );
  }

  Widget _counter(String label, int n) {
    final s = ActivityStyle.of(label);
    return _counterBox(s.icon, s.color, '$n', label);
  }

  Widget _counterBox(IconData icon, Color color, String value, String label) =>
      Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, color: color),
            const SizedBox(width: 8),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(value,
                  style: TextStyle(
                      fontSize: 20, fontWeight: FontWeight.bold, color: color)),
              Text(label, style: const TextStyle(fontSize: 12)),
            ]),
          ]),
        ),
      );
}

class _LiveDot extends StatelessWidget {
  const _LiveDot();
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: Colors.green.withValues(alpha: 0.2),
          borderRadius: BorderRadius.circular(6),
        ),
        child: const Text('LIVE',
            style: TextStyle(fontSize: 10, color: Colors.green)),
      );
}
