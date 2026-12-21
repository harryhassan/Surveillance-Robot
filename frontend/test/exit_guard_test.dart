import 'dart:ui' show AppExitResponse;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:surveillance_app/services/wsl_service.dart';
import 'package:surveillance_app/widgets/exit_guard.dart';

void main() {
  final wsl = WslService.instance;

  setUp(() {
    WslService.debugNoProcesses = true; // never touch real WSL
    for (final d in wsl.processes) {
      wsl.state(d.key).value = ProcState.stopped;
    }
  });
  tearDown(() {
    for (final d in wsl.processes) {
      wsl.state(d.key).value = ProcState.stopped;
    }
    WslService.debugNoProcesses = false;
  });

  Future<void> pumpGuard(WidgetTester tester) => tester.pumpWidget(
      const MaterialApp(home: ExitGuard(child: Scaffold(body: Text('app')))));

  /// Simulates clicking the window's close button.
  Future<AppExitResponse> requestExit(WidgetTester tester) =>
      tester.binding.handleRequestAppExit();

  testWidgets('nothing running: closes straight away, no dialog',
      (tester) async {
    await pumpGuard(tester);
    expect(await requestExit(tester), AppExitResponse.exit);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('running processes: dialog lists them; Cancel keeps the app open',
      (tester) async {
    await pumpGuard(tester);
    wsl.state('gazebo').value = ProcState.running;
    wsl.state('rosbridge').value = ProcState.external;
    final result = requestExit(tester);
    await tester.pump();
    expect(find.text('Stop the ROS processes?'), findsOneWidget);
    expect(find.text('Gazebo Simulation'), findsOneWidget);
    expect(find.text('ROS Bridge'), findsOneWidget);
    expect(find.textContaining('2 processes are'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(await result, AppExitResponse.cancel);
  });

  testWidgets('Leave running: exits without stopping', (tester) async {
    await pumpGuard(tester);
    wsl.state('mock').value = ProcState.running;
    final result = requestExit(tester);
    await tester.pump();
    expect(find.textContaining('1 process is'), findsOneWidget);
    await tester.tap(find.text('Leave running'));
    await tester.pump();
    expect(await result, AppExitResponse.exit);
    expect(wsl.state('mock').value, ProcState.running);
  });

  testWidgets('Stop all and exit: shows progress, then exits', (tester) async {
    await pumpGuard(tester);
    wsl.state('rosbridge').value = ProcState.running;
    final result = requestExit(tester);
    await tester.pump();
    await tester.tap(find.text('Stop all and exit'));
    await tester.pump();
    expect(find.textContaining('Stopping ROS processes'), findsOneWidget);
    expect(await result, AppExitResponse.exit);
  });
}
