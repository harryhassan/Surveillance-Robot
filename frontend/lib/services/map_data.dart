import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import '../config/topics.dart';
import '../utils/map_math.dart';
import '../utils/ros_math.dart';
import 'rosbridge_service.dart';

class RobotPose {
  final double x, y, yaw;
  const RobotPose(this.x, this.y, this.yaw);
}

class GoalMarker {
  final double x, y;
  final double? yaw; // null = no heading requested
  final DateTime time;
  const GoalMarker(this.x, this.y, this.yaw, this.time);
}

typedef WorldPath = List<(double, double)>;

/// Everything the Map tab draws. Subscribed while a Map tab is open
/// ([attach]/[detach]); the last values stay cached so re-opening the tab
/// shows them immediately.
class MapData extends ChangeNotifier {
  MapData({RosBridgeService? ros}) : _rosOverride = ros;
  static final MapData instance = MapData();

  final RosBridgeService? _rosOverride;
  RosBridgeService get _ros => _rosOverride ?? RosBridgeService.instance;

  /// AMCL older than this → fall back to /odom for the robot marker.
  static const amclStale = Duration(seconds: 3);

  MapInfo? info;
  ui.Image? image;
  List<int> cells = const [];
  DateTime? mapReceived;
  int _decodeGen = 0;

  RobotPose? amcl;
  DateTime? amclAt;
  RobotPose? odom;

  WorldPath planned = const [];
  WorldPath smoothed = const [];
  GoalMarker? goal;
  String? navStatus;
  String? orchestratorState;
  String? localizationState;
  String? localizationError;
  String? explorationStatus;
  Map<String, int>? _simClockStamp;
  bool localizationReady = false;

  // Live /planner_info telemetry (Raspberry Pi PIL vs local laptop A*).
  bool plannerInfoReceived = false;
  String plannerEngine = 'local_astar';
  bool pilEnabled = false;
  bool piPlannerConnected = false;
  String piPlannerUrl = '';
  double? lastPlanElapsedSec;
  int lastPlanWaypoints = 0;
  int lastPlanTrajectoryPts = 0;
  bool lastPlanMapSent = false;
  String lastPlanError = '';

  bool get isRunningOnPi =>
      plannerInfoReceived &&
      pilEnabled &&
      piPlannerConnected &&
      plannerEngine.startsWith('pi_');
  bool get isPiFallback =>
      plannerInfoReceived && pilEnabled && !piPlannerConnected;

  bool get canSendGoals => localizationReady && localizationState == 'localized';

  /// AMCL if fresh, else odometry (only correct before AMCL runs / in the
  /// default world where odom ≈ map).
  RobotPose? get robot => _amclFresh ? amcl : (odom ?? amcl);
  String get poseSource => _amclFresh
      ? 'AMCL'
      : odom != null
          ? '/odom (no AMCL yet)'
          : amcl != null
              ? 'AMCL (stale)'
              : 'none';
  bool get _amclFresh =>
      amclAt != null && DateTime.now().difference(amclAt!) < amclStale;

  // -------------------------------------------------------- subscriptions

  int _users = 0;
  final Map<String, StreamSubscription> _subs = {};
  Timer? _mapRetryTimer;
  Timer? _reloadDelayTimer;

