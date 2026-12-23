import 'package:flutter/material.dart';
import '../config/app_config.dart';
import '../services/dht11_service.dart';
import '../services/map_data.dart';
import '../services/pi_discovery_service.dart';
import '../services/wsl_service.dart';

/// Dedicated Raspberry Pi tab (next to Drive):
/// 1. Active Path Planner status + instant Pi (PIL) <-> Laptop Local A* override
/// 2. Live DHT11 temperature & humidity readings
/// 3. One-click Pi connection, discovery, and TCP port diagnostics
class RosPiScreen extends StatefulWidget {
  const RosPiScreen({super.key});

  @override
  State<RosPiScreen> createState() => _RosPiScreenState();
}

class _RosPiScreenState extends State<RosPiScreen> {
  final _cfg = AppConfig.instance;
  final _map = MapData.instance;
  final _dht = Dht11Service.instance;
  final _wsl = WslService.instance;

  late final TextEditingController _ipCtrl = TextEditingController(
    text: _cfg.piHost.isNotEmpty ? _cfg.piHost : '10.227.101.108',
  );

  bool _switching = false;
  bool _restarting = false;
  bool _testing = false;
  bool _finding = false;
  ({bool dht11, bool pil})? _health;

  @override
  void initState() {
    super.initState();
    _map.attach();
    _cfg.addListener(_syncIpFromConfig);
  }

  @override
  void dispose() {
    _cfg.removeListener(_syncIpFromConfig);
    _map.detach();
    _ipCtrl.dispose();
    super.dispose();
  }

  void _syncIpFromConfig() {
    if (!mounted) return;
    final host = _cfg.piHost;
    if (host.isNotEmpty && _ipCtrl.text.trim().isEmpty) {
      _ipCtrl.text = host;
    }
  }

