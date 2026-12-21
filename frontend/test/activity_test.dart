import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:surveillance_app/screens/ros_activity_log_screen.dart';
import 'package:surveillance_app/screens/ros_yolo_screen.dart';
import 'package:surveillance_app/services/activity_monitor.dart';
import 'package:surveillance_app/services/app_state.dart';

void main() {
  final t0 = DateTime(2026, 11, 19, 14, 0, 0);
  Duration s(num sec) => Duration(milliseconds: (sec * 1000).round());

  group('ActivityLog episodes', () {
    late ActivityLog log;
    setUp(() => log = ActivityLog());

    test('consecutive same labels merge; label change starts a new episode',
        () {
      log.record('Walking', t0);
      log.record('Walking', t0.add(s(0.5)));
      log.record('Walking', t0.add(s(1.0)));
      log.record('Staying', t0.add(s(1.5)));
      expect(log.entries.length, 2);
      expect(log.entries.first.messages, 3);
      expect(log.entries.first.duration, s(1));
      expect(log.counts, {'Walking': 1, 'Staying': 1});
      expect(log.totalMessages, 4);
    });

    test('a gap longer than 2 s starts a new episode of the same label', () {
      log.record('Walking', t0);
      log.record('Walking', t0.add(s(5)));
      expect(log.entries.length, 2);
      expect(log.counts['Walking'], 2);
    });

    test('current() goes null when messages stop; tick notifies once', () {
      log.record('Running', t0);
      expect(log.current(t0.add(s(1)))?.label, 'Running');
      expect(log.current(t0.add(s(3))), isNull);
      var notified = 0;
      log.addListener(() => notified++);
      log.tick(t0.add(s(1)));
      log.tick(t0.add(s(3)));
      log.tick(t0.add(s(4)));
      expect(notified, 1);
    });

    test('labels are trimmed; unknown labels are kept but flagged', () {
      log.record(' Staying ', t0);
      log.record('staying', t0.add(s(0.5)));
      expect(log.entries.first.label, 'Staying');
      expect(log.entries.first.isKnown, isTrue);
      expect(log.entries.last.isKnown, isFalse);
    });
  });

  group('ActivityMonitor alerts', () {
    late AppState state;
    late DateTime now;
    late ActivityMonitor mon;

    setUp(() {
      state = AppState.instance;
      state.activity.clear();
      state.alerts.clear();
      state.lastGoal.value = null;
      now = t0;
      mon = ActivityMonitor(state: state, clock: () => now);
    });

    List<AppAlert> alertsOf(AlertLevel l) =>
        state.alerts.where((a) => a.level == l).toList();

    test('Staying ≥ 5 s raises exactly one danger alert per episode', () {
      for (var i = 0; i <= 14; i++) {
        now = t0.add(s(i * 0.5)); // 7 s of Staying at 2 Hz
        mon.onActivity('Staying');
      }
      final d = alertsOf(AlertLevel.danger);
      expect(d.length, 1);
      expect(d.single.message, contains('staying 5 s'));
      expect(state.activity.entries.single.alerted, isTrue);
    });

    test('Staying for 4.5 s then walking away: no alert', () {
      for (var i = 0; i <= 9; i++) {
        now = t0.add(s(i * 0.5));
        mon.onActivity('Staying');
      }
      now = now.add(s(0.5));
      mon.onActivity('Walking');
      expect(alertsOf(AlertLevel.danger), isEmpty);
    });

    test('Running never triggers the staying alert', () {
      for (var i = 0; i <= 20; i++) {
        now = t0.add(s(i * 0.5));
        mon.onActivity('Running');
      }
      expect(alertsOf(AlertLevel.danger), isEmpty);
    });

    test('unknown label → one info alert (not repeated)', () {
      mon.onActivity('loitering');
      now = now.add(s(0.5));
      mon.onActivity('loitering');
      expect(alertsOf(AlertLevel.info).length, 1);
      expect(alertsOf(AlertLevel.info).single.message, contains('"loitering"'));
    });

    test('goal in map frame → dispatch alert; wrong frame → contract alert',
        () {
      mon.onGoal({
        'header': {'frame_id': 'map'},
        'pose': {
          'position': {'x': 3.0, 'y': 0.5, 'z': 0.0}
        },
      });
      expect(alertsOf(AlertLevel.warning).single.message,
          'Robot dispatched to (3.00, 0.50)');
      expect((state.lastGoal.value!.x, state.lastGoal.value!.y), (3.0, 0.5));
      expect(state.lastGoal.value!.time, now);
      mon.onGoal({
        'header': {'frame_id': 'odom'},
        'pose': {
          'position': {'x': 1, 'y': 1, 'z': 0}
        },
      });
      expect(alertsOf(AlertLevel.info).single.message, contains('"odom"'));
      expect(state.lastGoal.value!.x, 3.0, reason: 'wrong frame ignored');
    });
  });

  testWidgets('YOLO tab: Current target card shows the latest goal',
      (tester) async {
    AppState.instance.lastGoal.value = null;
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: RosYoloScreen())));
    expect(find.textContaining('No target yet'), findsOneWidget);
    AppState.instance.lastGoal.value =
        DispatchGoal(-1.25, 0.5, DateTime(2026, 11, 19, 14, 3, 9));
    await tester.pump();
    expect(find.text('Current target'), findsOneWidget);
    expect(find.text('Robot sent to x -1.25 m, y 0.50 m'), findsOneWidget);
    expect(find.text('at 14:03:09'), findsOneWidget);
    AppState.instance.lastGoal.value = null;
    await tester.pumpWidget(const SizedBox()); // dispose the image stream
  });

  testWidgets('Activity Log shows episodes, counters and filters',
      (tester) async {
    final log = AppState.instance.activity..clear();
    final now = DateTime.now();
    log.record('Walking', now.subtract(s(20)));
    log.record('Staying', now.subtract(s(10))).alerted = true;
    log.record('Running', now.subtract(s(5)));
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: RosActivityLogScreen())));

    expect(find.text('Walking'), findsWidgets);
    expect(find.byIcon(Icons.warning_amber), findsWidgets); // alert flag
    expect(find.text('3 messages'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Staying'));
    await tester.pump();
    // Only the Staying row is left in the list (counters still show labels).
    expect(find.widgetWithText(ListTile, 'Staying'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Walking'), findsNothing);
    await tester.binding.setSurfaceSize(null);
  });
}
