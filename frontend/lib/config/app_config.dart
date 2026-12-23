import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// User-editable settings, saved on disk with shared_preferences.
/// Defaults match the Phase 1 setup (see Phase 1 README).
class AppConfig extends ChangeNotifier {
  AppConfig._();
  static final AppConfig instance = AppConfig._();

  static const defaults = <String, String>{
    _kUrl: 'ws://localhost:9090',
    _kPiSensorUrl: 'ws://10.227.101.108:8765',
    _kDistro: 'Ubuntu-24.04',
    _kUser: 'harry',
    _kWorkspace: '/home/harry/surveillance_ros_ws',
    _kMap: '/home/harry/maps/sim_world.yaml',
    _kDomain: '30',
    _kGazebo: 'surveillance_sim surveillance_world.launch.py bridge_clock:=true robot:=true',
    _kMappingMode: 'auto',
    _kOutputMapPrefix: '/home/harry/maps/auto_map',
    _kAutoExplore: 'true',
    _kApi: 'http://localhost:8000/api',
    _kUpload: 'true',
    _kAi: 'http://localhost:5050',
    _kRemoteBridge: 'http://localhost:5055',
    _kPilEnabled: 'true',
    _kPilWsUrl: 'ws://10.227.101.108:8766',
  };

  static const _kUrl = 'rosbridge_url';
  static const _kPiSensorUrl = 'pi_sensor_ws_url';
  static const _kDistro = 'wsl_distro';
  static const _kUser = 'linux_user';
  static const _kWorkspace = 'ros_workspace';
  static const _kMap = 'map_yaml';
  static const _kDomain = 'ros_domain_id';
  static const _kGazebo = 'gazebo_launch';
  static const _kMappingMode = 'mapping_mode';
  static const _kOutputMapPrefix = 'output_map_prefix';
  static const _kAutoExplore = 'auto_explore_first_run';
  static const _kApi = 'api_url';
  static const _kUpload = 'upload_live_activity';
  static const _kAi = 'ai_url';
  static const _kRemoteBridge = 'remote_bridge_url';
  static const _kPilEnabled = 'pil_enabled';
  static const _kPilWsUrl = 'pil_ws_url';

  final Map<String, String> _values = Map.of(defaults);

  String get rosbridgeUrl => _values[_kUrl]!;
  String get piSensorWsUrl => _values[_kPiSensorUrl]!.trim();
  String get wslDistro => _values[_kDistro]!;
  String get linuxUser => _values[_kUser]!;
  String get workspace => _values[_kWorkspace]!;
  String get mapYaml => _values[_kMap]!;
  /// Gazebo launch spec (`<package> <launch_file> [args]` or a `turtlebot3_gazebo` launch file).
  String get gazeboLaunch => _values[_kGazebo]!;
  int get rosDomainId => int.tryParse(_values[_kDomain]!) ?? 30;
  String get mappingMode => _values[_kMappingMode]!;
  String get outputMapPrefix => _values[_kOutputMapPrefix]!;
  bool get autoExploreFirstRun => _values[_kAutoExplore] != 'false';

  /// Analytics API base URL (FastAPI, Step 12), without a trailing slash.
  String get apiUrl => _values[_kApi]!.replaceFirst(RegExp(r'/+$'), '');

  /// Send finished /person_activity episodes to the database.
  bool get uploadLiveActivity => _values[_kUpload] != 'false';

  /// AI Commander server (Step 13), without a trailing slash.
  String get aiUrl => _values[_kAi]!.replaceFirst(RegExp(r'/+$'), '');

  /// Remote control bridge API (port 5055) for parallel mobile & web clients.
  String get remoteBridgeUrl =>
      _values[_kRemoteBridge]!.replaceFirst(RegExp(r'/+$'), '');

  /// Run path planning/smoothing on Raspberry Pi 3 over WebSocket (PIL).
  bool get pilEnabled => _values[_kPilEnabled] == 'true';

  /// WebSocket URL for Raspberry Pi 3 PIL server (e.g. ws://192.168.1.50:8766).
  String get pilWsUrl => _values[_kPilWsUrl]!.trim();

  /// Host/IP of the configured Raspberry Pi (from PIL or DHT11 URL).
  String get piHost {
    for (final raw in [pilWsUrl, piSensorWsUrl]) {
      final h = Uri.tryParse(raw)?.host ?? '';
      if (h.isNotEmpty) return h;
    }
    return '';
  }

