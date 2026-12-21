import 'dart:async';
import 'package:flutter/foundation.dart';
import '../config/app_config.dart';
import '../models/analytics.dart';
import 'api_service.dart';
import 'app_state.dart';

/// Sends every *finished* /person_activity episode to the Analytics API, so
/// live detections land in PostgreSQL (Step 12, the "ROS → DB bridge").
///
/// - An episode is finished once a different label starts or nobody has been
///   reported for [ActivityLog.gap].
/// - A **visit** (one person) lasts until nobody is reported: consecutive
///   episodes Walking → Staying → Running share one `tracker_id`, so the
///   database counts one person for them.
/// - While the API is offline, episodes wait in a queue (up to [maxQueue])
///   and are retried every [retryEvery].
class ActivityUploader extends ChangeNotifier {
  ActivityUploader({
    ActivityLog? log,
    Future<void> Function(LiveActivity)? post,
    DateTime Function()? clock,
    bool Function()? enabled,
  })  : _log = log ?? AppState.instance.activity,
        _post = post ?? ApiService.instance.postLive,
        _clock = clock ?? DateTime.now,
        _enabled = enabled ?? (() => AppConfig.instance.uploadLiveActivity);
  static final ActivityUploader instance = ActivityUploader();

  static const maxQueue = 500;
  static const retryEvery = Duration(seconds: 10);

  final ActivityLog _log;
  final Future<void> Function(LiveActivity) _post;
  final DateTime Function() _clock;
  final bool Function() _enabled;

  final _done = Expando<bool>('uploaded');
  final List<LiveActivity> queue = [];
  int sent = 0;
  int dropped = 0; // rejected by the API, or queue overflow
  String? lastError;
  bool offline = false;
  DateTime? lastSentAt;

  ActivityEntry? _prev; // last finished episode, for visit grouping
  int? _visitId;
  Timer? _ticker;
  bool _flushing = false;
  DateTime? _retryAt;

  void start() {
    _log.addListener(scan);
    _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) => scan());
  }

  void stop() {
    _log.removeListener(scan);
    _ticker?.cancel();
    _ticker = null;
  }

  /// Queues newly finished episodes, then tries to send the queue.
  void scan() {
    final now = _clock();
    final entries = _log.entries;
    var added = false;
    for (var i = 0; i < entries.length; i++) {
      final e = entries[i];
      if (_done[e] == true) continue;
      final isLast = i == entries.length - 1;
      final finished = !isLast || now.difference(e.end) > ActivityLog.gap;
      if (!finished) break; // later entries can't be finished either
      _done[e] = true;
      final prev = _prev;
      if (prev == null || e.start.difference(prev.end) > ActivityLog.gap) {
        _visitId = e.start.millisecondsSinceEpoch ~/ 1000; // new visit
      }
      _prev = e;
      if (!e.isKnown || !_enabled()) continue;
      queue.add(LiveActivity(
        activityType: e.label,
        start: e.start,
        end: e.end,
        alerted: e.alerted,
        trackerId: _visitId!,
      ));
      if (queue.length > maxQueue) {
        queue.removeAt(0);
        dropped++;
      }
      added = true;
    }
    if (added) notifyListeners();
    final retry = _retryAt;
    if (queue.isNotEmpty && (retry == null || !now.isBefore(retry))) flush();
  }

  /// Sends queued episodes in order; stops at the first connection failure.
  Future<void> flush() async {
    if (_flushing) return;
    _flushing = true;
    try {
      while (queue.isNotEmpty) {
        final a = queue.first;
        try {
          await _post(a);
          queue.removeAt(0);
          sent++;
          lastSentAt = _clock();
          offline = false;
          lastError = null;
          _retryAt = null;
        } on ApiException catch (e) {
          lastError = e.message;
          if (e.offline || e.databaseDown || (e.status ?? 0) >= 500) {
            offline = true; // keep it; try again later
            _retryAt = _clock().add(retryEvery);
            break;
          }
          queue.removeAt(0); // 4xx: the API will never accept it
          dropped++;
        } catch (e) {
          lastError = '$e';
          offline = true;
          _retryAt = _clock().add(retryEvery);
          break;
        }
        notifyListeners();
      }
    } finally {
      _flushing = false;
      notifyListeners();
    }
  }

  @visibleForTesting
  void reset() {
    queue.clear();
    sent = 0;
    dropped = 0;
    lastError = null;
    offline = false;
    lastSentAt = null;
    _prev = null;
    _visitId = null;
    _retryAt = null;
  }
}