  void _ensureMapRetryTimer() {
    _mapRetryTimer?.cancel();
    if (_users == 0 || image != null) {
      _mapRetryTimer = null;
      return;
    }
    _mapRetryTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_users > 0 && image == null && _ros.connected.value) {
        reloadMap();
      }
    });
  }

  void attach() {
    if (_users++ == 0) _subscribeAll();
  }

  void detach() {
    if (_users > 0 && --_users == 0) _unsubscribeAll();
  }

  void _sub(RosTopic t, int throttleMs, void Function(Map<String, dynamic>) f) {
    _subs[t.name]?.cancel();
    _subs[t.name] = _ros.subscribe(t.name, t.type, throttleMs: throttleMs).listen(
      (m) {
        try {
          f(m);
        } catch (e) {
          debugPrint('MapData: bad ${t.name} message: $e');
        }
      },
    );
  }

  void _subscribeAll() {
    _sub(Topics.map, 1000, onMap);
    _sub(Topics.clock, 100, (m) {
      final t = m['clock'] as Map?;
      if (t != null) {
        _simClockStamp = {
          'sec': (t['sec'] as num).toInt(),
          'nanosec': (t['nanosec'] as num).toInt(),
        };
      }
    });
    _sub(Topics.amclPose, 100, onAmcl);
    _sub(Topics.odom, 200, onOdom);
    _sub(Topics.plannedPath, 300, (m) => onPath(m, smoothedPath: false));
    _sub(Topics.smoothedPath, 300, (m) => onPath(m, smoothedPath: true));
    _sub(Topics.goalPose, 0, onGoal);
    _sub(Topics.navStatus, 500, onNavStatus);
    _sub(Topics.orchestratorState, 500, (m) {
      final prev = orchestratorState;
      orchestratorState = '${m['data']}';
      notifyListeners();
      if (orchestratorState != prev &&
          (orchestratorState == 'starting_localization' ||
              orchestratorState == 'localized')) {
        reloadMap();
        Future<void>.delayed(const Duration(seconds: 3), () {
          if (_users > 0 && image == null) reloadMap();
        });
      }
    });
    _sub(Topics.localizationState, 500, (m) {
      localizationState = '${m['data']}';
      notifyListeners();
    });
    _sub(Topics.localizationReady, 500, (m) {
      localizationReady = m['data'] == true;
      notifyListeners();
    });
    _sub(Topics.localizationError, 500, (m) {
      localizationError = '${m['data']}';
      notifyListeners();
    });
    _sub(Topics.explorationStatus, 500, (m) {
      explorationStatus = '${m['data']}';
      notifyListeners();
    });
    _sub(Topics.plannerInfo, 500, onPlannerInfo);
    _ensureMapRetryTimer();
  }

  void _unsubscribeAll() {
    _mapRetryTimer?.cancel();
    _mapRetryTimer = null;
    _reloadDelayTimer?.cancel();
    _reloadDelayTimer = null;
    for (final s in _subs.values) {
      s.cancel();
    }
    _subs.clear();
  }

  /// Clears the displayed map and paths immediately (e.g. while switching maps).
  void clearMap() {
    info = null;
    image = null;
    cells = const [];
    mapReceived = null;
    planned = const [];
    smoothed = const [];
    goal = null;
    notifyListeners();
    _ensureMapRetryTimer();
  }

  /// Clears stale map/status immediately when starting a fresh SLAM remap.
  void resetForRemap() {
    info = null;
    image = null;
    cells = const [];
    mapReceived = null;
    planned = const [];
    smoothed = const [];
    goal = null;
    explorationStatus = 'starting';
    orchestratorState = 'mapping';
    localizationReady = false;
    notifyListeners();
    _ensureMapRetryTimer();
  }

  /// /map is transient-local (sent once). Wait briefly after unsubscribing so
  /// rosbridge does not drop the re-subscribe in the same packet burst.
  void reloadMap() {
    if (_users == 0) return;
    _reloadDelayTimer?.cancel();
    _subs.remove(Topics.map.name)?.cancel();
    _reloadDelayTimer = Timer(const Duration(milliseconds: 120), () {
      if (_users > 0) _sub(Topics.map, 1000, onMap);
    });
  }

  // -------------------------------------------------------------- parsers

  Future<void> onMap(Map<String, dynamic> m) async {
    final i = m['info'];
    final o = i['origin']['position'];
    final newInfo = MapInfo(
      width: (i['width'] as num).toInt(),
      height: (i['height'] as num).toInt(),
      resolution: (i['resolution'] as num).toDouble(),
      originX: (o['x'] as num).toDouble(),
      originY: (o['y'] as num).toDouble(),
    );
    final data = [for (final v in m['data'] as List) (v as num).toInt()];
    if (newInfo.width <= 0 || newInfo.height <= 0) return;
    final gen = ++_decodeGen;
    // Big maps: build the pixels in a background isolate.
    final rgba = await compute(occupancyToRgba,
        OccupancyRaster(newInfo.width, newInfo.height, data));
    final img = await _toImage(rgba, newInfo.width, newInfo.height);
    if (gen != _decodeGen) {
      img.dispose(); // a newer map arrived meanwhile
      return;
    }
    final old = image;
    info = newInfo;
    cells = data;
    image = img;
    mapReceived = DateTime.now();
    _mapRetryTimer?.cancel();
    _mapRetryTimer = null;
    notifyListeners();
    old?.dispose();
  }

  static Future<ui.Image> _toImage(Uint8List rgba, int w, int h) {
    final c = Completer<ui.Image>();
    ui.decodeImageFromPixels(rgba, w, h, ui.PixelFormat.rgba8888, c.complete);
    return c.future;
  }

  static RobotPose _pose(Map p) => RobotPose(
        (p['position']['x'] as num).toDouble(),
        (p['position']['y'] as num).toDouble(),
        yawFromQuaternion(p['orientation'] as Map),
      );

  void onAmcl(Map<String, dynamic> m) {
    amcl = _pose(m['pose']['pose'] as Map);
    amclAt = DateTime.now();
    notifyListeners();
  }

  void onOdom(Map<String, dynamic> m) {
    odom = _pose(m['pose']['pose'] as Map);
    if (!_amclFresh) notifyListeners();
  }

  static WorldPath parsePath(Map<String, dynamic> m) => [
        for (final ps in (m['poses'] as List? ?? const []))
          (
            (ps['pose']['position']['x'] as num).toDouble(),
            (ps['pose']['position']['y'] as num).toDouble(),
          ),
      ];

  void onPath(Map<String, dynamic> m, {required bool smoothedPath}) {
    final p = parsePath(m);
    if (smoothedPath) {
      smoothed = p;
    } else {
      planned = p;
    }
    notifyListeners();
  }

  void onGoal(Map<String, dynamic> m) {
    if ('${m['header']?['frame_id']}' != 'map') return; // contract: map frame
    final pose = m['pose'] as Map;
    final q = pose['orientation'] as Map;
    final hasYaw = (q['z'] as num?) != 0 || (q['w'] as num?) != 1;
    goal = GoalMarker(
      (pose['position']['x'] as num).toDouble(),
      (pose['position']['y'] as num).toDouble(),
      hasYaw ? yawFromQuaternion(q) : null,
      DateTime.now(),
    );
    notifyListeners();
  }

  void onNavStatus(Map<String, dynamic> m) {
    navStatus = '${m['data']}';
    notifyListeners();
  }

  void onPlannerInfo(Map<String, dynamic> m) {
    final raw = '${m['data'] ?? ''}'.trim();
    if (raw.isEmpty) return;
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return;
    plannerInfoReceived = true;
    plannerEngine = '${decoded['engine'] ?? 'local_astar'}';
    pilEnabled = decoded['pil_enabled'] == true;
    piPlannerConnected = decoded['pi_connected'] == true;
    piPlannerUrl = '${decoded['ws_url'] ?? ''}';
    final elapsed = decoded['last_elapsed_sec'];
    lastPlanElapsedSec = elapsed is num ? elapsed.toDouble() : null;
    lastPlanWaypoints = (decoded['waypoints'] as num?)?.toInt() ?? 0;
    lastPlanTrajectoryPts = (decoded['trajectory_pts'] as num?)?.toInt() ?? 0;
    lastPlanMapSent = decoded['map_sent'] == true;
    lastPlanError = '${decoded['last_error'] ?? ''}';
    notifyListeners();
  }

  void clearPaths() {
    planned = const [];
    smoothed = const [];
    goal = null;
    notifyListeners();
  }

  // ------------------------------------------------------------ commands

  /// Publishes /goal_pose (frame map). Returns false if not connected.
  bool sendGoal(double x, double y, {double? yaw}) {
    if (!_ros.connected.value || !canSendGoals) return false;
    final message = goalMessage(x, y, yaw: yaw);
    if (_simClockStamp != null) message['header']!['stamp'] = _simClockStamp;
    _ros.publish(Topics.goalPose.name, Topics.goalPose.type, message);
    goal = GoalMarker(x, y, yaw, DateTime.now());
    notifyListeners();
    return true;
  }

  /// Publishes a command to the AMCL/SLAM orchestrator.
  bool sendOrchestratorCommand(String command) {
    if (!_ros.connected.value) return false;
    _ros.publish(Topics.orchestratorCommand.name, Topics.orchestratorCommand.type, {'data': command});
    if (command == 'stop') {
      orchestratorState = 'stopped';
      explorationStatus = 'stopped';
      localizationReady = false;
      notifyListeners();
    }
    return true;
  }

  bool sendExplorationCommand(String command) {
    if (!_ros.connected.value) return false;
    _ros.publish(Topics.explorationCommand.name, Topics.explorationCommand.type, {'data': command});
    return true;
  }

  /// Publishes a live override command to `/planner_cmd` to switch between
  /// Raspberry Pi (PIL) and laptop local A* without restarting AMCL.
  bool sendPlannerMode({required bool usePi, String? wsUrl}) {
    if (!_ros.connected.value) return false;
    final payload = <String, dynamic>{
      'mode': usePi ? 'pi' : 'local',
      if (usePi && wsUrl != null && wsUrl.trim().isNotEmpty)
        'ws_url': wsUrl.trim(),
    };
    _ros.publish(
      Topics.plannerCommand.name,
      Topics.plannerCommand.type,
      {'data': jsonEncode(payload)},
    );
    return true;
  }

  /// Publishes /initialpose for AMCL (same covariance as RViz's tool).
  bool sendInitialPose(double x, double y, double yaw) {
    if (!_ros.connected.value) return false;
    final message = initialPoseMessage(x, y, yaw);
    if (_simClockStamp != null) message['header']!['stamp'] = _simClockStamp;
    _ros.publish(Topics.initialPose.name, Topics.initialPose.type, message);
    return true;
  }

  static Map<String, dynamic> goalMessage(double x, double y, {double? yaw}) => {
        'header': {'frame_id': 'map'},
        'pose': {
          'position': {'x': x, 'y': y, 'z': 0.0},
          'orientation': yaw == null
              ? {'x': 0.0, 'y': 0.0, 'z': 0.0, 'w': 1.0}
              : quaternionFromYaw(yaw),
        },
      };

  static Map<String, dynamic> initialPoseMessage(
      double x, double y, double yaw) {
    final cov = List<double>.filled(36, 0);
    cov[0] = 0.25; // x
    cov[7] = 0.25; // y
    cov[35] = 0.06853891945200942; // yaw (RViz default)
    return {
      'header': {'frame_id': 'map'},
      'pose': {
        'pose': {
          'position': {'x': x, 'y': y, 'z': 0.0},
          'orientation': quaternionFromYaw(yaw),
        },
        'covariance': cov,
      },
    };
  }
}