  /// Configures BOTH DHT11 (:8765) and Path Planning PIL (:8766) from a single Pi IP.
  Future<void> applyPiIp(String rawIp, {bool enabled = true}) async {
    var host = rawIp.trim();
    host = host.replaceFirst(RegExp(r'^[a-zA-Z]+://'), '');
    host = host.split('/').first.split(':').first.trim();
    if (host.isEmpty) return;
    await save(
      rosbridgeUrl: rosbridgeUrl,
      wslDistro: wslDistro,
      linuxUser: linuxUser,
      workspace: workspace,
      mapYaml: mapYaml,
      rosDomainId: rosDomainId,
      gazeboLaunch: gazeboLaunch,
      apiUrl: apiUrl,
      uploadLiveActivity: uploadLiveActivity,
      aiUrl: aiUrl,
      remoteBridgeUrl: remoteBridgeUrl,
      piSensorWsUrl: 'ws://$host:8765',
      pilEnabled: enabled,
      pilWsUrl: 'ws://$host:8766',
      mappingMode: mappingMode,
      outputMapPrefix: outputMapPrefix,
      autoExploreFirstRun: autoExploreFirstRun,
    );
  }

  /// Switches path planning between Raspberry Pi (PIL) and laptop local A*
  /// while preserving the DHT11 stream and Pi host URL.
  Future<void> setPlannerMode({required bool usePi, String? piIp}) async {
    var host = (piIp ?? '').trim();
    if (host.isEmpty) {
      host = piHost;
    } else {
      host = host.replaceFirst(RegExp(r'^[a-zA-Z]+://'), '');
      host = host.split('/').first.split(':').first.trim();
    }
    final nextDht = piSensorWsUrl.isNotEmpty
        ? piSensorWsUrl
        : (host.isNotEmpty ? 'ws://$host:8765' : '');
    final nextPilUrl = host.isNotEmpty ? 'ws://$host:8766' : pilWsUrl;
    await save(
      rosbridgeUrl: rosbridgeUrl,
      wslDistro: wslDistro,
      linuxUser: linuxUser,
      workspace: workspace,
      mapYaml: mapYaml,
      rosDomainId: rosDomainId,
      gazeboLaunch: gazeboLaunch,
      apiUrl: apiUrl,
      uploadLiveActivity: uploadLiveActivity,
      aiUrl: aiUrl,
      remoteBridgeUrl: remoteBridgeUrl,
      piSensorWsUrl: nextDht,
      pilEnabled: usePi,
      pilWsUrl: nextPilUrl,
      mappingMode: mappingMode,
      outputMapPrefix: outputMapPrefix,
      autoExploreFirstRun: autoExploreFirstRun,
    );
  }

  /// Switches path planning back to laptop local A* while keeping optional DHT11 disabled.
  Future<void> disconnectPi({bool keepDht11 = false}) async {
    await save(
      rosbridgeUrl: rosbridgeUrl,
      wslDistro: wslDistro,
      linuxUser: linuxUser,
      workspace: workspace,
      mapYaml: mapYaml,
      rosDomainId: rosDomainId,
      gazeboLaunch: gazeboLaunch,
      apiUrl: apiUrl,
      uploadLiveActivity: uploadLiveActivity,
      aiUrl: aiUrl,
      remoteBridgeUrl: remoteBridgeUrl,
      piSensorWsUrl: keepDht11 ? piSensorWsUrl : '',
      pilEnabled: false,
      pilWsUrl: '',
      mappingMode: mappingMode,
      outputMapPrefix: outputMapPrefix,
      autoExploreFirstRun: autoExploreFirstRun,
    );
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    for (final k in defaults.keys) {
      final v = prefs.getString(k);
      if (v != null && v.isNotEmpty) _values[k] = v;
    }
    // Migrate the previous bundled launch default to the robot + clock world
    // needed by the AMCL/SLAM orchestrator. Preserve any custom user command.
    const legacyGazebo = 'surveillance_sim turtlebot3_sim_world.launch.py';
    if (prefs.getString(_kGazebo) == legacyGazebo) {
      _values[_kGazebo] = defaults[_kGazebo]!;
      await prefs.setString(_kGazebo, _values[_kGazebo]!);
    }
    // On Web, auto-point default/localhost URLs to the host serving the page so
    // any laptop or phone on the same Wi-Fi connects over WebSockets immediately.
    if (kIsWeb) {
      final host = Uri.base.host;
      if (host.isNotEmpty && host != '0.0.0.0') {
        void rewriteLocalhost(String key, String scheme, String portPath) {
          final parsed = Uri.tryParse(_values[key]!);
          if (parsed == null ||
              parsed.host == 'localhost' ||
              parsed.host == '127.0.0.1') {
            _values[key] = '$scheme://$host:$portPath';
          }
        }

        rewriteLocalhost(_kUrl, 'ws', '9090');
        rewriteLocalhost(_kApi, 'http', '8000/api');
        rewriteLocalhost(_kAi, 'http', '5050');
        rewriteLocalhost(_kRemoteBridge, 'http', '5055');
      }
    }
    notifyListeners();
  }

