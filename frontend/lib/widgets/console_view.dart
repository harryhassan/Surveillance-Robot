import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/app_state.dart';
import '../services/wsl_service.dart';
import '../utils/log_line.dart';

enum _Filter { all, warnings, errors }

/// Terminal-style view of one process's output from AppState.
/// Colour-coded by level, filterable, with a stdin box.
class ConsoleView extends StatefulWidget {
  final String processKey;
  final String title;
  const ConsoleView({super.key, required this.processKey, required this.title});

  @override
  State<ConsoleView> createState() => _ConsoleViewState();
}

class _ConsoleViewState extends State<ConsoleView> {
  static const _bg = Color(0xFF0D1117);
  static const _bar = Color(0xFF161B22);
  static const _text = Color(0xFFC9D1D9);

  static Color colorFor(LogLevel l) => switch (l) {
        LogLevel.info => const Color(0xFF7EE787),
        LogLevel.warn => const Color(0xFFF0883E),
        LogLevel.error => const Color(0xFFFF7B72),
        LogLevel.launcher => const Color(0xFF79C0FF),
        LogLevel.input => const Color(0xFFD2A8FF),
        LogLevel.debug => const Color(0xFF8B949E),
        LogLevel.plain => _text,
      };

  final _scroll = ScrollController();
  final _search = TextEditingController();
  final _input = TextEditingController();
  StreamSubscription<String>? _sub;
  Timer? _repaint;
  _Filter _filter = _Filter.all;
  bool _follow = true;

  String get _key => widget.processKey;

