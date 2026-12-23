import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../config/app_config.dart';
import '../config/ros_processes.dart';
import '../services/rosbridge_service.dart';
import '../services/dht11_service.dart';
import '../services/map_data.dart';
import '../services/topic_monitor.dart';
import '../services/wsl_service.dart';
import '../utils/activity_style.dart';
import '../utils/proc_state_style.dart';

/// Status tab: health of every app topic (rate, last message, publisher,
/// contract check), launcher processes and the rosbridge connection.
class RosStatusScreen extends StatefulWidget {
  const RosStatusScreen({super.key});
  @override
  State<RosStatusScreen> createState() => _RosStatusScreenState();
}

class _RosStatusScreenState extends State<RosStatusScreen> {
  // Created per visit: subscriptions exist only while this tab is open.
  final mon = TopicMonitor();

  @override
  void initState() {
    super.initState();
    mon.start();
    MapData.instance.attach();
    WslService.instance.refreshHostIps();
  }

  @override
  void dispose() {
    MapData.instance.detach();
    mon.dispose();
    super.dispose();
  }

  static (Color, String) healthStyle(TopicHealth h) => switch (h) {
        TopicHealth.live => (Colors.green, 'live'),
        TopicHealth.stale => (Colors.orange, 'stopped'),
        TopicHealth.idle => (Colors.blueGrey, 'idle'),
        TopicHealth.latched => (Colors.green, 'latched'),
        TopicHealth.never => (Colors.grey, 'never seen'),
      };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: mon,
      builder: (context, _) => LayoutBuilder(builder: (context, c) {
        final topics = _topicsCard(context);
        final side = Column(children: [
          _connectionCard(context),
          const SizedBox(height: 12),
          _processesCard(context),
        ]);
        return ListView(padding: const EdgeInsets.all(12), children: [
          _summary(context),
          const SizedBox(height: 12),
          _networkAccessCard(context),
          const SizedBox(height: 12),
          _dhtSensorCard(context),
          const SizedBox(height: 12),
          _piPlannerCard(context),
          const SizedBox(height: 12),
          if (c.maxWidth >= 1200)
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: topics),
              const SizedBox(width: 12),
              SizedBox(width: 340, child: side),
            ])
          else ...[
            topics,
            const SizedBox(height: 12),
            side,
          ],
          const SizedBox(height: 12),
          _otherTopicsCard(context),
        ]);
      }),
    );
  }

  Widget _networkAccessCard(BuildContext context) {
    final wsl = WslService.instance;
    return ValueListenableBuilder<List<({String name, String ip})>>(
      valueListenable: wsl.hostIps,
      builder: (context, ips, _) {
        void copyUrl(String label, String url) {
          Clipboard.setData(ClipboardData(text: url));
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Copied $label: $url')),
          );
        }

        final primary = ips.isNotEmpty ? ips.first.ip : null;
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const Icon(Icons.lan),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Laptop Network & Parallel Access',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh detected laptop IPs',
                    onPressed: wsl.refreshHostIps,
                    icon: const Icon(Icons.refresh, size: 20),
                  ),
                ]),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.laptop, size: 16),
                      label: const Text('This Laptop (Brave) · http://localhost:5055/'),
                      onPressed: () => copyUrl('Local Web Dashboard', 'http://localhost:5055/'),
                    ),
                    for (final entry in ips)
                      ActionChip(
                        avatar: const Icon(Icons.copy, size: 16),
                        label: Text('${entry.name}: ${entry.ip}'),
                        onPressed: () => copyUrl(entry.name, entry.ip),
                      ),
                  ],
                ),
                if (primary != null) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final (label, url) in [
                        ('Same Wi-Fi Web', 'http://$primary:5055/'),
                        ('ROSBridge WS', 'ws://$primary:9090'),
                        ('Database API', 'http://$primary:8000/api'),
                        ('AI Commander', 'http://$primary:5050'),
                      ])
                        ActionChip(
                          avatar: const Icon(Icons.link, size: 16),
                          label: Text('$label · $url'),
                          onPressed: () => copyUrl(label, url),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  'If the Wi-Fi IP times out on WSL2 mirrored networking, run .\\scripts\\enable_lan_firewall.ps1 once in Administrator PowerShell.',
                  style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.outline),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _piPlannerCard(BuildContext context) {
    final map = MapData.instance;
    final cfg = AppConfig.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([map, cfg]),
      builder: (context, _) {
        final (color, label) = !map.plannerInfoReceived
            ? (
                Colors.grey,
                'Configured: ${cfg.pilEnabled ? 'Pi (PIL)' : 'Local A*'} (planner stopped)',
              )
            : map.isRunningOnPi
                ? (Colors.green, 'Running on Raspberry Pi (PIL)')
                : map.isPiFallback
                    ? (Colors.orange, 'Pi offline · Laptop fallback')
                    : (Colors.teal, 'Running on Laptop Local A*');
        final selectedPi = map.plannerInfoReceived ? map.pilEnabled : cfg.pilEnabled;
        final elapsed = map.lastPlanElapsedSec == null
            ? '—'
            : '${map.lastPlanElapsedSec!.toStringAsFixed(2)} s';
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.memory),
                      const SizedBox(width: 8),
                      Text(
                        'Raspberry Pi Path Planner (PIL)',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ]),
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.circle, size: 12, color: color),
                      const SizedBox(width: 6),
                      Text(label, style: TextStyle(color: color)),
                    ]),
                    SegmentedButton<bool>(
                      style: const ButtonStyle(
                        visualDensity: VisualDensity.compact,
                      ),
                      segments: const [
                        ButtonSegment<bool>(value: true, label: Text('Pi')),
                        ButtonSegment<bool>(value: false, label: Text('Local')),
                      ],
                      selected: {selectedPi},
                      onSelectionChanged: (sel) {
                        if (sel.isEmpty) return;
                        WslService.instance.switchPlannerMode(usePi: sel.first);
                      },
                    ),
                  ],
                ),
                if (map.piPlannerUrl.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    map.piPlannerUrl,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.outline,
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Wrap(spacing: 28, runSpacing: 8, children: [
                  _sensorValue('Last plan time', elapsed),
                  _sensorValue('Waypoints', '${map.lastPlanWaypoints}'),
                  _sensorValue('Trajectory pts', '${map.lastPlanTrajectoryPts}'),
                ]),
                if (map.lastPlanError.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      map.lastPlanError,
                      style: const TextStyle(fontSize: 12, color: Colors.orange),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _dhtSensorCard(BuildContext context) {
    final sensor = Dht11Service.instance;
    return ListenableBuilder(
      listenable: sensor,
      builder: (context, _) {
        final reading = sensor.latest;
        final configured = sensor.url?.isNotEmpty ?? false;
        final stale = sensor.isStale;
        final (color, label) = switch (sensor.status) {
          DhtConnectionStatus.disabled => (Colors.grey, 'Not configured'),
          DhtConnectionStatus.connecting => (Colors.amber, 'Connecting…'),
          DhtConnectionStatus.connected when stale => (Colors.orange, 'No fresh reading'),
          DhtConnectionStatus.connected when reading == null => (Colors.amber, 'Waiting for first reading'),
          DhtConnectionStatus.connected => (Colors.green, 'Live'),
          DhtConnectionStatus.disconnected => (Colors.red, 'Disconnected · retrying'),
        };
        final lastSeen = reading == null
            ? 'No reading received'
            : 'Last reading ${_age(DateTime.now().difference(reading.receivedAt))} ago';
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Icon(Icons.thermostat),
                const SizedBox(width: 8),
                Expanded(child: Text('Raspberry Pi DHT11',
                    style: Theme.of(context).textTheme.titleMedium)),
                Icon(Icons.circle, size: 12, color: color),
                const SizedBox(width: 6),
                Text(label, style: TextStyle(color: color)),
              ]),
              if (configured) ...[
                const SizedBox(height: 4),
                Text(sensor.url!, style: TextStyle(
                    fontSize: 12, color: Theme.of(context).colorScheme.outline)),
              ] else
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text('Set the Pi WebSocket URL in Settings to enable this stream.'),
                ),
              const SizedBox(height: 14),
              Wrap(spacing: 40, runSpacing: 12, children: [
                _sensorValue('Temperature', reading == null || stale
                    ? '-- °C'
                    : '${reading.temperatureC.toStringAsFixed(1)} °C'),
                _sensorValue('Humidity', reading == null || stale
                    ? '-- %'
                    : '${reading.humidityPercent.toStringAsFixed(1)} %'),
              ]),
              const SizedBox(height: 8),
              Text(lastSeen, style: TextStyle(
                fontSize: 12,
                color: stale || sensor.status == DhtConnectionStatus.disconnected
                    ? Colors.orange
                    : Theme.of(context).colorScheme.outline,
              )),
              if (sensor.lastError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(sensor.lastError!, style: const TextStyle(
                      fontSize: 12, color: Colors.orange)),
                ),
            ]),
          ),
        );
      },
    );
  }

  Widget _sensorValue(String label, String value) => SizedBox(
        width: 180,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(fontSize: 12)),
          Text(value, style: const TextStyle(
              fontSize: 25, fontWeight: FontWeight.w600)),
        ]),
      );

  static String _age(Duration age) =>
      age.inSeconds < 1 ? 'less than 1 s' : '${age.inSeconds} s';

  // ---------------------------------------------------------------- summary

  Widget _summary(BuildContext context) {
    final total = mon.topics.length;
    Widget chip(IconData i, Color c, String text) => Chip(
          avatar: Icon(i, color: c, size: 18),
          label: Text(text),
        );
    return Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          chip(Icons.check_circle, Colors.green,
              '${mon.liveCount} / $total live'),
          if (mon.staleCount > 0)
            chip(Icons.error, Colors.orange,
                '${mon.staleCount} stream${mon.staleCount == 1 ? '' : 's'} stopped'),
          if (mon.issueCount > 0)
            chip(Icons.report, Colors.red,
                '${mon.issueCount} contract problem${mon.issueCount == 1 ? '' : 's'}'),
          Text(
            mon.graphError != null
                ? 'ROS graph: ${mon.graphError}'
                : mon.graphUpdated == null
                    ? 'ROS graph: checking…'
                    : 'ROS graph checked ${formatTime(mon.graphUpdated!)}',
            style: TextStyle(
                color: mon.graphError != null
                    ? Colors.orange
                    : Theme.of(context).colorScheme.outline),
          ),
          IconButton(
            tooltip: 'Check the ROS graph now',
            onPressed: mon.refreshGraph,
            icon: const Icon(Icons.refresh),
          ),
        ]);
  }

  // ----------------------------------------------------------------- topics

  Widget _topicsCard(BuildContext context) {
    final outline = Theme.of(context).colorScheme.outline;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text('Topics (INTERFACES.md)',
                style: Theme.of(context).textTheme.titleSmall),
          ),
          for (final t in mon.topics) ...[
            const Divider(height: 1),
            _topicRow(t, outline),
          ],
        ]),
      ),
    );
  }

  Widget _topicRow(StatusTopic t, Color outline) {
    final name = t.topic.name;
    final h = mon.health(t);
    final (color, label) = healthStyle(h);
    final issue = mon.issue(t);
    final pubs = mon.publishers[name] ?? const <String>[];
    final age = mon.age(name);
    final rate = h == TopicHealth.live
        ? (t.heavy ? 'sampled' : '${_fmtHz(mon.hz(name))} Hz')
        : '—';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Tooltip(
              message: label, child: Icon(Icons.circle, size: 12, color: color)),
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 5,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name,
                style: const TextStyle(
                    fontFamily: 'Consolas', fontWeight: FontWeight.w600)),
            Text(t.topic.type,
                style: TextStyle(fontSize: 12, color: outline)),
            if (issue != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(issue,
                    style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
              ),
          ]),
        ),
        Expanded(
          flex: 3,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t.owner),
            Wrap(spacing: 4, runSpacing: 2, children: [
              for (final p in pubs) _publisherChip(p),
              if (pubs.isEmpty && mon.graphTypes != null)
                Text('no publisher',
                    style: TextStyle(fontSize: 12, color: outline)),
            ]),
          ]),
        ),
        SizedBox(
          width: 150,
          child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(label, style: TextStyle(color: color)),
            Text(
              '$rate · ${age == null ? 'never' : '${_fmtAge(age)} ago'}',
              style: TextStyle(
                  fontSize: 12,
                  color: outline,
                  fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _publisherChip(String node) {
    final mock = TopicMonitor.isMock(node);
    final app = node.contains('rosbridge');
    final color = mock
        ? Colors.purple
        : app
            ? Colors.teal
            : Colors.blueGrey;
    return Tooltip(
      message: mock
          ? 'Fake data from mock_ros.py'
          : app
              ? 'Published by this app (through rosbridge)'
              : 'ROS node',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.2),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          mock ? 'MOCK' : app ? 'app' : node,
          style: TextStyle(fontSize: 11, color: color, fontFamily: 'Consolas'),
        ),
      ),
    );
  }

  static String _fmtHz(double hz) =>
      hz >= 10 ? hz.toStringAsFixed(0) : hz.toStringAsFixed(1);

  static String _fmtAge(Duration d) => d.inSeconds < 1
      ? '<1 s'
      : d.inSeconds < 60
          ? '${d.inSeconds} s'
          : d.inMinutes < 60
              ? '${d.inMinutes} min'
              : '${d.inHours} h';

  // ------------------------------------------------------------ side cards

  Widget _connectionCard(BuildContext context) {
    final ros = RosBridgeService.instance;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: ValueListenableBuilder<RosStatus>(
          valueListenable: ros.status,
          builder: (context, s, _) {
            final (color, label) = switch (s) {
              RosStatus.connected => (Colors.green, 'Connected'),
              RosStatus.connecting => (Colors.amber, 'Connecting…'),
              RosStatus.disconnected => (Colors.red, 'Disconnected'),
            };
            return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('rosbridge',
                      style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 8),
                  Row(children: [
                    Icon(Icons.circle, size: 12, color: color),
                    const SizedBox(width: 8),
                    Text(label),
                  ]),
                  const SizedBox(height: 4),
                  Text(ros.url,
                      style: const TextStyle(fontFamily: 'Consolas', fontSize: 12)),
                  if (s != RosStatus.connected && ros.lastError != null)
                    Text(ros.lastError!,
                        style:
                            const TextStyle(color: Colors.orange, fontSize: 12)),
                  if (mon.graphTypes != null)
                    Text('${mon.graphTypes!.length} topics in the ROS graph',
                        style: const TextStyle(fontSize: 12)),
                ]);
          },
        ),
      ),
    );
  }

  Widget _processesCard(BuildContext context) {
    final wsl = WslService.instance;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Launcher processes',
              style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          if (!WslService.isSupported)
            const Text('Windows desktop build only.')
          else
            for (final RosProcessDef d in wsl.processes.where((d) => d.showInUi))
              ValueListenableBuilder<ProcState>(
                valueListenable: wsl.state(d.key),
                builder: (_, st, _) {
                  final (color, label) = procStateStyle(st);
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(children: [
                      Icon(Icons.circle, size: 10, color: color),
                      const SizedBox(width: 8),
                      Expanded(child: Text(d.label)),
                      Text(label,
                          style: TextStyle(fontSize: 12, color: color)),
                    ]),
                  );
                },
              ),
        ]),
      ),
    );
  }

  Widget _otherTopicsCard(BuildContext context) {
    final others = mon.otherTopics();
    return Card(
      child: ExpansionTile(
        title: Text('Other topics in the ROS graph (${others.length})'),
        subtitle: const Text(
            'Not in the contract. A misspelt topic from a teammate shows up here.'),
        children: [
          if (mon.graphTypes == null)
            const ListTile(title: Text('Waiting for rosapi…'))
          else if (others.isEmpty)
            const ListTile(title: Text('None.'))
          else
            for (final e in others)
              ListTile(
                dense: true,
                title: Text(e.key,
                    style: const TextStyle(fontFamily: 'Consolas')),
                subtitle: Text(e.value),
              ),
        ],
      ),
    );
  }
}
