import 'dart:async';
import 'dart:collection';
import 'package:flutter/foundation.dart';
import '../config/topics.dart';
import 'rosbridge_service.dart';

/// How a topic is expected to behave — decides what "silent" means.
enum TopicKind {
  /// Continuous (camera, odom, scan): silence = something broke.
  stream,

  /// Only when something happens (goal, activity, paths): silence is fine.
  event,

  /// Published once and kept (map): received once = fine.
  latched,
}

enum TopicHealth {
  live, // message within [TopicMonitor.liveWindow]
  stale, // stream topic that was flowing and stopped
  idle, // event topic, seen before, quiet now
  latched, // latched topic received at least once
  never, // never received since the Status tab opened
}

/// A topic shown on the Status tab.
class StatusTopic {
  final RosTopic topic;
  final String owner; // who publishes it (INTERFACES.md)
  final TopicKind kind;

  /// Big messages (images): sampled at ≤1 Hz, so no true rate is shown.
  final bool heavy;
  const StatusTopic(this.topic, this.owner, this.kind, {this.heavy = false});
}

/// The 13 topics from INTERFACES.md §1, grouped by owner.
const statusTopics = <StatusTopic>[
  StatusTopic(Topics.odom, 'Gazebo', TopicKind.stream),
  StatusTopic(Topics.scan, 'Gazebo', TopicKind.stream),
  StatusTopic(Topics.robotCamera, 'Gazebo', TopicKind.stream, heavy: true),
  StatusTopic(Topics.surveillanceCamera, 'Gazebo world + Camera Compress',
      TopicKind.stream, heavy: true),
  StatusTopic(Topics.personActivity, 'YOLO', TopicKind.event),
  StatusTopic(Topics.yoloAnnotated, 'YOLO', TopicKind.stream, heavy: true),
  StatusTopic(Topics.goalPose, 'YOLO / app', TopicKind.event),
  StatusTopic(Topics.map, 'Localization (map_server)', TopicKind.latched),
  StatusTopic(Topics.amclPose, 'Localization (AMCL)', TopicKind.event),
  StatusTopic(Topics.plannedPath, 'Path following', TopicKind.event),
  StatusTopic(Topics.smoothedPath, 'Path following', TopicKind.event),
  StatusTopic(Topics.navStatus, 'Path following (optional)', TopicKind.event),
  StatusTopic(Topics.orchestratorState, 'AMCL / SLAM orchestrator', TopicKind.latched),
  StatusTopic(Topics.localizationReady, 'Localization gate', TopicKind.latched),
  StatusTopic(Topics.explorationStatus, 'SLAM frontier explorer', TopicKind.latched),
  StatusTopic(Topics.cmdVel, 'Path following / app', TopicKind.event),
];

/// Message timing for one topic.
class TopicStats {
  static const rateWindow = Duration(seconds: 5);
  final Queue<DateTime> _recent = Queue();
  DateTime? last;
  int count = 0;

  void add(DateTime t) {
    last = t;
    count++;
    _recent.addLast(t);
    _trim(t);
  }

  void _trim(DateTime now) {
    final cutoff = now.subtract(rateWindow);
    while (_recent.isNotEmpty && _recent.first.isBefore(cutoff)) {
      _recent.removeFirst();
    }
  }

  /// Messages per second over the last [rateWindow].
  double hz(DateTime now) {
    _trim(now);
    if (_recent.length < 2) return _recent.length / rateWindow.inSeconds;
    final span = now.difference(_recent.first).inMilliseconds / 1000;
    return _recent.length / (span < 1 ? 1 : span);
  }
}

/// Watches the [statusTopics] while the Status tab is open, and asks rosapi
/// (started by rosbridge's launch file) what the ROS graph really contains:
/// which topics exist, their types, and which nodes publish them.
class TopicMonitor extends ChangeNotifier {
  TopicMonitor({
    RosBridgeService? ros,
    DateTime Function()? clock,
    this.topics = statusTopics,
  })  : _ros = ros ?? RosBridgeService.instance,
        _clock = clock ?? DateTime.now;

  static const liveWindow = Duration(seconds: 5);
  static const graphInterval = Duration(seconds: 5);

  final RosBridgeService _ros;
  final DateTime Function() _clock;
  final List<StatusTopic> topics;

  final Map<String, TopicStats> stats = {};
  final List<StreamSubscription> _subs = [];
  Timer? _ticker;
  Timer? _graphTimer;

