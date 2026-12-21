import 'package:flutter/material.dart';
import '../services/wsl_service.dart';

/// "Nothing here yet" panel: what's missing, which topic, and Start buttons
/// for the launcher processes that would provide it (with live status).
/// Used by every data screen's empty/offline state.
class StartProcessHint extends StatelessWidget {
  final IconData icon;
  final String title;
  final String topic;
  final String message;
  final List<String> providers; // launcher process keys
  final bool onDark;

  /// Extra widget under the buttons (e.g. Retry, Load demo data).
  final Widget? footer;

  const StartProcessHint({
    super.key,
    required this.icon,
    required this.title,
    required this.topic,
    required this.message,
    required this.providers,
    this.onDark = true,
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    final wsl = WslService.instance;
    final fg = onDark ? Colors.white : Theme.of(context).colorScheme.onSurface;
    final muted = fg.withValues(alpha: 0.6);
    // Scrolls instead of overflowing on short windows.
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, color: muted, size: 44),
            const SizedBox(height: 10),
            Text(title,
                textAlign: TextAlign.center,
                style: TextStyle(color: fg, fontSize: 16)),
            const SizedBox(height: 4),
            Text(topic,
                style: TextStyle(
                    color: muted, fontFamily: 'Consolas', fontSize: 12)),
            const SizedBox(height: 10),
            Text(message,
                textAlign: TextAlign.center, style: TextStyle(color: muted)),
            if (WslService.isSupported && providers.isNotEmpty) ...[
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  for (final key in providers)
                    ValueListenableBuilder<ProcState>(
                      valueListenable: wsl.state(key),
                      builder: (_, st, _) {
                        final running = st == ProcState.running ||
                            st == ProcState.external ||
                            st == ProcState.starting;
                        return OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(foregroundColor: fg),
                          onPressed: running ? null : () => wsl.start(key),
                          icon: Icon(
                              running ? Icons.check_circle : Icons.play_arrow,
                              size: 18,
                              color: running ? Colors.green : null),
                          label: Text(running
                              ? '${wsl.def(key).label} running'
                              : 'Start ${wsl.def(key).label}'),
                        );
                      },
                    ),
                ],
              ),
            ],
            if (footer != null) ...[
              const SizedBox(height: 14),
              footer!,
            ],
          ]),
        ),
      ),
    );
  }
}