  Future<void> _switchMode(bool usePi) async {
    if (_switching) return;
    setState(() => _switching = true);
    try {
      final ip = _ipCtrl.text.trim();
      final sentLive = await _wsl.switchPlannerMode(
        usePi: usePi,
        piIp: ip.isNotEmpty ? ip : null,
      );
      if (!mounted) return;
      final label = usePi ? 'Raspberry Pi (PIL)' : 'Laptop Local A*';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            sentLive
                ? 'Switched path planner live to $label.'
                : 'Saved $label for the next planner start (ROS not connected).',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  Future<void> _restartNavStack() async {
    if (_restarting) return;
    setState(() => _restarting = true);
    try {
      final ip = _ipCtrl.text.trim();
      await _wsl.switchPlannerMode(
        usePi: _cfg.pilEnabled,
        piIp: ip.isNotEmpty ? ip : null,
        restartAutoMap: true,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Restarted AMCL / SLAM Auto Map in ${_cfg.pilEnabled ? 'Pi (PIL)' : 'Local A*'} mode.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _restarting = false);
    }
  }

  Future<void> _connectPi() async {
    final ip = _ipCtrl.text.trim();
    if (ip.isEmpty) return;
    setState(() => _switching = true);
    try {
      await _cfg.applyPiIp(ip, enabled: true);
      _dht.configure(_cfg.piSensorWsUrl);
      final sentLive = await _wsl.switchPlannerMode(
        usePi: true,
        piIp: _cfg.piHost,
      );
      await _testPi();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            sentLive
                ? 'Connected Pi ${_cfg.piHost} (DHT11 :8765 + live Path Planner :8766).'
                : 'Connected Pi ${_cfg.piHost} (DHT11 :8765 + saved Path Planner :8766).',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  Future<void> _disconnectAll() async {
    setState(() => _switching = true);
    try {
      await _cfg.disconnectPi();
      _dht.configure('');
      _map.sendPlannerMode(usePi: false);
      await _wsl.applyPiConfigRemote(
        piIp: '',
        enabled: false,
        dhtEnabled: false,
        restart: false,
      );
      if (!mounted) return;
      setState(() => _health = null);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Disconnected Pi. Path planning switched to Laptop Local A*.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  Future<void> _testPi() async {
    final ip = _ipCtrl.text.trim();
    if (ip.isEmpty) return;
    setState(() => _testing = true);
    try {
      final res = await _wsl.checkPiHealth(ip);
      if (mounted) setState(() => _health = res);
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _findPi() async {
    setState(() => _finding = true);
    try {
      final result = await PiDiscoveryService.findPi();
      if (!mounted) return;
      if (result.ip == null) {
        final searched = result.subnets.isEmpty
            ? 'No active private IPv4 subnet was found.'
            : 'No Pi with MAC prefix b8-27-eb found on ${result.subnets.join(', ')}.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$searched You can enter the IP manually.')),
        );
        return;
      }
      _ipCtrl.text = result.ip!;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Found Pi at ${result.ip}. Tap Connect Pi to enable both services.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Pi discovery failed: $e')),
      );
    } finally {
      if (mounted) setState(() => _finding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_map, _dht, _cfg]),
      builder: (context, _) {
        return ListView(
          padding: const EdgeInsets.all(14),
          children: [
            _plannerHeroCard(context),
            const SizedBox(height: 12),
            _dhtCard(context),
            const SizedBox(height: 12),
            _connectionCard(context),
          ],
        );
      },
    );
  }

  Widget _plannerHeroCard(BuildContext context) {
    final theme = Theme.of(context);
    final configuredPi = _cfg.pilEnabled;
    final (color, icon, statusTitle, statusSub) = !_map.plannerInfoReceived
        ? (
            Colors.grey,
            Icons.hourglass_empty,
            'Planner Node Stopped · Configured: ${configuredPi ? 'Pi (PIL)' : 'Laptop Local A*'}',
            'Start AMCL / SLAM Auto Map from Launcher to see live planner telemetry.',
          )
        : _map.isRunningOnPi
            ? (
                Colors.green,
                Icons.memory,
                'Running on Raspberry Pi (PIL · WebSocket)',
                _map.piPlannerUrl.isNotEmpty
                    ? _map.piPlannerUrl
                    : 'Offloading A* + spline planning to Raspberry Pi',
              )
            : _map.isPiFallback
                ? (
                    Colors.orange,
                    Icons.warning_amber,
                    'Pi Offline — Laptop Local Fallback',
                    _map.lastPlanError.isNotEmpty
                        ? _map.lastPlanError
                        : 'Falling back to laptop local A* until the Pi comes online.',
                  )
                : (
                    Colors.teal,
                    Icons.laptop,
                    'Running on Laptop (Local A*)',
                    'A* planning is running locally inside WSL2.',
                  );

    final selectedPi = _map.plannerInfoReceived ? _map.pilEnabled : configuredPi;
    final elapsed = _map.lastPlanElapsedSec == null
        ? '—'
        : '${_map.lastPlanElapsedSec!.toStringAsFixed(2)} s';
    final cacheLabel = _map.isRunningOnPi
        ? (_map.lastPlanMapSent ? 'Uploaded' : 'Cached on Pi')
        : 'Local';
    final engineLabel = _map.plannerInfoReceived ? _map.plannerEngine : '—';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: color.withValues(alpha: 0.45)),
              ),
              child: Row(
                children: [
                  Icon(icon, color: color, size: 26),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          statusTitle,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: color,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          statusSub,
                          style: TextStyle(
                            fontSize: 12,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.circle, size: 12, color: color),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Active Planner Override',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment<bool>(
                      value: true,
                      icon: Icon(Icons.memory),
                      label: Text('Raspberry Pi (PIL)'),
                    ),
                    ButtonSegment<bool>(
                      value: false,
                      icon: Icon(Icons.laptop),
                      label: Text('Laptop Local A*'),
                    ),
                  ],
                  selected: {selectedPi},
                  onSelectionChanged: _switching
                      ? null
                      : (sel) {
                          if (sel.isNotEmpty) _switchMode(sel.first);
                        },
                ),
                if (WslService.isEnabled)
                  OutlinedButton.icon(
                    onPressed: _restarting ? null : _restartNavStack,
                    icon: _restarting
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.restart_alt),
                    label: const Text('Restart Nav Stack'),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 24,
              runSpacing: 12,
              children: [
                _metric('Active Engine', engineLabel),
                _metric('Last plan time', elapsed),
                _metric('Waypoints', '${_map.lastPlanWaypoints}'),
                _metric('Trajectory pts', '${_map.lastPlanTrajectoryPts}'),
                _metric('Map cache', cacheLabel),
                _metric(
                  'Pi URL',
                  _map.piPlannerUrl.isNotEmpty
                      ? _map.piPlannerUrl
                      : (_cfg.pilWsUrl.isNotEmpty ? _cfg.pilWsUrl : '—'),
                  small: true,
                ),
              ],
            ),
            if (_map.lastPlanError.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                _map.lastPlanError,
                style: const TextStyle(fontSize: 12, color: Colors.orange),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _dhtCard(BuildContext context) {
    final reading = _dht.latest;
    final configured = _dht.url?.isNotEmpty ?? false;
    final stale = _dht.isStale;
    final (color, label) = switch (_dht.status) {
      DhtConnectionStatus.disabled => (Colors.grey, 'Not configured'),
      DhtConnectionStatus.connecting => (Colors.amber, 'Connecting…'),
      DhtConnectionStatus.connected when stale => (Colors.orange, 'No fresh reading'),
      DhtConnectionStatus.connected when reading == null => (
          Colors.amber,
          'Waiting for first reading',
        ),
      DhtConnectionStatus.connected => (Colors.green, 'Live'),
      DhtConnectionStatus.disconnected => (Colors.red, 'Disconnected · retrying'),
    };
    final lastSeen = reading == null
        ? 'No reading received'
        : 'Last reading ${_age(DateTime.now().difference(reading.receivedAt))} ago';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.thermostat),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Raspberry Pi DHT11 Environment',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Icon(Icons.circle, size: 12, color: color),
                const SizedBox(width: 6),
                Text(label, style: TextStyle(color: color)),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: configured
                      ? () => _dht.connect()
                      : () {
                          final ip = _ipCtrl.text.trim();
                          if (ip.isNotEmpty) _dht.configure('ws://$ip:8765');
                        },
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Reconnect'),
                ),
              ],
            ),
            if (configured) ...[
              const SizedBox(height: 4),
              Text(
                _dht.url!,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
            ] else
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  'Enter your Raspberry Pi IP below and tap Connect Pi to enable live readings.',
                ),
              ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 40,
              runSpacing: 12,
              children: [
                _metric(
                  'Temperature',
                  reading == null || stale
                      ? '-- °C'
                      : '${reading.temperatureC.toStringAsFixed(1)} °C',
                  large: true,
                ),
                _metric(
                  'Humidity',
                  reading == null || stale
                      ? '-- %'
                      : '${reading.humidityPercent.toStringAsFixed(1)} %',
                  large: true,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              lastSeen,
              style: TextStyle(
                fontSize: 12,
                color: stale || _dht.status == DhtConnectionStatus.disconnected
                    ? Colors.orange
                    : Theme.of(context).colorScheme.outline,
              ),
            ),
            if (_dht.lastError != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  _dht.lastError!,
                  style: const TextStyle(fontSize: 12, color: Colors.orange),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _connectionCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Raspberry Pi Connection & Diagnostics',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            const Text(
              'One IP connects both DHT11 (:8765) and Path Planning PIL (:8766) across Desktop, Android APK, and Browser.',
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: TextField(
                controller: _ipCtrl,
                decoration: const InputDecoration(
                  labelText: 'Raspberry Pi IP',
                  hintText: '10.227.101.108',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _switching ? null : _connectPi,
                  icon: const Icon(Icons.memory),
                  label: const Text('Connect Pi'),
                ),
                OutlinedButton.icon(
                  onPressed: _testing ? null : _testPi,
                  icon: _testing
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.network_check),
                  label: const Text('Test Pi'),
                ),
                if (WslService.isLocal)
                  OutlinedButton.icon(
                    onPressed: _finding ? null : _findPi,
                    icon: _finding
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.wifi_find),
                    label: Text(_finding ? 'Finding…' : 'Find Pi'),
                  ),
                OutlinedButton.icon(
                  onPressed: _switching ? null : _disconnectAll,
                  icon: const Icon(Icons.link_off),
                  label: const Text('Disconnect All'),
                ),
              ],
            ),
            if (_health != null) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  Chip(
                    avatar: Icon(
                      _health!.dht11 ? Icons.check_circle : Icons.error,
                      size: 16,
                      color: _health!.dht11 ? Colors.green : Colors.red,
                    ),
                    label: Text(
                      'DHT11 (:8765) ${_health!.dht11 ? 'Online' : 'Offline'}',
                    ),
                  ),
                  Chip(
                    avatar: Icon(
                      _health!.pil ? Icons.check_circle : Icons.error,
                      size: 16,
                      color: _health!.pil ? Colors.green : Colors.red,
                    ),
                    label: Text(
                      'Path Planner (:8766) ${_health!.pil ? 'Online' : 'Offline'}',
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _metric(
    String label,
    String value, {
    bool large = false,
    bool small = false,
  }) =>
      SizedBox(
        width: small ? 240 : 165,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontSize: 12)),
            Text(
              value,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: large
                    ? 26
                    : small
                        ? 13
                        : 20,
                fontWeight: FontWeight.w600,
                fontFamily: small ? 'Consolas' : null,
              ),
            ),
          ],
        ),
      );

  static String _age(Duration age) =>
      age.inSeconds < 1 ? 'less than 1 s' : '${age.inSeconds} s';
}