  @override
  void initState() {
    super.initState();
    _listen();
    _scroll.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(ConsoleView old) {
    super.didUpdateWidget(old);
    if (old.processKey != _key) {
      _follow = true;
      _listen();
    }
  }

  void _listen() {
    _sub?.cancel();
    _sub = AppState.instance.logStream(_key).listen((_) {
      // Batch bursts (Gazebo prints hundreds of lines) into ≤10 rebuilds/s.
      _repaint ??= Timer(const Duration(milliseconds: 100), () {
        _repaint = null;
        if (!mounted) return;
        setState(() {});
        if (_follow) _jumpToEnd();
      });
    });
    _jumpToEnd();
  }

  /// Scrolling up pauses follow; scrolling back to the bottom resumes it.
  void _onScroll() {
    if (!_scroll.hasClients) return;
    final atBottom = _scroll.position.pixels <= 24; // reversed list
    if (atBottom != _follow) setState(() => _follow = atBottom);
  }

  /// The list is reversed, so the newest line is at offset 0.
  void _jumpToEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(0);
      });

  List<String> _visible() {
    final all = AppState.instance.launcherLogs[_key] ?? const <String>[];
    final q = _search.text.trim().toLowerCase();
    if (_filter == _Filter.all && q.isEmpty) return all;
    return all.where((l) {
      if (q.isNotEmpty && !l.toLowerCase().contains(q)) return false;
      final lv = classifyLine(l);
      return switch (_filter) {
        _Filter.all => true,
        _Filter.warnings => lv == LogLevel.warn || lv == LogLevel.error,
        _Filter.errors => lv == LogLevel.error,
      };
    }).toList();
  }

  void _send() {
    final t = _input.text;
    if (t.isEmpty) return;
    WslService.instance.sendInput(_key, t);
    _input.clear();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _repaint?.cancel();
    _scroll.dispose();
    _search.dispose();
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lines = _visible();
    final total = AppState.instance.launcherLogs[_key]?.length ?? 0;
    return Container(
      color: _bg,
      child: Column(children: [
        _header(lines.length, total),
        Expanded(
          child: Stack(children: [
            lines.isEmpty
                ? Center(
                    child: Text(
                        total == 0 ? 'No output yet. Press Start.' : 'No matching lines.',
                        style: const TextStyle(color: Colors.white38)))
                : SelectionArea(
                    // Reversed: newest line at the bottom = scroll offset 0,
                    // so follow mode stays exact even with wrapped lines.
                    child: ListView.builder(
                      controller: _scroll,
                      reverse: true,
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                      itemCount: lines.length,
                      itemBuilder: (_, i) {
                        final line = lines[lines.length - 1 - i];
                        return Text(
                          line,
                          style: TextStyle(
                            fontFamily: 'Consolas',
                            fontSize: 12.5,
                            height: 1.35,
                            color: colorFor(classifyLine(line)),
                          ),
                        );
                      },
                    ),
                  ),
            if (!_follow && lines.isNotEmpty)
              Positioned(
                right: 16,
                bottom: 12,
                child: FloatingActionButton.small(
                  tooltip: 'Follow output',
                  onPressed: () {
                    setState(() => _follow = true);
                    _jumpToEnd();
                  },
                  child: const Icon(Icons.vertical_align_bottom),
                ),
              ),
          ]),
        ),
        _stdinBar(),
      ]),
    );
  }

  /// Wide: one row. Narrow (< 720 px): title + buttons, then filter + search.
  Widget _header(int shown, int total) {
    return Container(
      color: _bar,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: LayoutBuilder(builder: (context, c) {
        final title = Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.terminal, size: 16, color: Colors.white70),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              '${widget.title}  ·  ${shown == total ? '$total' : '$shown / $total'} lines',
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white70),
            ),
          ),
        ]);
        final filters = [_filterButtons(), const SizedBox(width: 8), _searchBox()];
        final actions = _actionButtons();
        if (c.maxWidth >= 720) {
          return Row(children: [
            Expanded(child: title),
            const SizedBox(width: 12),
            ...filters,
            ...actions,
          ]);
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Expanded(child: title), ...actions]),
          const SizedBox(height: 4),
          Row(children: [
            filters[0],
            const SizedBox(width: 8),
            Expanded(child: filters[2]),
          ]),
        ]);
      }),
    );
  }

  Widget _filterButtons() => SegmentedButton<_Filter>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: const [
            ButtonSegment(value: _Filter.all, label: Text('All')),
            ButtonSegment(value: _Filter.warnings, label: Text('Warn+')),
            ButtonSegment(value: _Filter.errors, label: Text('Errors')),
          ],
          selected: {_filter},
          onSelectionChanged: (s) => setState(() => _filter = s.first),
        );

  Widget _searchBox() => SizedBox(
          width: 170,
          height: 34,
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(fontSize: 13, color: _text),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Search',
              prefixIcon: const Icon(Icons.search, size: 18),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      iconSize: 16,
                      onPressed: () => setState(_search.clear),
                      icon: const Icon(Icons.close)),
              border: const OutlineInputBorder(),
            ),
          ),
        );

  List<Widget> _actionButtons() => [
        IconButton(
          tooltip: 'Copy all',
          iconSize: 18,
          color: Colors.white70,
          onPressed: () {
            Clipboard.setData(ClipboardData(
                text: (AppState.instance.launcherLogs[_key] ?? []).join('\n')));
            ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Log copied to clipboard')));
          },
          icon: const Icon(Icons.copy),
        ),
        IconButton(
          tooltip: 'Clear',
          iconSize: 18,
          color: Colors.white70,
          onPressed: () => setState(() => AppState.instance.clearLog(_key)),
          icon: const Icon(Icons.delete_sweep),
        ),
      ];

  Widget _stdinBar() => ValueListenableBuilder<ProcState>(
        valueListenable: WslService.instance.state(_key),
        builder: (_, _, _) => _stdinRow(WslService.instance.isManaged(_key)),
      );

  Widget _stdinRow(bool running) {
    return Container(
      color: _bar,
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
      child: Row(children: [
        const Text('>', style: TextStyle(color: Color(0xFFD2A8FF), fontFamily: 'Consolas')),
        const SizedBox(width: 8),
        Expanded(
          child: TextField(
            controller: _input,
            enabled: running,
            onSubmitted: (_) => _send(),
            style: const TextStyle(fontFamily: 'Consolas', fontSize: 13, color: _text),
            decoration: InputDecoration(
              isDense: true,
              border: InputBorder.none,
              hintText: running
                  ? 'Type input for this process, Enter to send'
                  : 'Input is available while the process is running from the app',
              hintStyle: const TextStyle(color: Colors.white30),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Send',
          iconSize: 18,
          color: Colors.white70,
          onPressed: running ? _send : null,
          icon: const Icon(Icons.send),
        ),
      ]),
    );
  }
}
