import 'dart:async';
import 'dart:convert';
import 'dart:ui' show AppExitResponse;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../config/drive_limits.dart';
import '../config/topics.dart';
import '../services/drive_controller.dart';
import '../services/rosbridge_service.dart';
import '../utils/ros_math.dart';
import '../widgets/hold_button.dart';
import '../widgets/start_process_hint.dart';

/// Manual control: robot camera, odometry readout, hold-to-drive pad,
/// W/A/S/D keyboard, speed sliders.
class RosDriveScreen extends StatefulWidget {
  const RosDriveScreen({super.key});
  @override
  State<RosDriveScreen> createState() => _RosDriveScreenState();
}

class _RosDriveScreenState extends State<RosDriveScreen> {
  final ros = RosBridgeService.instance;
  late final DriveController drive;
  final List<StreamSubscription> _subs = [];
  final _focus = FocusNode(debugLabel: 'drive-keys');
  late final AppLifecycleListener _lifecycle;

  Uint8List? _frame;
  double _x = 0, _y = 0, _yaw = 0;
  double _vMeasured = 0, _wMeasured = 0;
  bool _hasOdom = false;

  static final _keyMap = <LogicalKeyboardKey, DriveDir>{
    LogicalKeyboardKey.keyW: DriveDir.forward,
    LogicalKeyboardKey.arrowUp: DriveDir.forward,
    LogicalKeyboardKey.keyS: DriveDir.back,
    LogicalKeyboardKey.arrowDown: DriveDir.back,
    LogicalKeyboardKey.keyA: DriveDir.left,
    LogicalKeyboardKey.arrowLeft: DriveDir.left,
    LogicalKeyboardKey.keyD: DriveDir.right,
    LogicalKeyboardKey.arrowRight: DriveDir.right,
  };

  @override
  void initState() {
    super.initState();
    drive = DriveController(publish: _publishCmd)..start();
    ros.connected.addListener(_onConnection);
    _focus.addListener(() {
      if (!_focus.hasFocus) drive.setKeys({}); // key-ups can be missed
      setState(() {});
    });
    // Window close: stop the robot before the app exits.
    _lifecycle = AppLifecycleListener(onExitRequested: () async {
      drive.stop();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      return AppExitResponse.exit;
    });

    _subs.add(ros
        .subscribe(Topics.robotCamera.name, Topics.robotCamera.type,
            throttleMs: 100)
        .listen((msg) {
      final data = msg['data'];
      if (data is! String) return;
      try {
        final bytes = base64Decode(data);
        if (mounted) setState(() => _frame = bytes);
      } on FormatException {
        // skip a corrupt frame
      }
    }));
    _subs.add(ros
        .subscribe(Topics.odom.name, Topics.odom.type, throttleMs: 100)
        .listen((msg) {
      final pose = msg['pose']['pose'];
      final twist = msg['twist']['twist'];
      if (!mounted) return;
      setState(() {
        _hasOdom = true;
        _x = (pose['position']['x'] as num).toDouble();
        _y = (pose['position']['y'] as num).toDouble();
        _yaw = yawFromQuaternion(pose['orientation'] as Map);
        _vMeasured = (twist['linear']['x'] as num).toDouble();
        _wMeasured = (twist['angular']['z'] as num).toDouble();
      });
    }));
  }

  void _publishCmd(double lin, double ang) {
    ros.publish(Topics.cmdVel.name, Topics.cmdVel.type, {
      'linear': {'x': lin, 'y': 0.0, 'z': 0.0},
      'angular': {'x': 0.0, 'y': 0.0, 'z': ang},
    });
  }

