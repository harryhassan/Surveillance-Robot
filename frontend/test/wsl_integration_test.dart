// Real WSL test of the launcher mechanism (scripts, setsid, stop, stdin).
// Runs only when RUN_WSL_TESTS=1, on Windows with Ubuntu-24.04:
//   $env:RUN_WSL_TESTS=1; flutter test test/wsl_integration_test.dart
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:surveillance_app/config/ros_processes.dart';
import 'package:surveillance_app/services/app_state.dart';
import 'package:surveillance_app/services/wsl_service.dart';

const _marker = 'surv_it_sleeper';
// [s]… so pgrep doesn't match its own bash -c command line.
const _probe = '[s]urv_it_sleeper';

List<RosProcessDef> _defs(_) => const [
      RosProcessDef(
        key: 'dummy',
        label: 'Dummy',
        description: 'echo, read stdin, then sleep in a child process',
        // A child (sleep, renamed) plus a stdin echo: stop must kill both.
        command: "bash -c 'echo hello-from-wsl; echo DOMAIN=\$ROS_DOMAIN_ID; "
            "(exec -a $_marker sleep 300) & read line; echo got:\$line; wait'",
        killPattern: _marker,
      ),
      RosProcessDef(
        key: 'missing',
        label: 'Missing pkg',
        description: 'preflight must fail with a clear message',
        command: 'true',
        killPattern: 'surv_never_matches_anything',
        requiresPackage: 'surv_no_such_package',
        missingHint: 'built in Phase 99',
      ),
    ];

Future<String> _wsl(String cmd) async {
  final r = await Process.run(
      'wsl', ['-d', 'Ubuntu-24.04', '-e', 'bash', '-c', cmd]);
  return '${r.stdout}';
}

Future<void> _waitFor(bool Function() cond, {int seconds = 30}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!cond() && DateTime.now().isBefore(end)) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized(); // rootBundle (bundled mock)
  final enabled =
      Platform.isWindows && Platform.environment['RUN_WSL_TESTS'] == '1';
  final logs = AppState.instance.launcherLogs;
  final svc = WslService(
      definitions: _defs,
      distroOverride: 'Ubuntu-24.04',
      scriptDirName: 'ros2_launcher_test');

  tearDownAll(() async {
    if (!enabled) return;
    await _wsl('pkill -f "$_probe"; rm -rf "\$HOME/ros2_launcher_test"');
  });

  test('start → output → stdin → stop kills the whole process group',
      () async {
    await svc.start('dummy');
    await _waitFor(
        () => (logs['dummy'] ?? []).any((l) => l.contains('hello-from-wsl')));
    expect(logs['dummy'], contains('hello-from-wsl'));
    expect(logs['dummy'], contains('DOMAIN=30'),
        reason: 'ROS env from the generated script');
    expect(svc.state('dummy').value, ProcState.running);
    expect(await _wsl('pgrep -f "$_probe" || true'), isNotEmpty);

    svc.sendInput('dummy', 'ping');
    await _waitFor(() => (logs['dummy'] ?? []).contains('got:ping'));
    expect(logs['dummy'], contains('got:ping'));

    await svc.stop('dummy');
    expect(svc.state('dummy').value, ProcState.stopped);
    expect((await _wsl('pgrep -f "$_probe" || true')).trim(), isEmpty,
        reason: 'child process must be gone');
  }, skip: !enabled, timeout: const Timeout(Duration(seconds: 90)));

  test('process started outside the app shows as external and can be stopped',
      () async {
    // Like Gazebo launched from an Ubuntu terminal.
    await Process.start('wsl', [
      '-d', 'Ubuntu-24.04', '-e', 'bash', '-c',
      'setsid -f bash -c "exec -a $_marker sleep 300" >/dev/null 2>&1'
    ]);
    await Future<void>.delayed(const Duration(seconds: 2));
    await svc.refreshExternal();
    expect(svc.state('dummy').value, ProcState.external);
    await svc.stop('dummy');
    expect((await _wsl('pgrep -f "$_probe" || true')).trim(), isEmpty);
    await svc.refreshExternal();
    expect(svc.state('dummy').value, ProcState.stopped);
  }, skip: !enabled, timeout: const Timeout(Duration(seconds: 90)));

  group('real process definitions', () {
    final real = WslService(
        distroOverride: 'Ubuntu-24.04', scriptDirName: 'ros2_launcher_check');
    tearDownAll(() async {
      if (enabled) await _wsl('rm -rf "\$HOME/ros2_launcher_check"');
    });

    test('all generated scripts pass bash -n', () async {
      // custom_nav fails at preflight, but it writes every script first.
      await real.start('custom_nav');
      await _waitFor(() => real.state('custom_nav').value == ProcState.failed);
      final out = await _wsl(r'cd "$HOME/ros2_launcher_check" && '
          r'for f in *.sh; do bash -n "$f" || echo "BAD $f"; done; ls *.sh | wc -l');
      expect(out, isNot(contains('BAD')));
      // start + stop script per process, plus status.sh
      expect(int.parse(out.trim().split('\n').last.trim()),
          real.processes.length * 2 + 1);
      // The Analytics API's files are copied next to the scripts.
      final files = await _wsl(r'ls "$HOME/ros2_launcher_check"');
      expect(files, allOf(contains('main.py'), contains('setup_local_db.py'),
          contains('mock_ros.py'), contains('ai_server.py'),
          contains('app_schema.json')));
    }, skip: !enabled, timeout: const Timeout(Duration(seconds: 60)));

    test('bundled mock is copied to WSL and runs', () async {
      final out = await _wsl(r'source /opt/ros/jazzy/setup.bash; '
          r'python3 "$HOME/ros2_launcher_check/mock_ros.py" --help | head -1');
      expect(out, contains('usage: mock_ros.py'));
    }, skip: !enabled, timeout: const Timeout(Duration(seconds: 60)));

    test('not-yet-built phases give clear messages', () async {
      expect(
          logs['custom_nav']!.any((l) => l.contains(
              'custom_navigation not found (built in Phase 5)')),
          isTrue);
      await real.start('localization');
      await _waitFor(
          () => real.state('localization').value == ProcState.failed);
      expect(
          logs['localization']!.any((l) =>
              l.contains('sim_world.yaml not found (the map is saved in Phase 3)')),
          isTrue);
    }, skip: !enabled, timeout: const Timeout(Duration(seconds: 60)));
  });

  test('missing ROS package fails fast with a clear message', () async {
    await svc.start('missing');
    await _waitFor(() => svc.state('missing').value == ProcState.failed);
    expect(svc.state('missing').value, ProcState.failed);
    expect(
        logs['missing']!.any((l) =>
            l.contains('surv_no_such_package not found (built in Phase 99)')),
        isTrue);
  }, skip: !enabled, timeout: const Timeout(Duration(seconds: 60)));
}
