import 'dart:async';
import 'package:flutter/material.dart';
import '../config/ros_processes.dart';
import '../services/app_state.dart';
import '../services/wsl_service.dart';
import '../utils/proc_state_style.dart';
import '../widgets/console_view.dart';

/// Launcher tab: process cards (left), console (right), and a tab strip
/// to switch between process consoles (bottom).
class RosLauncherScreen extends StatefulWidget {
  const RosLauncherScreen({super.key});
  @override
  State<RosLauncherScreen> createState() => _RosLauncherScreenState();
}

class _RosLauncherScreenState extends State<RosLauncherScreen> {
  final wsl = WslService.instance;
  late String _selected = wsl.processes.first.key;
  Timer? _remoteLogTimer;

  @override
  void initState() {
    super.initState();
    wsl.refreshExternal();
    if (WslService.isRemote) {
      wsl.connectRemoteStatusStream();
      wsl.fetchRemoteLogs(_selected);
      _remoteLogTimer = Timer.periodic(
        const Duration(seconds: 2),
        (_) => wsl.fetchRemoteLogs(_selected),
      );
    }
  }

  @override
  void dispose() {
    _remoteLogTimer?.cancel();
    super.dispose();
  }

  void _select(String key) {
    setState(() => _selected = key);
    if (WslService.isRemote) wsl.fetchRemoteLogs(key);
  }

  @override
  Widget build(BuildContext context) {
    if (!WslService.isSupported) {
      return const Center(
          child: Text('The launcher needs the Windows desktop build '
              '(flutter run -d windows).'));
    }
    final width = MediaQuery.sizeOf(context).width;
    if (width < 700) {
      return Column(children: [
        Expanded(flex: 55, child: _processList(context)),
        const Divider(height: 1),
        Expanded(
          flex: 45,
          child: Column(children: [
            Expanded(
              child: ConsoleView(
                  processKey: _selected, title: wsl.def(_selected).label),
            ),
            _tabStrip(context),
          ]),
        ),
      ]);
    }
    // Slimmer process list on narrow windows so the console keeps room.
    final listWidth = width < 1000 ? 270.0 : 330.0;
    return Row(children: [
      SizedBox(width: listWidth, child: _processList(context)),
      const VerticalDivider(width: 1),
      Expanded(
        child: Column(children: [
          Expanded(
            child: ConsoleView(
                processKey: _selected, title: wsl.def(_selected).label),
          ),
          _tabStrip(context),
        ]),
      ),
    ]);
  }

  // ------------------------------------------------------------ left panel

  Widget _processList(BuildContext context) {
    return Column(children: [
      Expanded(
        child: ListView(
          padding: const EdgeInsets.all(8),
          children: [for (final d in wsl.processes.where((d) => d.showInUi)) _processCard(context, d)],
        ),
      ),
      const Divider(height: 1),
      Padding(
        padding: const EdgeInsets.all(8),
        child: ValueListenableBuilder<bool>(
          valueListenable: wsl.startAllRunning,
          builder: (_, busy, _) => Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
              onPressed: busy ? null : wsl.startAll,
              icon: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.play_arrow),
              label: Text(busy ? 'Starting…' : 'Start All'),
            ),
            FilledButton.tonalIcon(
              onPressed: wsl.stopAll,
              icon: const Icon(Icons.stop),
              label: const Text('Stop All'),
            ),
            IconButton(
              tooltip: 'Refresh (detect processes started outside the app)',
              onPressed: () {
                wsl.refreshExternal();
                if (WslService.isRemote) wsl.fetchRemoteLogs(_selected);
              },
              icon: const Icon(Icons.refresh),
            ),
            if (WslService.isLocal)
              IconButton(
                tooltip: 'Reset generated scripts',
                onPressed: wsl.resetScripts,
                icon: const Icon(Icons.restart_alt),
              ),
          ]),
        ),
      ),
    ]);
  }

  Widget _processCard(BuildContext context, RosProcessDef d) {
    final selected = d.key == _selected;
    return ValueListenableBuilder<ProcState>(
      valueListenable: wsl.state(d.key),
      builder: (context, s, _) {
        final (color, label) = procStateStyle(s);
        final busy = s == ProcState.starting || s == ProcState.stopping;
        final canStop = s == ProcState.running || s == ProcState.external;
        return Card(
          color: selected
              ? Theme.of(context).colorScheme.secondaryContainer
              : null,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _select(d.key),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              child: Row(children: [
                Icon(Icons.circle, size: 12, color: color),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(d.label,
                            style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text(d.description,
                            style: Theme.of(context).textTheme.bodySmall),
                        Text(label,
                            style: TextStyle(fontSize: 12, color: color)),
                      ]),
                ),
                if (busy)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                else if (canStop)
                  IconButton(
                    tooltip: 'Stop',
                    onPressed: () => wsl.stop(d.key),
                    icon: const Icon(Icons.stop_circle_outlined,
                        color: Colors.redAccent),
                  )
                else
                  IconButton(
                    tooltip: 'Start',
                    onPressed: () {
                      _select(d.key);
                      wsl.start(d.key);
                    },
                    icon: const Icon(Icons.play_circle_outline,
                        color: Colors.green),
                  ),
              ]),
            ),
          ),
        );
      },
    );
  }

  // ---------------------------------------------------- bottom tab strip

  Widget _tabStrip(BuildContext context) {
    return Container(
      height: 42,
      color: const Color(0xFF161B22),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        children: [for (final d in wsl.processes.where((d) => d.showInUi)) _tab(d)],
      ),
    );
  }

  Widget _tab(RosProcessDef d) {
    final st = AppState.instance;
    final selected = d.key == _selected;
    return InkWell(
      onTap: () => _select(d.key),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
                width: 2,
                color: selected ? const Color(0xFF79C0FF) : Colors.transparent),
          ),
          color: selected ? const Color(0xFF0D1117) : null,
        ),
        child: Row(children: [
          ValueListenableBuilder<ProcState>(
            valueListenable: wsl.state(d.key),
            builder: (_, s, _) =>
                Icon(Icons.circle, size: 9, color: procStateStyle(s).$1),
          ),
          const SizedBox(width: 6),
          Text(d.key,
              style: TextStyle(
                  fontFamily: 'Consolas',
                  fontSize: 12.5,
                  color: selected ? Colors.white : Colors.white60)),
          _badge(st.errorCount(d.key), const Color(0xFFFF7B72), 'errors'),
          _badge(st.warningCount(d.key), const Color(0xFFF0883E), 'warnings'),
        ]),
      ),
    );
  }

  Widget _badge(ValueNotifier<int> n, Color color, String what) =>
      ValueListenableBuilder<int>(
        valueListenable: n,
        builder: (_, v, _) => v == 0
            ? const SizedBox.shrink()
            : Tooltip(
                message: '$v $what',
                child: Container(
                  margin: const EdgeInsets.only(left: 6),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(v > 999 ? '999+' : '$v',
                      style: TextStyle(fontSize: 11, color: color)),
                ),
              ),
      );
}
