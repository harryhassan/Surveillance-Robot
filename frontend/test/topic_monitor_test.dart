import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:surveillance_app/config/topics.dart';
import 'package:surveillance_app/screens/ros_status_screen.dart';
import 'package:surveillance_app/services/topic_monitor.dart';

void main() {
  final t0 = DateTime(2026, 11, 20, 10);
  late DateTime now;
  late TopicMonitor mon;

  StatusTopic st(RosTopic t) =>
      statusTopics.firstWhere((s) => s.topic.name == t.name);

  setUp(() {
    now = t0;
    mon = TopicMonitor(clock: () => now); // not started: no subscriptions
  });

  test('the 13 contract topics, each with an owner', () {
    expect(statusTopics.length, 13);
    expect(statusTopics.map((s) => s.topic.name).toSet().length, 13);
    expect(statusTopics.every((s) => s.owner.isNotEmpty), isTrue);
  });

  group('health', () {
    test('never → live → stopped for a stream topic', () {
      final odom = st(Topics.odom);
      expect(mon.health(odom), TopicHealth.never);
      mon.onMessage(Topics.odom.name);
      expect(mon.health(odom), TopicHealth.live);
      now = t0.add(const Duration(seconds: 6));
      expect(mon.health(odom), TopicHealth.stale);
      expect(mon.staleCount, 1);
    });

    test('event topics go idle (not an error) when quiet', () {
      final goal = st(Topics.goalPose);
      mon.onMessage(Topics.goalPose.name);
      now = t0.add(const Duration(minutes: 2));
      expect(mon.health(goal), TopicHealth.idle);
      expect(mon.staleCount, 0);
    });

    test('latched map stays fine after one message', () {
      final map = st(Topics.map);
      mon.onMessage(Topics.map.name);
      now = t0.add(const Duration(hours: 1));
      expect(mon.health(map), TopicHealth.latched);
    });
  });

  test('rate is measured over the last 5 s', () {
    for (var i = 0; i < 50; i++) {
      now = t0.add(Duration(milliseconds: i * 100)); // 10 Hz for 5 s
      mon.onMessage(Topics.scan.name);
    }
    expect(mon.hz(Topics.scan.name), closeTo(10, 0.5));
    now = now.add(const Duration(seconds: 10));
    expect(mon.hz(Topics.scan.name), 0);
    expect(mon.age(Topics.scan.name)!.inSeconds, 10);
  });

  test('contract check: wrong type in the graph is reported', () {
    mon.graphTypes = {
      '/cmd_vel': 'geometry_msgs/msg/Twist', // Humble-style mistake
      '/odom': 'nav_msgs/msg/Odometry',
    };
    expect(mon.issue(st(Topics.cmdVel)),
        'Type mismatch: app expects TwistStamped, graph has Twist');
    expect(mon.issue(st(Topics.odom)), isNull);
    expect(mon.issue(st(Topics.map)), isNull, reason: 'absent ≠ mismatch');
    expect(mon.issueCount, 1);
  });

  test('other topics: misspellings shown, ROS infrastructure hidden', () {
    mon.graphTypes = {
      '/odom': 'nav_msgs/msg/Odometry',
      '/activity': 'std_msgs/msg/String', // teammate typo
      '/rosout': 'rcl_interfaces/msg/Log',
      '/parameter_events': 'rcl_interfaces/msg/ParameterEvent',
      '/tf': 'tf2_msgs/msg/TFMessage',
      '/client_count': 'std_msgs/msg/Int32',
    };
    expect(mon.otherTopics().map((e) => e.key), ['/activity']);
  });

  test('mock publisher detection', () {
    expect(TopicMonitor.isMock('/surveillance_mock'), isTrue);
    expect(TopicMonitor.isMock('/yolo_node'), isFalse);
  });

  testWidgets('Status tab lists every topic and explains a missing rosbridge',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1500, 1400));
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: RosStatusScreen())));
    await tester.pump();
    for (final s in statusTopics) {
      expect(find.text(s.topic.name), findsOneWidget, reason: s.topic.name);
    }
    expect(find.text('never seen'), findsNWidgets(statusTopics.length));
    expect(find.text('0 / 13 live'), findsOneWidget);
    expect(find.text('ROS graph: rosbridge not connected'), findsOneWidget);
    await tester.binding.setSurfaceSize(null);
  });
}
