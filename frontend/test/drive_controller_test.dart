import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:surveillance_app/config/drive_limits.dart';
import 'package:surveillance_app/services/drive_controller.dart';
import 'package:surveillance_app/utils/ros_math.dart';

void main() {
  late List<(double, double)> sent;
  late DriveController d;

  setUp(() {
    sent = [];
    d = DriveController(publish: (l, a) => sent.add((l, a)));
  });

  test('computeCommand combines and cancels directions', () {
    expect(computeCommand({DriveDir.forward}, 0.2, 0.8),
        const DriveCommand(0.2, 0));
    expect(computeCommand({DriveDir.forward, DriveDir.left}, 0.2, 0.8),
        const DriveCommand(0.2, 0.8));
    expect(computeCommand({DriveDir.back, DriveDir.right}, 0.2, 0.8),
        const DriveCommand(-0.2, -0.8));
    expect(computeCommand({DriveDir.forward, DriveDir.back}, 0.2, 0.8),
        DriveCommand.zero);
  });

  test('hold sends immediately; release sends exactly one zero', () {
    d.setButton(DriveDir.forward, true);
    expect(sent, [(0.2, 0.0)]);
    d.tick();
    d.tick();
    expect(sent.length, 3);
    d.setButton(DriveDir.forward, false);
    expect(sent.last, (0.0, 0.0));
    final n = sent.length;
    d.tick();
    d.tick();
    expect(sent.length, n, reason: 'idle: no traffic');
  });

  test('idle controller never publishes (does not fight navigation)', () {
    d.tick();
    d.setLimits(linear: 0.5);
    d.dispose();
    expect(sent, isEmpty);
  });

  test('keys and buttons merge', () {
    d.setKeys({DriveDir.forward});
    d.setButton(DriveDir.left, true);
    expect(d.command, const DriveCommand(0.2, 0.8));
    d.setKeys({});
    expect(d.command, const DriveCommand(0, 0.8));
  });

  test('limits are clamped to assignment caps', () {
    d.setLimits(linear: 5, angular: 9);
    expect(d.maxLinear, DriveLimits.maxLinear);
    expect(d.maxAngular, DriveLimits.maxAngular);
    d.setLimits(linear: 0, angular: 0);
    expect(d.maxLinear, DriveLimits.minLinear);
    expect(d.maxAngular, DriveLimits.minAngular);
  });

  test('changing speed while driving updates the command at once', () {
    d.setButton(DriveDir.forward, true);
    d.setLimits(linear: 0.5);
    expect(sent.last, (0.5, 0.0));
  });

  test('STOP always publishes zero', () {
    d.stop();
    expect(sent, [(0.0, 0.0)]);
  });

  test('disconnect while moving: STOP is sent on reconnect', () {
    d.setButton(DriveDir.forward, true);
    d.onConnectionChanged(false);
    expect(d.command, DriveCommand.zero);
    expect(d.pendingReconnectStop, isTrue);
    sent.clear();
    d.onConnectionChanged(true);
    expect(sent, [(0.0, 0.0)]);
    expect(d.pendingReconnectStop, isFalse);
  });

  test('disconnect while idle: nothing sent on reconnect', () {
    d.onConnectionChanged(false);
    d.onConnectionChanged(true);
    expect(sent, isEmpty);
  });

  test('dispose while moving sends STOP', () {
    d.setButton(DriveDir.forward, true);
    d.dispose();
    expect(sent.last, (0.0, 0.0));
  });

  test('yawFromQuaternion', () {
    expect(yawFromQuaternion({'x': 0, 'y': 0, 'z': 0, 'w': 1}), 0);
    final s = math.sin(math.pi / 4), c = math.cos(math.pi / 4);
    expect(yawFromQuaternion({'x': 0, 'y': 0, 'z': s, 'w': c}),
        closeTo(math.pi / 2, 1e-9));
    expect(radToDeg(yawFromQuaternion({'x': 0, 'y': 0, 'z': 1, 'w': 0})).abs(),
        closeTo(180, 1e-9));
  });
}
