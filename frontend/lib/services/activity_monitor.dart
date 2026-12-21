import 'dart:async';
import '../config/topics.dart';
import 'app_state.dart';
import 'rosbridge_service.dart';

/// Listens to YOLO output for the whole app lifetime (not just while the
/// YOLO/Activity tabs are open) and raises alerts:
/// - a person Staying ≥ 5 s (the assignment's rule) → danger alert
/// - a /goal_pose (robot dispatched) → warning alert
/// - values that break INTERFACES.md (unknown label, wrong frame) → info alert,
///   so integration mistakes are visible instead of silent.
class ActivityMonitor {
  ActivityMonitor({AppState? state, DateTime Function()? clock})
      : _state = state ?? AppState.instance,
        _clock = clock ?? DateTime.now;

  static final ActivityMonitor instance = ActivityMonitor();
  static const stayAlertAfter = Duration(seconds: 5);

  final AppState _state;
  final DateTime Function() _clock;
  final List<StreamSubscription> _subs = [];
  final Set<String> _reportedUnknown = {};
  Timer? _ticker;
  bool _goalFrameWarned = false;

  ActivityLog get log => _state.activity;

  void start({RosBridgeService? ros}) {
    if (_subs.isNotEmpty) return;
    final r = ros ?? RosBridgeService.instance;
    _subs
      ..add(r
          .subscribe(Topics.personActivity.name, Topics.personActivity.type,
              throttleMs: 100)
          .listen((m) => onActivity('${m['data'] ?? ''}')))
      ..add(r
          .subscribe(Topics.goalPose.name, Topics.goalPose.type, throttleMs: 0)
          .listen(onGoal));
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => tick());
  }

  void stop() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    _ticker?.cancel();
  }

  void tick() => log.tick(_clock());

  void onActivity(String raw) {
    final e = log.record(raw, _clock());
    if (!e.isKnown && _reportedUnknown.add(e.label)) {
      _state.raiseAlert(
          'Unexpected /person_activity value "${e.label}" '
          '(contract: Walking / Running / Staying)',
          level: AlertLevel.info);
    }
    if (e.label == 'Staying' && !e.alerted && e.duration >= stayAlertAfter) {
      e.alerted = true;
      _state.raiseAlert(
          'Intruder alert: person staying ${e.duration.inSeconds} s '
          'in the restricted area',
          level: AlertLevel.danger);
    }
  }

  void onGoal(Map<String, dynamic> msg) {
    final frame = '${msg['header']?['frame_id'] ?? ''}';
    final p = msg['pose']?['position'];
    if (p == null) return;
    final x = (p['x'] as num).toDouble(), y = (p['y'] as num).toDouble();
    if (frame != 'map') {
      if (!_goalFrameWarned) {
        _goalFrameWarned = true;
        _state.raiseAlert(
            '/goal_pose has frame_id "$frame" (contract says "map")',
            level: AlertLevel.info);
      }
      return;
    }
    _state.lastGoal.value = DispatchGoal(x, y, _clock());
    _state.raiseAlert(
        'Robot dispatched to (${x.toStringAsFixed(2)}, ${y.toStringAsFixed(2)})');
  }
}
