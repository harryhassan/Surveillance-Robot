import 'dart:async';
import 'package:flutter/foundation.dart';
import '../config/drive_limits.dart';

enum DriveDir { forward, back, left, right }

class DriveCommand {
  final double linear; // m/s
  final double angular; // rad/s
  const DriveCommand(this.linear, this.angular);
  static const zero = DriveCommand(0, 0);
  bool get isZero => linear == 0 && angular == 0;
  @override
  bool operator ==(Object other) =>
      other is DriveCommand &&
      other.linear == linear &&
      other.angular == angular;
  @override
  int get hashCode => Object.hash(linear, angular);
}

/// Combine pressed directions into a velocity command.
/// Forward+Left gives an arc; opposite keys cancel out.
DriveCommand computeCommand(
    Set<DriveDir> dirs, double maxLinear, double maxAngular) {
  double axis(DriveDir pos, DriveDir neg) =>
      (dirs.contains(pos) ? 1.0 : 0.0) - (dirs.contains(neg) ? 1.0 : 0.0);
  final lin = axis(DriveDir.forward, DriveDir.back) * maxLinear;
  final ang = axis(DriveDir.left, DriveDir.right) * maxAngular;
  return DriveCommand(lin == 0 ? 0 : lin, ang == 0 ? 0 : ang); // no -0.0
}

/// Manual-drive logic (no widgets, so it can be unit-tested).
///
/// - Hold-to-drive: the robot moves only while a button or key is held.
/// - Re-sends the command every [period] while moving.
/// - Sends one zero command when motion stops.
/// - If rosbridge drops while moving, the Gazebo robot keeps its last
///   velocity, so a STOP is sent as soon as the connection comes back.
/// - Never sends anything while idle, so it doesn't fight the navigation
///   controller when that is driving.
class DriveController extends ChangeNotifier {
  DriveController({
    required this.publish,
    this.period = const Duration(milliseconds: 100),
  });

  final void Function(double linear, double angular) publish;
  final Duration period;

  double _maxLinear = DriveLimits.defaultLinear;
  double _maxAngular = DriveLimits.defaultAngular;
  double get maxLinear => _maxLinear;
  double get maxAngular => _maxAngular;

  final Set<DriveDir> _buttons = {};
  Set<DriveDir> _keys = {};
  DriveCommand _command = DriveCommand.zero;
  DriveCommand get command => _command;
  Set<DriveDir> get activeDirs => {..._buttons, ..._keys};

  bool _lastSentNonZero = false;
  bool _stopOnReconnect = false;
  bool get pendingReconnectStop => _stopOnReconnect;
  Timer? _timer;

  void start() {
    _timer?.cancel();
    _timer = Timer.periodic(period, (_) => tick());
  }

  /// Re-send while moving (called by the timer).
  void tick() {
    if (!_command.isZero) _send(_command);
  }

  void setButton(DriveDir dir, bool down) {
    final changed = down ? _buttons.add(dir) : _buttons.remove(dir);
    if (changed) _recompute();
  }

  void setKeys(Set<DriveDir> keys) {
    if (setEquals(keys, _keys)) return;
    _keys = Set.of(keys);
    _recompute();
  }

  void setLimits({double? linear, double? angular}) {
    if (linear != null) {
      _maxLinear =
          linear.clamp(DriveLimits.minLinear, DriveLimits.maxLinear).toDouble();
    }
    if (angular != null) {
      _maxAngular = angular
          .clamp(DriveLimits.minAngular, DriveLimits.maxAngular)
          .toDouble();
    }
    _recompute(force: true);
  }

  /// Explicit STOP: always publishes zero, even when idle.
  void stop() {
    _buttons.clear();
    _keys = {};
    _command = DriveCommand.zero;
    _send(DriveCommand.zero);
    notifyListeners();
  }

  void onConnectionChanged(bool connected) {
    if (!connected) {
      if (_lastSentNonZero || !_command.isZero) _stopOnReconnect = true;
      _buttons.clear();
      _keys = {};
      _command = DriveCommand.zero;
      notifyListeners();
    } else if (_stopOnReconnect) {
      _stopOnReconnect = false;
      _send(DriveCommand.zero);
      notifyListeners();
    }
  }

  void _recompute({bool force = false}) {
    final next = computeCommand(activeDirs, _maxLinear, _maxAngular);
    if (next == _command && !force) return;
    final wasMoving = !_command.isZero;
    _command = next;
    // Send right away (no waiting for the next tick); one zero on release.
    if (!next.isZero || wasMoving || _lastSentNonZero) _send(next);
    notifyListeners();
  }

  void _send(DriveCommand c) {
    publish(c.linear, c.angular);
    _lastSentNonZero = !c.isZero;
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (_lastSentNonZero) _send(DriveCommand.zero);
    super.dispose();
  }
}
