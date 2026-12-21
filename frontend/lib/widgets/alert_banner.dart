import 'dart:async';
import 'package:flutter/material.dart';
import '../services/app_state.dart';
import '../utils/activity_style.dart';

/// App-wide banner for the latest alert (intruder staying, robot dispatched,
/// contract problems). Shown on every screen; hides itself after a while.
class AlertBanner extends StatefulWidget {
  const AlertBanner({super.key});
  @override
  State<AlertBanner> createState() => _AlertBannerState();
}

class _AlertBannerState extends State<AlertBanner> {
  final _state = AppState.instance;
  AppAlert? _shown;
  Timer? _hide;

  static Duration showFor(AlertLevel l) => switch (l) {
        AlertLevel.danger => const Duration(seconds: 15),
        AlertLevel.warning => const Duration(seconds: 8),
        AlertLevel.info => const Duration(seconds: 8),
      };

  @override
  void initState() {
    super.initState();
    _state.latestAlert.addListener(_onAlert);
  }

  void _onAlert() {
    final a = _state.latestAlert.value;
    if (a == null) return;
    // A danger alert isn't replaced by a lesser one while it's showing.
    if (_shown != null &&
        _shown!.level == AlertLevel.danger &&
        a.level != AlertLevel.danger) {
      return;
    }
    _hide?.cancel();
    setState(() => _shown = a);
    _hide = Timer(showFor(a.level), _dismiss);
  }

  void _dismiss() {
    _hide?.cancel();
    if (mounted) setState(() => _shown = null);
  }

  @override
  void dispose() {
    _state.latestAlert.removeListener(_onAlert);
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = _shown;
    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      child: a == null
          ? const SizedBox(width: double.infinity)
          : Material(
              color: switch (a.level) {
                AlertLevel.danger => Colors.red.shade800,
                AlertLevel.warning => Colors.orange.shade800,
                AlertLevel.info => Colors.blueGrey.shade700,
              },
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                  child: Row(children: [
                    Icon(
                        switch (a.level) {
                          AlertLevel.danger => Icons.warning_amber,
                          AlertLevel.warning => Icons.navigation,
                          AlertLevel.info => Icons.info_outline,
                        },
                        color: Colors.white),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(a.message,
                          style: const TextStyle(
                              color: Colors.white, fontWeight: FontWeight.w600)),
                    ),
                    Text(formatTime(a.time),
                        style: const TextStyle(color: Colors.white70)),
                    IconButton(
                      tooltip: 'Dismiss',
                      onPressed: _dismiss,
                      icon: const Icon(Icons.close, color: Colors.white),
                    ),
                  ]),
                ),
              ),
            ),
    );
  }
}
