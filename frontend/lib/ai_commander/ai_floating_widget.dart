import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/wsl_service.dart';
import 'ai_commander_controller.dart';

/// Bottom-bar button that opens / closes the AI Commander panel.
class AiCommanderButton extends StatelessWidget {
  const AiCommanderButton({super.key});

  @override
  Widget build(BuildContext context) {
    final c = AiCommanderController.instance;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => Tooltip(
        message: 'AI Commander: type or say a command',
        child: c.open
            ? FilledButton.icon(
                onPressed: c.toggleOpen,
                icon: Icon(c.recording ? Icons.mic : Icons.auto_awesome),
                label: const Text('AI Commander'),
              )
            : FilledButton.tonalIcon(
                onPressed: c.toggleOpen,
                icon: const Icon(Icons.auto_awesome),
                label: const Text('AI Commander'),
              ),
      ),
    );
  }
}

/// Floating panel over every screen (put it in a Stack above the content).
/// Shows nothing while closed.
class AiCommanderPanel extends StatefulWidget {
  const AiCommanderPanel({super.key});

  @override
  State<AiCommanderPanel> createState() => _AiCommanderPanelState();
}

class _AiCommanderPanelState extends State<AiCommanderPanel> {
  final c = AiCommanderController.instance;
  final _text = TextEditingController();
  final _focus = FocusNode(debugLabel: 'ai-commander');

  static const examples = [
    'Open the map',
    'Start Gazebo',
    'Show the activity records',
    'Is the robot moving?',
    'Go to 1.0, 0.5',
    'Stop the robot',
  ];

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _send([String? text]) {
    final q = text ?? _text.text;
    if (q.trim().isEmpty || c.busy || c.recording) return;
    _text.clear();
    c.sendText(q);
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        if (!c.open) return const SizedBox.shrink();
        return LayoutBuilder(builder: (context, box) {
          final width = (box.maxWidth - 32).clamp(240.0, 420.0);
          final height = (box.maxHeight - 32).clamp(200.0, 480.0);
          return Align(
            alignment: Alignment.bottomRight,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.escape): () =>
                      c.setOpen(false),
                },
                child: Material(
                  elevation: 8,
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  color: Theme.of(context).colorScheme.surfaceContainerHigh,
                  child: SizedBox(
                    width: width,
                    height: height,
                    child: Column(children: [
                      _header(context),
                      const Divider(height: 1),
                      Expanded(child: _history(context)),
                      if (c.busy) const LinearProgressIndicator(minHeight: 2),
                      const Divider(height: 1),
                      _input(context),
                    ]),
                  ),
                ),
              ),
            ),
          );
        });
      },
    );
  }

  Widget _header(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
        child: Row(children: [
          Icon(Icons.auto_awesome,
              color: Theme.of(context).colorScheme.primary, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text('AI Commander',
                style: Theme.of(context).textTheme.titleSmall),
          ),
          if (c.history.isNotEmpty)
            IconButton(
              tooltip: 'Clear history',
              onPressed: c.clearHistory,
              icon: const Icon(Icons.delete_sweep_outlined, size: 20),
            ),
          IconButton(
            tooltip: 'Close (Esc)',
            onPressed: () => c.setOpen(false),
            icon: const Icon(Icons.close, size: 20),
          ),
        ]),
      );

  Widget _history(BuildContext context) {
    if (c.history.isEmpty) {
      return ListView(padding: const EdgeInsets.all(14), children: [
        const Text('Type or say a command. Try:'),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final e in examples)
            ActionChip(label: Text(e), onPressed: () => _send(e)),
        ]),
      ]);
    }
    final items = c.history.reversed.toList(); // newest at the bottom
    return ListView.builder(
      reverse: true,
      padding: const EdgeInsets.all(12),
      itemCount: items.length,
      itemBuilder: (context, i) => _ExchangeTile(items[i]),
    );
  }

  Widget _input(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final secs = c.recorded.inMilliseconds / 1000;
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
      child: Row(children: [
        // Mic: grows with loudness while listening.
        SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: c.recording ? 36 + 12 * c.level : 40,
              height: c.recording ? 36 + 12 * c.level : 40,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: c.recording ? Colors.red : cs.secondaryContainer,
              ),
              child: IconButton(
                padding: EdgeInsets.zero,
                tooltip: c.recording ? 'Stop and send' : 'Speak a command',
                onPressed: c.busy ? null : c.toggleRecording,
                icon: Icon(c.recording ? Icons.stop : Icons.mic,
                    size: 20,
                    color: c.recording ? Colors.white : cs.onSecondaryContainer),
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: c.recording
              ? Text(
                  'Listening… ${secs.toStringAsFixed(0)} s '
                  '(stops at ${AiCommanderController.maxRecording.inSeconds} s). '
                  'Tap ■ to send.',
                  style: const TextStyle(color: Colors.redAccent))
              : TextField(
                  controller: _text,
                  focusNode: _focus,
                  autofocus: true,
                  enabled: !c.busy,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: 'e.g. open the camera',
                    border: OutlineInputBorder(),
                  ),
                ),
        ),
        IconButton(
          tooltip: 'Send',
          onPressed: c.busy || c.recording ? null : _send,
          icon: const Icon(Icons.send),
        ),
      ]),
    );
  }
}

class _ExchangeTile extends StatelessWidget {
  final AiExchange e;
  const _ExchangeTile(this.e);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final r = e.result;
    final muted = TextStyle(color: cs.outline, fontSize: 12);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (e.query.isNotEmpty)
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: cs.primaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(e.voice ? Icons.mic : Icons.keyboard,
                    size: 14, color: cs.onPrimaryContainer),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(e.pending && e.voice ? 'Transcribing…' : e.query,
                      style: TextStyle(color: cs.onPrimaryContainer)),
                ),
              ]),
            ),
          ),
        const SizedBox(height: 6),
        if (e.error != null) ...[
          Text(e.error!, style: const TextStyle(color: Colors.redAccent)),
          if (e.offline && WslService.isSupported)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: OutlinedButton.icon(
                onPressed: () => WslService.instance.start('ai_api'),
                icon: const Icon(Icons.play_arrow, size: 18),
                label: const Text('Start AI Commander'),
              ),
            ),
        ],
        if (r != null) ...[
          Text(r.say),
          for (final o in e.outcomes)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(children: [
                Icon(o.ok ? Icons.check_circle : Icons.error,
                    size: 16, color: o.ok ? Colors.green : Colors.redAccent),
                const SizedBox(width: 6),
                Expanded(child: Text(o.message, style: muted)),
              ]),
            ),
          if (r.warning != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(r.warning!,
                  style: const TextStyle(color: Colors.orange, fontSize: 12)),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
                r.engine == 'groq'
                    ? 'Groq · ${r.model ?? ''}'
                    : (r.engine == null ? '' : 'keyword matching'),
                style: muted),
          ),
        ],
      ]),
    );
  }
}
