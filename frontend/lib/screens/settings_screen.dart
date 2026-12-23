import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../config/app_config.dart';
import '../services/rosbridge_service.dart';
import '../services/dht11_service.dart';
import '../services/pi_discovery_service.dart';
import '../services/wsl_service.dart';
import '../widgets/connection_badge.dart';

/// Edit rosbridge URL and WSL details. Saving reconnects rosbridge.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _form = GlobalKey<FormState>();
  final cfg = AppConfig.instance;
  late final _url = TextEditingController(text: cfg.rosbridgeUrl);
  late final _distro = TextEditingController(text: cfg.wslDistro);
  late final _user = TextEditingController(text: cfg.linuxUser);
  late final _ws = TextEditingController(text: cfg.workspace);
  late final _map = TextEditingController(text: cfg.mapYaml);
  late final _domain = TextEditingController(text: '${cfg.rosDomainId}');
  late final _gazebo = TextEditingController(text: cfg.gazeboLaunch);
  late final _api = TextEditingController(text: cfg.apiUrl);
  late final _ai = TextEditingController(text: cfg.aiUrl);
  late final _remoteBridge = TextEditingController(text: cfg.remoteBridgeUrl);
  late final _quickHost = TextEditingController(
      text: Uri.tryParse(cfg.rosbridgeUrl)?.host ?? 'localhost');
  late final _piSensor = TextEditingController(text: cfg.piSensorWsUrl);
  late final _pilWsUrl = TextEditingController(text: cfg.pilWsUrl);
  late final _quickPiIp = TextEditingController(
      text: cfg.piHost.isNotEmpty ? cfg.piHost : '10.227.101.108');
  late final _outputMap = TextEditingController(text: cfg.outputMapPrefix);
  late bool _pilEnabled = cfg.pilEnabled;
  late String _mappingMode = cfg.mappingMode;
  late bool _autoExplore = cfg.autoExploreFirstRun;
  late bool _upload = cfg.uploadLiveActivity;
  bool _saving = false;
  bool _findingPi = false;
  bool _testingPi = false;
  ({bool dht11, bool pil})? _piHealth;

  @override
  void initState() {
    super.initState();
    WslService.instance.refreshHostIps();
  }

  @override
  void dispose() {
    for (final c in [_url, _distro, _user, _ws, _map, _domain, _gazebo, _api, _ai, _remoteBridge, _quickHost, _piSensor, _pilWsUrl, _quickPiIp, _outputMap]) {
      c.dispose();
    }
    super.dispose();
  }

  void _fill() {
    _url.text = cfg.rosbridgeUrl;
    _distro.text = cfg.wslDistro;
    _user.text = cfg.linuxUser;
    _ws.text = cfg.workspace;
    _map.text = cfg.mapYaml;
    _domain.text = '${cfg.rosDomainId}';
    _gazebo.text = cfg.gazeboLaunch;
    _api.text = cfg.apiUrl;
    _ai.text = cfg.aiUrl;
    _remoteBridge.text = cfg.remoteBridgeUrl;
    _quickHost.text = Uri.tryParse(cfg.rosbridgeUrl)?.host ?? 'localhost';
    _piSensor.text = cfg.piSensorWsUrl;
    _pilWsUrl.text = cfg.pilWsUrl;
    _quickPiIp.text = cfg.piHost;
    _pilEnabled = cfg.pilEnabled;
    _outputMap.text = cfg.outputMapPrefix;
    _mappingMode = cfg.mappingMode;
    _autoExplore = cfg.autoExploreFirstRun;
    _upload = cfg.uploadLiveActivity;
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final urlChanged = _url.text.trim() != cfg.rosbridgeUrl;
    final piSensorChanged = _piSensor.text.trim() != cfg.piSensorWsUrl;
    await cfg.save(
      rosbridgeUrl: _url.text,
      wslDistro: _distro.text,
      linuxUser: _user.text,
      workspace: _ws.text,
      mapYaml: _map.text,
      rosDomainId: int.parse(_domain.text.trim()),
      gazeboLaunch: _gazebo.text,
      apiUrl: _api.text,
      uploadLiveActivity: _upload,
      aiUrl: _ai.text,
      remoteBridgeUrl: _remoteBridge.text,
      piSensorWsUrl: _piSensor.text,
      pilEnabled: _pilEnabled,
      pilWsUrl: _pilWsUrl.text,
      mappingMode: _mappingMode,
      outputMapPrefix: _outputMap.text,
      autoExploreFirstRun: _autoExplore,
    );
    if (urlChanged) RosBridgeService.instance.reconnect();
    if (piSensorChanged) Dht11Service.instance.configure(cfg.piSensorWsUrl);
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(urlChanged
            ? 'Saved. Reconnecting to ${cfg.rosbridgeUrl}…'
            : 'Saved.')));
  }

  Future<void> _applyQuickHost(String host) async {
    final trimmed = host.trim();
    if (trimmed.isEmpty) return;
    await cfg.applyHost(trimmed);
    if (!mounted) return;
    setState(_fill);
    RosBridgeService.instance.reconnect();
    WslService.instance.refreshExternal();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Connected to $trimmed (ports 9090/8000/5050/5055).')),
    );
  }

  Future<void> _reset() async {
    final urlBefore = cfg.rosbridgeUrl;
    final piSensorBefore = cfg.piSensorWsUrl;
    await cfg.resetToDefaults();
    if (mounted) setState(_fill);
    if (cfg.rosbridgeUrl != urlBefore) RosBridgeService.instance.reconnect();
    if (cfg.piSensorWsUrl != piSensorBefore) {
      Dht11Service.instance.configure(cfg.piSensorWsUrl);
    }
  }

  Future<void> _connectPi() async {
    final ip = _quickPiIp.text.trim();
    if (ip.isEmpty) return;
    await cfg.applyPiIp(ip, enabled: true);
    if (!mounted) return;
    setState(_fill);
    Dht11Service.instance.configure(cfg.piSensorWsUrl);
    await WslService.instance.switchPlannerMode(usePi: true, piIp: cfg.piHost);
    await _testPi();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Connected Raspberry Pi ${cfg.piHost} (DHT11 :8765 + Path Planner :8766).'),
      ),
    );
  }

  Future<void> _disconnectPi() async {
    await cfg.disconnectPi();
    if (!mounted) return;
    setState(() {
      _fill();
      _piHealth = null;
    });
    Dht11Service.instance.configure('');
    await WslService.instance.applyPiConfigRemote(
      piIp: '',
      enabled: false,
      dhtEnabled: false,
      restart: false,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Switched path planning back to laptop local A*.')),
    );
  }

  Future<void> _testPi() async {
    final ip = _quickPiIp.text.trim();
    if (ip.isEmpty) return;
    setState(() => _testingPi = true);
    try {
      final res = await WslService.instance.checkPiHealth(ip);
      if (mounted) setState(() => _piHealth = res);
    } finally {
      if (mounted) setState(() => _testingPi = false);
    }
  }

  Future<void> _findPi() async {
    setState(() => _findingPi = true);
    try {
      final result = await PiDiscoveryService.findPi();
      if (!mounted) return;
      if (result.ip == null) {
        final searched = result.subnets.isEmpty
            ? 'No active private IPv4 subnet was found.'
            : 'No Pi with MAC prefix b8-27-eb found on ${result.subnets.join(', ')}.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$searched You can enter the address manually.')),
        );
        return;
      }
      _quickPiIp.text = result.ip!;
      _piSensor.text = 'ws://${result.ip}:8765';
      _pilWsUrl.text = 'ws://${result.ip}:8766';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Found Pi at ${result.ip}. Tap Connect Pi to enable DHT11 + Path Planning.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Pi discovery failed: $error')),
      );
    } finally {
      if (mounted) setState(() => _findingPi = false);
    }
  }

  String? _required(String? v) =>
      (v == null || v.trim().isEmpty) ? 'Required' : null;

  Widget _field(TextEditingController c, String label,
          {String? hint, String? Function(String?)? validator}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: TextFormField(
          controller: c,
          decoration: InputDecoration(
              labelText: label, hintText: hint, border: const OutlineInputBorder()),
          validator: validator ?? _required,
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          title: const Text('Settings'), actions: const [ConnectionBadge()]),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Card(
                      margin: const EdgeInsets.only(bottom: 18),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text('Connect Phone / Browser to Laptop (Parallel Mode)',
                                style: Theme.of(context).textTheme.titleMedium),
                            const SizedBox(height: 6),
                            const Text(
                              'Use the same Wi-Fi network (enter laptop IP) or USB with scripts/connect_android.ps1 (localhost). From any browser (Brave, Chrome, etc.) on the same Wi-Fi, open http://<laptop-ip>:5055/. Updates rosbridge, Database API, AI Commander, and Web & Mobile Bridge together.',
                            ),
                            ValueListenableBuilder<List<({String name, String ip})>>(
                              valueListenable: WslService.instance.hostIps,
                              builder: (context, ips, _) {
                                if (ips.isEmpty) return const SizedBox.shrink();
                                return Padding(
                                  padding: const EdgeInsets.only(top: 10),
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      const Text('Detected:', style: TextStyle(fontSize: 12)),
                                      for (final entry in ips)
                                        ActionChip(
                                          avatar: const Icon(Icons.lan, size: 16),
                                          label: Text('${entry.name}: ${entry.ip}'),
                                          onPressed: () {
                                            setState(() => _quickHost.text = entry.ip);
                                            Clipboard.setData(
                                              ClipboardData(text: 'http://${entry.ip}:5055/'),
                                            );
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  'Selected ${entry.ip} & copied Web URL http://${entry.ip}:5055/',
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                      IconButton(
                                        tooltip: 'Refresh laptop IPs',
                                        onPressed: WslService.instance.refreshHostIps,
                                        icon: const Icon(Icons.refresh, size: 18),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                            const SizedBox(height: 10),
                            TextFormField(
                              controller: _quickHost,
                              decoration: const InputDecoration(
                                labelText: 'Laptop IP / Host',
                                hintText: '192.168.1.12 or localhost',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Wrap(spacing: 8, runSpacing: 8, children: [
                              FilledButton.icon(
                                onPressed: () => _applyQuickHost(_quickHost.text),
                                icon: const Icon(Icons.wifi),
                                label: const Text('Connect Wi-Fi'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () => _applyQuickHost('localhost'),
                                icon: const Icon(Icons.usb),
                                label: const Text('Use USB (localhost)'),
                              ),
                            ]),
                          ],
                        ),
                      ),
                    ),
                    Card(
                      margin: const EdgeInsets.only(bottom: 18),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text('Connect Raspberry Pi (DHT11 + Path Planning)',
                                style: Theme.of(context).textTheme.titleMedium),
                            const SizedBox(height: 6),
                            const Text(
                              'Enter one Raspberry Pi IP to enable BOTH live DHT11 readings (:8765) and Pi-only A* + spline path planning (:8766) across Desktop, Android APK, and Web.',
                            ),
                            const SizedBox(height: 10),
                            TextFormField(
                              controller: _quickPiIp,
                              decoration: const InputDecoration(
                                labelText: 'Raspberry Pi IP',
                                hintText: '10.227.101.108',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Wrap(spacing: 8, runSpacing: 8, children: [
                              FilledButton.icon(
                                onPressed: _connectPi,
                                icon: const Icon(Icons.memory),
                                label: const Text('Connect Pi'),
                              ),
                              OutlinedButton.icon(
                                onPressed: _disconnectPi,
                                icon: const Icon(Icons.laptop),
                                label: const Text('Use Laptop Only'),
                              ),
                              OutlinedButton.icon(
                                onPressed: _testingPi ? null : _testPi,
                                icon: _testingPi
                                    ? const SizedBox.square(
                                        dimension: 16,
                                        child: CircularProgressIndicator(strokeWidth: 2),
                                      )
                                    : const Icon(Icons.network_check),
                                label: const Text('Test Pi'),
                              ),
                              if (WslService.isLocal)
                                OutlinedButton.icon(
                                  onPressed: _findingPi ? null : _findPi,
                                  icon: _findingPi
                                      ? const SizedBox.square(
                                          dimension: 16,
                                          child: CircularProgressIndicator(strokeWidth: 2),
                                        )
                                      : const Icon(Icons.wifi_find),
                                  label: Text(_findingPi ? 'Finding…' : 'Find Pi'),
                                ),
                            ]),
                            if (_piHealth != null) ...[
                              const SizedBox(height: 10),
                              Wrap(spacing: 8, runSpacing: 6, children: [
                                Chip(
                                  avatar: Icon(
                                    _piHealth!.dht11 ? Icons.check_circle : Icons.error,
                                    size: 16,
                                    color: _piHealth!.dht11 ? Colors.green : Colors.red,
                                  ),
                                  label: Text('DHT11 (:8765) ${_piHealth!.dht11 ? 'Online' : 'Offline'}'),
                                ),
                                Chip(
                                  avatar: Icon(
                                    _piHealth!.pil ? Icons.check_circle : Icons.error,
                                    size: 16,
                                    color: _piHealth!.pil ? Colors.green : Colors.red,
                                  ),
                                  label: Text('Path Planner (:8766) ${_piHealth!.pil ? 'Online' : 'Offline'}'),
                                ),
                              ]),
                            ],
                          ],
                        ),
                      ),
                    ),
                    Text('rosbridge',
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 10),
                    _field(_url, 'WebSocket URL',
                        hint: 'ws://localhost:9090',
                        validator: (v) => AppConfig.validateWsUrl(v ?? '')),
                    const SizedBox(height: 8),
                    Text('Raspberry Pi sensor (direct WebSocket, Method A)',
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 10),
                    _field(
                      _piSensor,
                      'Pi sensor WebSocket URL',
                      hint: 'ws://192.168.96.108:8765 (blank disables)',
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) return null;
                        return AppConfig.validateWsUrl(v);
                      },
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: _findingPi ? null : _findPi,
                        icon: _findingPi
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.wifi_find),
                        label: Text(_findingPi ? 'Searching hotspot…' : 'Find Pi on this network'),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.only(bottom: 14),
                      child: Text(
                        'Searches active private IPv4 subnets for a Raspberry Pi with MAC prefix b8-27-eb. Discovery fills this field; tap Save to connect. You can also type an address manually. This connection is separate from rosbridge.'),
                    ),
                    Text('Raspberry Pi Path Planner (PIL over WebSocket)',
                        style: Theme.of(context).textTheme.titleMedium),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Offload A* + spline planning to Raspberry Pi'),
                      subtitle: const Text(
                          'Runs tracker_bot/pi_worker/main.py --ws-listen over Wi-Fi WebSocket (falls back to laptop A* if Pi is unreachable).'),
                      value: _pilEnabled,
                      onChanged: (v) => setState(() => _pilEnabled = v),
                    ),
                    _field(
                      _pilWsUrl,
                      'Pi PIL WebSocket URL',
                      hint: 'ws://192.168.1.50:8766 (blank uses local A*)',
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) return null;
                        return AppConfig.validateWsUrl(v);
                      },
                    ),
                    const SizedBox(height: 8),
                    Text('WSL / ROS (used by the Launcher, Step 4)',
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 10),
                    _field(_distro, 'WSL distro', hint: 'Ubuntu-24.04'),
                    _field(_user, 'Linux user', hint: 'harry'),
                    _field(_ws, 'ROS workspace', hint: '/home/harry/surveillance_ros_ws'),
                    _field(_gazebo, 'Gazebo launch (pkg launch_file [args])',
                        hint: 'surveillance_sim surveillance_world.launch.py bridge_clock:=true'),
                    _field(_map, 'Existing map YAML', hint: '/home/harry/maps/sim_world.yaml'),
                    DropdownButtonFormField<String>(
                      initialValue: _mappingMode,
                      decoration: const InputDecoration(labelText: 'AMCL / SLAM mode', border: OutlineInputBorder()),
                      items: const [
                        DropdownMenuItem(value: 'auto', child: Text('Auto: localize if valid map exists; otherwise map')),
                        DropdownMenuItem(value: 'localize_existing', child: Text('Localize with existing map')),
                        DropdownMenuItem(value: 'create_map', child: Text('Create a new map with SLAM')),
                      ],
                      onChanged: (v) { if (v != null) setState(() => _mappingMode = v); },
                    ),
                    const SizedBox(height: 12),
                    _field(_outputMap, 'New map output prefix', hint: '/home/harry/maps/auto_map'),
                    const Padding(
                      padding: EdgeInsets.only(bottom: 12),
                      child: Text('These settings configure the single AMCL / SLAM Auto Map process. Auto uses the existing map when valid; if it is missing or invalid and automatic exploration is enabled, the robot maps and saves to this output prefix, then switches to AMCL.'),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Explore automatically when no valid map exists'),
                      value: _autoExplore,
                      onChanged: (v) => setState(() => _autoExplore = v),
                    ),
                    _field(_domain, 'ROS_DOMAIN_ID', hint: '30',
                        validator: (v) {
                      final n = int.tryParse(v?.trim() ?? '');
                      return (n == null || n < 0 || n > 232)
                          ? '0–232'
                          : null;
                    }),
                    const SizedBox(height: 8),
                    Text('Database (Analytics API, Step 12)',
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 10),
                    _field(_api, 'API base URL',
                        hint: 'http://localhost:8000/api',
                        validator: (v) => AppConfig.validateHttpUrl(v ?? '')),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Save live activity to the database'),
                      subtitle: const Text(
                          'Each finished /person_activity episode is sent to '
                          'the API (queued while it is offline).'),
                      value: _upload,
                      onChanged: (v) => setState(() => _upload = v),
                    ),
                    const SizedBox(height: 8),
                    Text('AI Commander (Step 13)',
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 10),
                    _field(_ai, 'AI server URL',
                        hint: 'http://localhost:5050',
                        validator: (v) => AppConfig.validateHttpUrl(v ?? '')),
                    _field(_remoteBridge, 'Web & Mobile Bridge URL',
                        hint: 'http://localhost:5055',
                        validator: (v) => AppConfig.validateHttpUrl(v ?? '')),
                    const SizedBox(height: 8),
                    Row(children: [
                      FilledButton.icon(
                        onPressed: _saving ? null : _save,
                        icon: const Icon(Icons.save),
                        label: const Text('Save'),
                      ),
                      const SizedBox(width: 12),
                      OutlinedButton(
                          onPressed: _saving ? null : _reset,
                          child: const Text('Reset to defaults')),
                    ]),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
