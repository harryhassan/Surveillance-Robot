// End-to-end check against a LIVE rosbridge + mock_ros.py. Read-only except
// the Map test, which sends one /goal_pose (the mock robot drives to it). Start "ROS Bridge" and "Mock Data" in the
// app's Launcher first, then:
//   $env:RUN_LIVE_TESTS=1; flutter test test/e2e_live_test.dart
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:surveillance_app/config/topics.dart';
import 'package:surveillance_app/services/activity_monitor.dart';
import 'package:surveillance_app/services/app_state.dart';
import 'package:surveillance_app/services/map_data.dart';
import 'package:surveillance_app/services/rosbridge_service.dart';
import 'package:surveillance_app/services/topic_monitor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized(); // map decode (compute + image)
  final enabled = Platform.environment['RUN_LIVE_TESTS'] == '1';
  final ros = RosBridgeService.instance;

  setUpAll(() async {
    if (!enabled) return;
    ros.urlOverride = 'ws://localhost:9090';
    await ros.connect();
    expect(ros.status.value, RosStatus.connected,
        reason: 'is rosbridge running?');
  });
  tearDownAll(() {
    if (enabled) ros.disconnect();
  });

  test('YOLO annotated frames arrive as decodable JPEG', () async {
    final frame = await ros
        .subscribe(Topics.yoloAnnotated.name, Topics.yoloAnnotated.type)
        .first
        .timeout(const Duration(seconds: 10));
    final bytes = base64Decode(frame['data'] as String);
    expect(bytes.sublist(0, 2), [0xFF, 0xD8], reason: 'JPEG magic');
    expect(frame['format'], 'jpeg');
  }, skip: !enabled, timeout: const Timeout(Duration(seconds: 20)));

  test('overhead camera frames arrive as decodable JPEG (Camera tab)',
      () async {
    final frame = await ros
        .subscribe(Topics.surveillanceCamera.name, Topics.surveillanceCamera.type)
        .first
        .timeout(const Duration(seconds: 10));
    expect(base64Decode(frame['data'] as String).sublist(0, 2), [0xFF, 0xD8]);
  }, skip: !enabled, timeout: const Timeout(Duration(seconds: 20)));

  test('within one 30 s person cycle: all 3 labels, a staying alert and a '
      'dispatch alert', () async {
    final state = AppState.instance
      ..activity.clear()
      ..alerts.clear();
    final mon = ActivityMonitor(state: state)..start(ros: ros);
    final end = DateTime.now().add(const Duration(seconds: 40));
    bool done() =>
        state.activity.counts.keys.toSet().containsAll(kActivityLabels) &&
        state.alerts.any((a) => a.level == AlertLevel.danger) &&
        state.alerts.any((a) => a.message.startsWith('Robot dispatched'));
    while (!done() && DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    mon.stop();
    for (final e in state.activity.entries) {
      // ignore: avoid_print
      print('  ${e.label.padRight(8)} ${e.duration.inMilliseconds / 1000}s '
          '${e.messages} msgs${e.alerted ? '  ALERT' : ''}');
    }
    for (final a in state.alerts) {
      // ignore: avoid_print
      print('  alert [${a.level.name}] ${a.message}');
    }
    expect(state.activity.counts.keys, containsAll(kActivityLabels));
    expect(state.alerts.where((a) => a.level == AlertLevel.danger), isNotEmpty);
    expect(state.alerts.where((a) => a.message.startsWith('Robot dispatched')),
        isNotEmpty);
    expect(state.alerts.where((a) => a.level == AlertLevel.info), isEmpty,
        reason: 'mock must satisfy the contract');
  }, skip: !enabled, timeout: const Timeout(Duration(seconds: 60)));

  test('Map: /map decodes; a goal sent like a map click comes back as a path '
      'ending at the goal, and the robot moves', () async {
    final d = MapData.instance..attach();
    try {
      final end = DateTime.now().add(const Duration(seconds: 15));
      while ((d.info == null || d.image == null || d.amclAt == null) &&
          DateTime.now().isBefore(end)) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      expect(d.info?.width, 200);
      expect(d.info?.height, 160);
      expect(d.image, isNotNull);
      expect(d.poseSource, 'AMCL');
      final start = d.robot!;

      // Two free spots in the mock world; use the one farther from the robot
      // (re-running the test must not ask it to go where it already is).
      final far = (start.x - -3.0).abs() + (start.y - 2.8).abs() > 2;
      final gx = far ? -3.0 : 4.0, gy = far ? 2.8 : -3.2;
      d.planned = const [];
      expect(d.sendGoal(gx, gy), isTrue);
      final end2 = DateTime.now().add(const Duration(seconds: 10));
      // The mock's fake YOLO also sends goals (3.0, 0.5) every 30 s cycle and
      // a newer goal replaces ours, so wait for a path that ends at OUR goal.
      // Raw and smoothed paths arrive as two messages: wait for BOTH.
      bool at(WorldPath p) =>
          p.isNotEmpty &&
          (p.last.$1 - gx).abs() < 0.2 &&
          (p.last.$2 - gy).abs() < 0.2;
      bool endsAtGoal() => at(d.planned) && at(d.smoothed);
      while (!endsAtGoal() && DateTime.now().isBefore(end2)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(d.planned, isNotEmpty);
      final last = d.planned.last;
      expect((last.$1 - gx).abs() < 0.2 && (last.$2 - gy).abs() < 0.2, isTrue,
          reason: 'path must end at the goal, ended at $last');
      expect(d.smoothed.length, 200);
      await Future<void>.delayed(const Duration(seconds: 2));
      final moved = d.robot!;
      expect((moved.x - start.x).abs() + (moved.y - start.y).abs(),
          greaterThan(0.2), reason: 'mock robot should follow the path');
      // ignore: avoid_print
      print('  map ${d.info!.width}x${d.info!.height}, '
          '${d.planned.length} waypoints, robot ${start.x.toStringAsFixed(2)},'
          '${start.y.toStringAsFixed(2)} → ${moved.x.toStringAsFixed(2)},'
          '${moved.y.toStringAsFixed(2)}, nav_status ${d.navStatus}');
    } finally {
      d.detach();
    }
  }, skip: !enabled, timeout: const Timeout(Duration(seconds: 45)));

  test('Status: real ROS graph has no contract problems; rates and '
      'publishers are detected', () async {
    final mon = TopicMonitor(ros: ros)..start();
    try {
      await Future<void>.delayed(const Duration(seconds: 7));
      await mon.refreshGraph();
      expect(mon.graphError, isNull);
      expect(mon.graphTypes, isNotNull);
      for (final t in mon.topics) {
        final g = mon.graphTypes![t.topic.name];
        // ignore: avoid_print
        print('  ${t.topic.name.padRight(42)} ${mon.health(t).name.padRight(8)}'
            ' ${mon.hz(t.topic.name).toStringAsFixed(1).padLeft(5)} Hz'
            '  ${mon.publishers[t.topic.name] ?? []}${g == null ? '  (not in graph)' : ''}');
      }
      expect(mon.issueCount, 0, reason: 'mock must match INTERFACES.md types');
      final amcl = statusTopics.firstWhere((t) => t.topic.name == '/amcl_pose');
      expect(mon.health(amcl), TopicHealth.live);
      expect(mon.hz('/amcl_pose'), inInclusiveRange(3.5, 6.5)); // mock: 5 Hz
      expect(mon.publishers['/amcl_pose']!.any(TopicMonitor.isMock), isTrue);
      final map = statusTopics.firstWhere((t) => t.topic.name == '/map');
      expect([TopicHealth.live, TopicHealth.latched], contains(mon.health(map)));
    } finally {
      mon.dispose();
    }
  }, skip: !enabled, timeout: const Timeout(Duration(seconds: 30)));
}