  /// From /rosapi/topics: every topic in the graph → its type.
  Map<String, String>? graphTypes;

  /// From /rosapi/publishers: topic → publishing node names.
  final Map<String, List<String>> publishers = {};
  DateTime? graphUpdated;
  String? graphError;

  TopicStats statsFor(String topic) =>
      stats.putIfAbsent(topic, () => TopicStats());

  void start() {
    if (_subs.isNotEmpty) return;
    for (final t in topics) {
      _subs.add(_ros
          .subscribe(t.topic.name, t.topic.type,
              // Images are big: sample them. Everything else: every message,
              // so the rate is real.
              throttleMs: t.heavy ? 1000 : 0)
          .listen((_) => onMessage(t.topic.name)));
    }
    _ticker =
        Timer.periodic(const Duration(seconds: 1), (_) => notifyListeners());
    refreshGraph();
    _graphTimer = Timer.periodic(graphInterval, (_) => refreshGraph());
  }

  void stop() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    _ticker?.cancel();
    _graphTimer?.cancel();
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }

  void onMessage(String topic) {
    statsFor(topic).add(_clock());
    // No notify here: odom at 30 Hz would rebuild the screen 30×/s.
    // The 1 s ticker refreshes the view.
  }

  TopicHealth health(StatusTopic t) {
    final last = stats[t.topic.name]?.last;
    if (last == null) return TopicHealth.never;
    if (_clock().difference(last) <= liveWindow) return TopicHealth.live;
    return switch (t.kind) {
      TopicKind.stream => TopicHealth.stale,
      TopicKind.event => TopicHealth.idle,
      TopicKind.latched => TopicHealth.latched,
    };
  }

  double hz(String topic) => stats[topic]?.hz(_clock()) ?? 0;

  Duration? age(String topic) {
    final last = stats[topic]?.last;
    return last == null ? null : _clock().difference(last);
  }

  /// A contract problem visible in the ROS graph, or null.
  String? issue(StatusTopic t) {
    final g = graphTypes;
    if (g == null) return null;
    final actual = g[t.topic.name];
    if (actual != null && actual != t.topic.type) {
      return 'Type mismatch: app expects ${_short(t.topic.type)}, '
          'graph has ${_short(actual)}';
    }
    return null;
  }

  /// Graph topics that aren't in the contract (typos like /activity show here).
  List<MapEntry<String, String>> otherTopics() {
    final known = topics.map((t) => t.topic.name).toSet();
    final g = graphTypes ?? const {};
    return g.entries
        .where((e) => !known.contains(e.key) && !_isInfrastructure(e.key))
        .toList()
      ..sort((a, b) => a.key.compareTo(b.key));
  }

  static bool _isInfrastructure(String topic) =>
      topic == '/rosout' ||
      topic == '/parameter_events' ||
      topic == '/clock' ||
      topic == '/tf' ||
      topic == '/tf_static' ||
      topic.startsWith('/client_count') ||
      topic.startsWith('/connected_clients');

  static String _short(String type) => type.split('/').last;

  /// True if the mock (not a teammate's node) is the publisher.
  static bool isMock(String node) => node.contains('surveillance_mock');

  int get liveCount =>
      topics.where((t) => health(t) == TopicHealth.live).length;
  int get staleCount =>
      topics.where((t) => health(t) == TopicHealth.stale).length;
  int get issueCount => topics.where((t) => issue(t) != null).length;

  Future<void> refreshGraph() async {
    if (!_ros.connected.value) {
      graphError = 'rosbridge not connected';
      notifyListeners();
      return;
    }
    try {
      final r = await _ros.callService('/rosapi/topics');
      final names = (r['topics'] as List? ?? const []).cast<String>();
      final types = (r['types'] as List? ?? const []).cast<String>();
      graphTypes = {
        for (var i = 0; i < names.length && i < types.length; i++)
          names[i]: types[i],
      };
      await Future.wait(topics
          .where((t) => graphTypes!.containsKey(t.topic.name))
          .map((t) async {
        final p = await _ros.callService('/rosapi/publishers',
            args: {'topic': t.topic.name});
        publishers[t.topic.name] =
            (p['publishers'] as List? ?? const []).cast<String>();
      }));
      // Topics that disappeared from the graph have no publishers.
      publishers.removeWhere((k, _) => !graphTypes!.containsKey(k));
      graphUpdated = _clock();
      graphError = null;
    } catch (e) {
      graphError = 'rosapi: $e';
    }
    notifyListeners();
  }
}
