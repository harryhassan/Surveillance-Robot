import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:surveillance_app/services/app_state.dart';
import 'package:surveillance_app/utils/log_line.dart';
import 'package:surveillance_app/widgets/console_view.dart';

void main() {
  group('classifyLine', () {
    test('ROS 2 levels, with and without a launch prefix', () {
      expect(classifyLine('[INFO] [launch]: All log files can be found below'),
          LogLevel.info);
      expect(
          classifyLine('[rosbridge_websocket-1] [INFO] [1700.1] [rosbridge]: '
              'Rosbridge WebSocket server started on port 9090'),
          LogLevel.info);
      expect(classifyLine('[amcl-2] [WARN] [1700.2] [amcl]: no map yet'),
          LogLevel.warn);
      expect(classifyLine('[planner_node-1] [ERROR] [1700.3] [planner]: no path'),
          LogLevel.error);
      expect(classifyLine('[FATAL] something'), LogLevel.error);
      expect(classifyLine('[DEBUG] x'), LogLevel.debug);
    });

    test('Gazebo levels', () {
      expect(classifyLine('[Err] [Server.cc:123] World not found'),
          LogLevel.error);
      expect(classifyLine('[Wrn] [SDF] deprecated'), LogLevel.warn);
      expect(classifyLine('[Msg] Loading world'), LogLevel.info);
    });

    test('launcher lines, stdin echo, Python crashes, plain text', () {
      expect(classifyLine('[LAUNCHER] Starting ROS Bridge…'), LogLevel.launcher);
      expect(
          classifyLine('[LAUNCHER] ERROR: ROS package custom_navigation not found'),
          LogLevel.error);
      expect(classifyLine('> y'), LogLevel.input);
      expect(classifyLine('Traceback (most recent call last):'), LogLevel.error);
      expect(classifyLine("ModuleNotFoundError: No module named 'ultralytics'"),
          LogLevel.error);
      expect(classifyLine('  File "/x/yolo_node.py", line 3'), LogLevel.plain);
      expect(classifyLine('hello'), LogLevel.plain);
    });
  });

  test('stripAnsi removes colour codes', () {
    expect(stripAnsi('\x1B[32m[INFO]\x1B[0m ok'), '[INFO] ok');
    expect(stripAnsi('\x1B[1;31mred\x1B[0m'), 'red');
    expect(stripAnsi('plain'), 'plain');
  });

  test('AppState strips ANSI and counts errors/warnings; clear resets', () {
    final st = AppState.instance;
    st.addLog('t', '\x1B[31m[ERROR] boom\x1B[0m');
    st.addLog('t', '[WARN] careful');
    st.addLog('t', '[INFO] fine');
    expect(st.launcherLogs['t']!.first, '[ERROR] boom');
    expect(st.errorCount('t').value, 1);
    expect(st.warningCount('t').value, 1);
    st.clearLog('t');
    expect(st.launcherLogs['t'], isEmpty);
    expect(st.errorCount('t').value, 0);
  });

  testWidgets('ConsoleView filters and searches', (tester) async {
    final st = AppState.instance;
    st.clearLog('c');
    st.addLog('c', '[INFO] node started');
    st.addLog('c', '[WARN] low rate');
    st.addLog('c', '[ERROR] crashed');
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
                width: 1200,
                child: ConsoleView(processKey: 'c', title: 'Test')))));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('[INFO] node started'), findsOneWidget);

    await tester.tap(find.text('Errors'));
    await tester.pump();
    expect(find.text('[INFO] node started'), findsNothing);
    expect(find.text('[WARN] low rate'), findsNothing);
    expect(find.text('[ERROR] crashed'), findsOneWidget);

    await tester.tap(find.text('All'));
    await tester.enterText(find.widgetWithText(TextField, 'Search'), 'rate');
    await tester.pump();
    expect(find.text('[WARN] low rate'), findsOneWidget);
    expect(find.text('[ERROR] crashed'), findsNothing);
    expect(find.textContaining('1 / 3 lines'), findsOneWidget);
  });
}