  void _onConnection() => drive.onConnectionChanged(ros.connected.value);

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e.logicalKey == LogicalKeyboardKey.space) {
      if (e is KeyDownEvent) drive.stop();
      return KeyEventResult.handled;
    }
    if (!_keyMap.containsKey(e.logicalKey)) return KeyEventResult.ignored;
    // Rebuild from the full set of held keys: robust to repeats/ordering.
    final held = HardwareKeyboard.instance.logicalKeysPressed;
    drive.setKeys({
      for (final k in held)
        if (_keyMap[k] != null) _keyMap[k]!
    });
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    ros.connected.removeListener(_onConnection);
    _lifecycle.dispose();
    for (final s in _subs) {
      s.cancel();
    }
    drive.dispose(); // sends a STOP if we were the last one driving
    _focus.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTapDown: (_) => _focus.requestFocus(),
        child: LayoutBuilder(builder: (context, c) {
          final wide = c.maxWidth >= 900;
          final panel = ListenableBuilder(
            listenable: drive,
            builder: (context, _) => _controlPanel(context),
          );
          return wide
              ? Row(children: [
                  Expanded(child: _camera()),
                  SizedBox(
                      width: 360,
                      child: SingleChildScrollView(
                          padding: const EdgeInsets.all(12), child: panel)),
                ])
              : Column(children: [
                  Expanded(child: _camera()),
                  SizedBox(
                      height: c.maxHeight * 0.55,
                      child: SingleChildScrollView(
                          padding: const EdgeInsets.all(12), child: panel)),
                ]);
        }),
      ),
    );
  }

  Widget _camera() => Container(
        color: Colors.black,
        alignment: Alignment.center,
        child: _frame == null
            ? const StartProcessHint(
                icon: Icons.smart_toy,
                title: 'Waiting for the robot camera',
                topic: '/camera/image_raw/compressed',
                message: 'Needs Gazebo with the waffle robot and ROS Bridge.',
                providers: ['rosbridge', 'gazebo'],
              )
            : Image.memory(_frame!, gaplessPlayback: true),
      );

  Widget _controlPanel(BuildContext context) {
    final cmd = drive.command;
    final active = drive.activeDirs;
    return ExcludeFocus(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _disconnectedBanner(),
        _card(context, 'Odometry', [
          if (!_hasOdom)
            const Text('No /odom yet')
          else ...[
            _row('Position', 'x ${_x.toStringAsFixed(2)} m   '
                'y ${_y.toStringAsFixed(2)} m'),
            _row('Heading', '${radToDeg(_yaw).toStringAsFixed(0)}°'),
            _row('Measured', '${_vMeasured.toStringAsFixed(2)} m/s   '
                '${_wMeasured.toStringAsFixed(2)} rad/s'),
          ],
          _row('Command', '${cmd.linear.toStringAsFixed(2)} m/s   '
              '${cmd.angular.toStringAsFixed(2)} rad/s',
              highlight: !cmd.isZero),
        ]),
        const SizedBox(height: 12),
        _pad(active),
        const SizedBox(height: 12),
        _card(context, 'Speed', [
          _slider(
            'Linear',
            drive.maxLinear,
            DriveLimits.minLinear,
            DriveLimits.maxLinear,
            'm/s',
            (v) => drive.setLimits(linear: v),
            hint: drive.maxLinear > DriveLimits.waffleMaxLinear
                ? 'Above real Waffle max (${DriveLimits.waffleMaxLinear} m/s)'
                : null,
          ),
          _slider(
            'Angular',
            drive.maxAngular,
            DriveLimits.minAngular,
            DriveLimits.maxAngular,
            'rad/s',
            (v) => drive.setLimits(angular: v),
            hint: drive.maxAngular > DriveLimits.waffleMaxAngular
                ? 'Above real Waffle max (${DriveLimits.waffleMaxAngular} rad/s)'
                : null,
          ),
        ]),
        const SizedBox(height: 12),
        _keyboardHint(context),
      ]),
    );
  }

  Widget _disconnectedBanner() {
    if (ros.connected.value && !drive.pendingReconnectStop) {
      return const SizedBox.shrink();
    }
    return Card(
      color: Colors.red.shade900,
      child: const Padding(
        padding: EdgeInsets.all(10),
        child: Text(
          'rosbridge disconnected. If the robot was moving it keeps its last '
          'velocity. A STOP will be sent as soon as the connection returns.',
          style: TextStyle(color: Colors.white),
        ),
      ),
    );
  }

  Widget _pad(Set<DriveDir> active) {
    HoldButton b(DriveDir d, IconData i, String t) => HoldButton(
          icon: i,
          tooltip: t,
          active: active.contains(d),
          onChanged: (down) => drive.setButton(d, down),
        );
    const gap = SizedBox(width: 8, height: 8);
    return Column(children: [
      b(DriveDir.forward, Icons.keyboard_arrow_up, 'Forward (W)'),
      gap,
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        b(DriveDir.left, Icons.rotate_left, 'Turn left (A)'),
        gap,
        SizedBox(
          width: 64,
          height: 64,
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
              padding: EdgeInsets.zero,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
            onPressed: drive.stop,
            child: const Text('STOP',
                style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ),
        gap,
        b(DriveDir.right, Icons.rotate_right, 'Turn right (D)'),
      ]),
      gap,
      b(DriveDir.back, Icons.keyboard_arrow_down, 'Back (S)'),
    ]);
  }

  Widget _keyboardHint(BuildContext context) {
    final on = _focus.hasFocus;
    final cs = Theme.of(context).colorScheme;
    return Row(children: [
      Icon(Icons.keyboard, size: 18, color: on ? Colors.green : cs.outline),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          on
              ? 'Keyboard active: hold W/A/S/D or arrows · Space = STOP'
              : 'Click this tab to enable the keyboard',
          style: TextStyle(color: on ? null : cs.outline),
        ),
      ),
    ]);
  }

  Widget _card(BuildContext context, String title, List<Widget> children) =>
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 8),
                ...children,
              ]),
        ),
      );

  Widget _row(String label, String value, {bool highlight = false}) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          SizedBox(width: 84, child: Text(label)),
          Expanded(
            child: Text(value,
                style: TextStyle(
                  fontFeatures: const [FontFeature.tabularFigures()],
                  fontWeight: highlight ? FontWeight.bold : null,
                  color: highlight ? Colors.greenAccent : null,
                )),
          ),
        ]),
      );

  Widget _slider(String label, double value, double min, double max,
          String unit, ValueChanged<double> onChanged,
          {String? hint}) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text(label),
          const Spacer(),
          Text('${value.toStringAsFixed(2)} $unit'),
        ]),
        Slider(
          value: value,
          min: min,
          max: max,
          divisions: ((max - min) / min).round(),
          onChanged: onChanged,
        ),
        if (hint != null)
          Text(hint,
              style: const TextStyle(color: Colors.orange, fontSize: 12)),
      ]);
}
