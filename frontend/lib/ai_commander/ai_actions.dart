import 'dart:async';
import '../config/topics.dart';
import '../services/app_navigation.dart';
import '../services/app_state.dart';
import '../services/map_data.dart';
import '../services/rosbridge_service.dart';
import '../services/wsl_service.dart';
import '../utils/map_math.dart';
import '../utils/ros_math.dart';
import 'ai_service.dart';

/// What happened to one action.
class ActionOutcome {
  final AiAction action;
  final bool ok;
  final String message;
  const ActionOutcome(this.action, this.ok, this.message);
}

/// Executes AI actions in the app (the doc's `AINavigator`, extended).
/// Every action is checked again here; the server already filtered them,
/// but the app never trusts a remote answer blindly.
class AiActionRunner {
  AiActionRunner({
    AppNavigation? nav,
    WslService? wsl,
    MapData? map,
    RosBridgeService? ros,
    bool? launcherSupported,
  })  : _nav = nav ?? AppNavigation.instance,
        _wslOverride = wsl,
        _map = map ?? MapData.instance,
        _ros = ros ?? RosBridgeService.instance,
        _launcherSupported = launcherSupported ?? WslService.isSupported;

  final AppNavigation _nav;
  final WslService? _wslOverride;
  final MapData _map;
  final RosBridgeService _ros;
  final bool _launcherSupported;
  WslService get _wsl => _wslOverride ?? WslService.instance;

  static const _screenNames = {
    'dashboard': 'Database overview',
    'activity_records': 'Activity Records',
    'ros_launcher': 'Launcher',
    'ros_camera': 'Camera',
    'ros_yolo': 'YOLO',
    'ros_map': 'Map',
    'ros_activity': 'Activity log',
    'ros_status': 'Status',
    'ros_drive': 'Drive',
  };

  Future<List<ActionOutcome>> run(List<AiAction> actions) async {
    final out = <ActionOutcome>[];
    for (final a in actions) {
      out.add(_one(a));
    }
    // A goal is easiest to follow on the map: open it unless asked otherwise.
    final sentGoal = out.any((o) => o.ok && o.action.type == 'send_goal');
    if (sentGoal && !actions.any((a) => a.type == 'navigate')) {
      _nav.open('ros_map');
    }
    return out;
  }

  ActionOutcome _one(AiAction a) {
    ActionOutcome ok(String m) => ActionOutcome(a, true, m);
    ActionOutcome fail(String m) => ActionOutcome(a, false, m);

    switch (a.type) {
      case 'navigate':
        final s = a.screen ?? '';
        return _nav.open(s)
            ? ok('Opened ${_screenNames[s] ?? s}')
            : fail('Unknown screen "$s"');

      case 'start_process' || 'stop_process':
        if (!_launcherSupported) {
          return fail('The Launcher only works in the Windows desktop app');
        }
        final key = a.process ?? '';
        if (!_wsl.processes.any((d) => d.key == key)) {
          return fail('Unknown process "$key"');
        }
        final label = _wsl.def(key).label;
        if (a.type == 'start_process') {
          unawaited(_wsl.start(key));
          return ok('Starting $label');
        }
        unawaited(_wsl.stop(key));
        return ok('Stopping $label');

      case 'start_all' || 'stop_all':
        if (!_launcherSupported) {
          return fail('The Launcher only works in the Windows desktop app');
        }
        if (a.type == 'start_all') {
          unawaited(_wsl.startAll());
          return ok('Start All begun');
        }
        unawaited(_wsl.stopAll());
        return ok('Stopping all processes');

      case 'send_goal':
        final x = a.x, y = a.y;
        if (x == null || y == null || !x.isFinite || !y.isFinite) {
          return fail('Goal without valid coordinates');
        }
        final info = _map.info;
        if (info != null &&
            !isFreeCell(cellAt(info, _map.cells, worldToScene(info, x, y)))) {
          return fail('(${x.toStringAsFixed(2)}, ${y.toStringAsFixed(2)}) is '
              'not free space on the map');
        }
        if (!_map.canSendGoals) {
          return fail('AMCL localization is not ready; goal was not sent');
        }
        if (!_map.sendGoal(x, y)) return fail('rosbridge is not connected');
        return ok('Goal sent to (${x.toStringAsFixed(2)}, '
            '${y.toStringAsFixed(2)})${info == null ? ' (map not loaded, not checked)' : ''}');

      case 'stop_robot':
        if (!_ros.connected.value) return fail('rosbridge is not connected');
        _ros.publish(Topics.cmdVel.name, Topics.cmdVel.type, stopMessage);
        return ok('Robot stopped');

      default:
        return fail('Unknown action "${a.type}"');
    }
  }

  /// Zero Twist, same format as the Drive tab.
  static const Map<String, dynamic> stopMessage = {
    'linear': {'x': 0.0, 'y': 0.0, 'z': 0.0},
    'angular': {'x': 0.0, 'y': 0.0, 'z': 0.0},
  };
}

/// App state sent with every command, so the AI can answer questions like
/// "is gazebo running?" or "where is the robot?". No secrets, no images.
Map<String, dynamic> buildAiContext({DateTime? now}) {
  final t = now ?? DateTime.now();
  final wsl = WslService.instance;
  final pose = MapData.instance.robot;
  final activity = AppState.instance.activity.current(t);
  return {
    'screen': AppNavigation.instance.currentScreen,
    'rosbridge_connected': RosBridgeService.instance.connected.value,
    if (WslService.isSupported)
      'processes': {
        for (final d in wsl.processes) d.key: wsl.state(d.key).value.name,
      },
    'current_activity': activity?.label,
    'robot_pose': pose == null
        ? null
        : {
            'x': double.parse(pose.x.toStringAsFixed(2)),
            'y': double.parse(pose.y.toStringAsFixed(2)),
            'heading_deg': radToDeg(pose.yaw).round(),
            'source': MapData.instance.poseSource,
          },
    'map_loaded': MapData.instance.info != null,
    'time': t.toIso8601String(),
  };
}