  Future<void> save({
    required String rosbridgeUrl,
    required String wslDistro,
    required String linuxUser,
    required String workspace,
    required String mapYaml,
    required int rosDomainId,
    required String gazeboLaunch,
    String? apiUrl,
    bool? uploadLiveActivity,
    String? aiUrl,
    String? remoteBridgeUrl,
    String? piSensorWsUrl,
    bool? pilEnabled,
    String? pilWsUrl,
    String? mappingMode,
    String? outputMapPrefix,
    bool? autoExploreFirstRun,
  }) async {
    _values
      ..[_kUrl] = rosbridgeUrl.trim()
      ..[_kDistro] = wslDistro.trim()
      ..[_kUser] = linuxUser.trim()
      ..[_kWorkspace] = workspace.trim()
      ..[_kMap] = mapYaml.trim()
      ..[_kDomain] = '$rosDomainId'
      ..[_kGazebo] = gazeboLaunch.trim();
    if (apiUrl != null) _values[_kApi] = apiUrl.trim();
    if (uploadLiveActivity != null) _values[_kUpload] = '$uploadLiveActivity';
    if (aiUrl != null) _values[_kAi] = aiUrl.trim();
    if (remoteBridgeUrl != null) _values[_kRemoteBridge] = remoteBridgeUrl.trim();
    if (piSensorWsUrl != null) _values[_kPiSensorUrl] = piSensorWsUrl.trim();
    if (pilEnabled != null) _values[_kPilEnabled] = '$pilEnabled';
    if (pilWsUrl != null) _values[_kPilWsUrl] = pilWsUrl.trim();
    if (mappingMode != null) _values[_kMappingMode] = mappingMode;
    if (outputMapPrefix != null) _values[_kOutputMapPrefix] = outputMapPrefix.trim();
    if (autoExploreFirstRun != null) _values[_kAutoExplore] = '$autoExploreFirstRun';
    final prefs = await SharedPreferences.getInstance();
    for (final e in _values.entries) {
      await prefs.setString(e.key, e.value);
    }
    notifyListeners();
  }

  /// Sets rosbridge, Analytics API, AI Commander, and Remote Bridge URLs from a
  /// single host/IP (e.g. `192.168.1.12` for Wi-Fi or `localhost` for USB `adb reverse`).
  Future<void> applyHost(String rawHost) async {
    var host = rawHost.trim();
    host = host.replaceFirst(RegExp(r'^[a-zA-Z]+://'), '');
    host = host.split('/').first.split(':').first.trim();
    if (host.isEmpty) return;
    await save(
      rosbridgeUrl: 'ws://$host:9090',
      wslDistro: wslDistro,
      linuxUser: linuxUser,
      workspace: workspace,
      mapYaml: mapYaml,
      rosDomainId: rosDomainId,
      gazeboLaunch: gazeboLaunch,
      apiUrl: 'http://$host:8000/api',
      uploadLiveActivity: uploadLiveActivity,
      aiUrl: 'http://$host:5050',
      remoteBridgeUrl: 'http://$host:5055',
      piSensorWsUrl: piSensorWsUrl,
      pilEnabled: pilEnabled,
      pilWsUrl: pilWsUrl,
      mappingMode: mappingMode,
      outputMapPrefix: outputMapPrefix,
      autoExploreFirstRun: autoExploreFirstRun,
    );
  }

  Future<void> resetToDefaults() async {
    _values
      ..clear()
      ..addAll(defaults);
    final prefs = await SharedPreferences.getInstance();
    for (final k in defaults.keys) {
      await prefs.remove(k);
    }
    notifyListeners();
  }

  /// Returns an error message, or null if [url] is a usable WebSocket URL.
  static String? validateWsUrl(String url) {
    final u = Uri.tryParse(url.trim());
    if (u == null || !(u.scheme == 'ws' || u.scheme == 'wss')) {
      return 'Must start with ws:// or wss://';
    }
    if (u.host.isEmpty) return 'Missing host (e.g. localhost)';
    return null;
  }

  /// Returns an error message, or null if [url] is a usable HTTP URL.
  static String? validateHttpUrl(String url) {
    final u = Uri.tryParse(url.trim());
    if (u == null || !(u.scheme == 'http' || u.scheme == 'https')) {
      return 'Must start with http:// or https://';
    }
    if (u.host.isEmpty) return 'Missing host (e.g. localhost)';
    return null;
  }
}
