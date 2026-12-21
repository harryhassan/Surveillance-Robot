import 'package:flutter/material.dart';
import '../services/activity_uploader.dart';
import '../services/api_service.dart';
import 'start_process_hint.dart';

/// Shown instead of a Database screen when the Analytics API fails:
/// what is wrong, a Start button for the API, and Retry.
class ApiErrorView extends StatelessWidget {
  final ApiException error;
  final VoidCallback onRetry;
  const ApiErrorView({super.key, required this.error, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final (title, message) = error.databaseDown
        ? (
            'PostgreSQL is not running',
            'The Analytics API is up but cannot reach the database. In an '
                'Ubuntu terminal run:  sudo service postgresql start\n'
                '(${error.message})'
          )
        : error.offline
            ? (
                'Analytics API not reachable',
                'Start the Analytics API below (or in the Launcher). '
                    'First time? Run this once in an Ubuntu terminal:\n'
                    'bash frontend/backend/setup_wsl.sh (from the repo root)'
              )
            : ('Analytics API error', error.message);
    return StartProcessHint(
      icon: error.offline ? Icons.cloud_off : Icons.storage,
      title: title,
      topic: ApiService.instance.baseUrl,
      message: message,
      providers: error.offline ? const ['db_api'] : const [],
      onDark: false,
      footer: TextButton.icon(
        onPressed: onRetry,
        icon: const Icon(Icons.refresh),
        label: const Text('Retry (also retries every 5 s)'),
      ),
    );
  }
}

/// App-bar chip: is live activity reaching the database?
class UploadStatusChip extends StatelessWidget {
  const UploadStatusChip({super.key});

  @override
  Widget build(BuildContext context) {
    final up = ActivityUploader.instance;
    return ListenableBuilder(
      listenable: up,
      builder: (context, _) {
        final waiting = up.queue.length;
        final (IconData icon, Color color, String text) = up.offline
            ? (Icons.cloud_off, Colors.orange, '$waiting waiting')
            : waiting > 0
                ? (Icons.cloud_upload, Colors.lightBlue, 'Sending $waiting')
                : (Icons.cloud_done, Colors.green, '${up.sent} saved');
        return Tooltip(
          message: 'Live /person_activity episodes saved to the database '
              'this session: ${up.sent}'
              '${up.dropped > 0 ? '\nRejected: ${up.dropped}' : ''}'
              '${up.lastError != null ? '\nLast error: ${up.lastError}' : ''}',
          child: Chip(
            avatar: Icon(icon, color: color, size: 18),
            label: Text('Live → DB: $text'),
            visualDensity: VisualDensity.compact,
          ),
        );
      },
    );
  }
}

/// Rounded card with a title row, used by the analytics overview.
class DashboardCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final Widget child;
  final Widget? trailing;
  const DashboardCard({
    super.key,
    required this.title,
    required this.icon,
    required this.child,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(icon, size: 20, color: cs.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall),
            ),
            ?trailing,
          ]),
          const SizedBox(height: 10),
          Expanded(child: child),
        ]),
      ),
    );
  }
}

/// Big number with a caption under it.
class BigStat extends StatelessWidget {
  final String value;
  final String caption;
  const BigStat(this.value, this.caption, {super.key});

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            child: Text(value,
                style: Theme.of(context)
                    .textTheme
                    .displaySmall
                    ?.copyWith(fontWeight: FontWeight.bold)),
          ),
          Text(caption,
              style: TextStyle(color: Theme.of(context).colorScheme.outline)),
        ],
      );
}
