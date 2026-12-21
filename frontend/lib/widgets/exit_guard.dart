import 'dart:ui' show AppExitResponse;
import 'package:flutter/material.dart';
import '../config/ros_processes.dart';
import '../services/wsl_service.dart';
import '../utils/proc_state_style.dart';

enum ExitChoice { stopAll, leaveRunning, cancel }

/// When the window is closed while ROS processes are running in WSL, asks
/// whether to stop them first (otherwise they keep running after the app is
/// gone). Wrap the app shell with it.
class ExitGuard extends StatefulWidget {
  final Widget child;
  const ExitGuard({super.key, required this.child});

  @override
  State<ExitGuard> createState() => _ExitGuardState();
}

class _ExitGuardState extends State<ExitGuard> {
  late final AppLifecycleListener _listener;
  bool _asking = false;

  static bool _isRunning(ProcState s) =>
      s == ProcState.running ||
      s == ProcState.starting ||
      s == ProcState.external;

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(onExitRequested: _onExitRequested);
  }

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }

  Future<AppExitResponse> _onExitRequested() async {
    if (!WslService.isSupported || !mounted) return AppExitResponse.exit;
    final wsl = WslService.instance;
    final running =
        wsl.processes.where((d) => _isRunning(wsl.state(d.key).value)).toList();
    if (running.isEmpty) return AppExitResponse.exit;
    if (_asking) return AppExitResponse.cancel; // dialog already open
    _asking = true;
    try {
      final choice = await showDialog<ExitChoice>(
            context: context,
            builder: (_) => _ExitDialog(running: running),
          ) ??
          ExitChoice.cancel;
      switch (choice) {
        case ExitChoice.cancel:
          return AppExitResponse.cancel;
        case ExitChoice.leaveRunning:
          return AppExitResponse.exit;
        case ExitChoice.stopAll:
          if (!mounted) return AppExitResponse.exit;
          showDialog<void>(
            context: context,
            barrierDismissible: false,
            builder: (_) => const _StoppingDialog(),
          );
          await wsl.stopAll();
          return AppExitResponse.exit;
      }
    } finally {
      _asking = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _ExitDialog extends StatelessWidget {
  final List<RosProcessDef> running;
  const _ExitDialog({required this.running});

  @override
  Widget build(BuildContext context) {
    final wsl = WslService.instance;
    return AlertDialog(
      icon: const Icon(Icons.power_settings_new),
      title: const Text('Stop the ROS processes?'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${running.length} process${running.length == 1 ? ' is' : 'es are'} '
                    'still running in WSL. If you leave them, they keep '
                    'running (and using the CPU/GPU) after the app closes.'),
                const SizedBox(height: 12),
                for (final d in running)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(children: [
                      Icon(Icons.circle,
                          size: 10,
                          color: procStateStyle(wsl.state(d.key).value).$1),
                      const SizedBox(width: 8),
                      Expanded(child: Text(d.label)),
                    ]),
                  ),
              ]),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, ExitChoice.cancel),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, ExitChoice.leaveRunning),
          child: const Text('Leave running'),
        ),
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, ExitChoice.stopAll),
          child: const Text('Stop all and exit'),
        ),
      ],
    );
  }
}

class _StoppingDialog extends StatelessWidget {
  const _StoppingDialog();
  @override
  Widget build(BuildContext context) => const AlertDialog(
        content: Row(children: [
          SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5)),
          SizedBox(width: 16),
          Expanded(
              child: Text('Stopping ROS processes… '
                  '(Gazebo can take a few seconds)')),
        ]),
      );
}
