import 'dart:async';
import 'package:flutter/foundation.dart';
import '../utils/log_line.dart';

/// The values allowed on /person_activity (INTERFACES.md §2).
const kActivityLabels = ['Walking', 'Running', 'Staying'];

/// One activity *episode*: consecutive identical /person_activity messages
/// merged into one entry (YOLO publishes 1–10 Hz, so per-message entries
/// would be thousands of identical lines).
class ActivityEntry {
  final String label;
  final DateTime start;
  DateTime end;
  int messages = 1;
  bool alerted = false; // staying alert already raised for this episode
  ActivityEntry(this.label, this.start) : end = start;

  Duration get duration => end.difference(start);
  bool get isKnown => kActivityLabels.contains(label);
}

/// A navigation goal seen on /goal_pose (from YOLO, or a map click).
class DispatchGoal {
  final double x, y; // map frame, metres
  final DateTime time;
  const DispatchGoal(this.x, this.y, this.time);
}

enum AlertLevel { info, warning, danger }

class AppAlert {
  final DateTime time;
  final String message;
  final AlertLevel level;
  AppAlert(this.message, {this.level = AlertLevel.warning, DateTime? time})
      : time = time ?? DateTime.now();
}

/// Activity history as episodes; widgets rebuild via ListenableBuilder.
class ActivityLog extends ChangeNotifier {
  static const maxEntries = 2000;

  /// No message for this long ends the episode (person gone / label lost).
  static const gap = Duration(seconds: 2);

  final List<ActivityEntry> entries = [];

  /// Episodes per label (not raw messages).
  final Map<String, int> counts = {};
  int totalMessages = 0;
  bool _wasOngoing = false;

  /// Adds one message; returns the episode it belongs to.
  ActivityEntry record(String rawLabel, DateTime now) {
    final label = rawLabel.trim();
    totalMessages++;
    final last = entries.isEmpty ? null : entries.last;
    final ActivityEntry e;
    if (last != null &&
        last.label == label &&
        now.difference(last.end) <= gap) {
      e = last
        ..end = now
        ..messages += 1;
    } else {
      e = ActivityEntry(label, now);
      entries.add(e);
      if (entries.length > maxEntries) entries.removeAt(0);
      counts[label] = (counts[label] ?? 0) + 1;
    }
    _wasOngoing = true;
    notifyListeners();
    return e;
  }

  /// The episode happening right now, or null if nobody is being reported.
  ActivityEntry? current(DateTime now) {
    if (entries.isEmpty) return null;
    final last = entries.last;
    return now.difference(last.end) <= gap ? last : null;
  }

  /// Called periodically so "person gone" shows up without a new message.
  void tick(DateTime now) {
    final ongoing = current(now) != null;
    if (ongoing != _wasOngoing) {
      _wasOngoing = ongoing;
      notifyListeners();
    }
  }

  void clear() {
    entries.clear();
    counts.clear();
    totalMessages = 0;
    _wasOngoing = false;
    notifyListeners();
  }
}

/// App-lifetime store: survives tab switches (widgets are disposed,
/// this is not). Widgets pre-fill from the stored data in initState and then
/// listen for updates.
class AppState {
  AppState._();
  static final AppState instance = AppState._();

  // ---- Launcher process logs (one list + one stream per process key) ----
  static const maxLogLines = 3000;
  final Map<String, List<String>> launcherLogs = {};
  final Map<String, StreamController<String>> _logStreams = {};

  /// Errors / warnings per process since the last clear (tab badges).
  final Map<String, ValueNotifier<int>> _errors = {};
  final Map<String, ValueNotifier<int>> _warnings = {};
  ValueNotifier<int> errorCount(String key) =>
      _errors.putIfAbsent(key, () => ValueNotifier(0));
  ValueNotifier<int> warningCount(String key) =>
      _warnings.putIfAbsent(key, () => ValueNotifier(0));

  void addLog(String key, String raw) {
    final line = stripAnsi(raw);
    final list = launcherLogs.putIfAbsent(key, () => []);
    list.add(line);
    if (list.length > maxLogLines) {
      list.removeRange(0, list.length - maxLogLines);
    }
    switch (classifyLine(line)) {
      case LogLevel.error:
        errorCount(key).value++;
      case LogLevel.warn:
        warningCount(key).value++;
      default:
    }
    _logStreams[key]?.add(line);
  }

  Stream<String> logStream(String key) => _logStreams
      .putIfAbsent(key, () => StreamController<String>.broadcast())
      .stream;

  void clearLog(String key) {
    launcherLogs[key]?.clear();
    errorCount(key).value = 0;
    warningCount(key).value = 0;
  }

  // ---- Activity ----
  final ActivityLog activity = ActivityLog();

  /// Latest robot goal (shown as the current target on the YOLO tab).
  final ValueNotifier<DispatchGoal?> lastGoal = ValueNotifier(null);

  // ---- Alerts ----
  final List<AppAlert> alerts = [];
  /// Latest alert; listen to show a banner/SnackBar app-wide.
  final ValueNotifier<AppAlert?> latestAlert = ValueNotifier(null);

  static const maxAlerts = 500;

  void raiseAlert(String message, {AlertLevel level = AlertLevel.warning}) {
    final a = AppAlert(message, level: level);
    if (alerts.length >= maxAlerts) alerts.removeAt(0);
    alerts.add(a);
    latestAlert.value = a;
  }
}
