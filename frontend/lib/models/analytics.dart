/// JSON models for the Analytics API (backend/main.py, Step 12).
library;

/// `2026-11-19` ↔ a local DateTime at midnight.
DateTime parseApiDate(String s) {
  final p = s.split('-').map(int.parse).toList();
  return DateTime(p[0], p[1], p[2]);
}

String apiDate(DateTime d) => '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime? _date(Object? v) => v == null ? null : parseApiDate(v as String);
double _d(Object? v) => (v as num?)?.toDouble() ?? 0;

class ApiHealth {
  final int totalActivities;
  final int totalPeople;
  final DateTime? latestDate;
  final bool hasDemo;
  final bool hasLive;

  const ApiHealth({
    required this.totalActivities,
    required this.totalPeople,
    this.latestDate,
    this.hasDemo = false,
    this.hasLive = false,
  });

  bool get isEmpty => totalActivities == 0;

  factory ApiHealth.fromJson(Map<String, dynamic> j) => ApiHealth(
        totalActivities: j['total_activities'] as int,
        totalPeople: j['total_people'] as int,
        latestDate: _date(j['latest_date']),
        hasDemo: j['has_demo'] as bool? ?? false,
        hasLive: j['has_live'] as bool? ?? false,
      );
}

/// Count + total time for one label (Walking / Running / Staying).
class ActivityStat {
  final String activityType;
  final int count;
  final double totalDurationSec;
  const ActivityStat(this.activityType, this.count, this.totalDurationSec);

  factory ActivityStat.fromJson(Map<String, dynamic> j) => ActivityStat(
      j['activity_type'] as String, j['count'] as int, _d(j['total_duration_sec']));
}

class VideoInfo {
  final int id;
  final String name;
  final DateTime date;
  final double? fps;
  final String source; // demo | live | video
  final int activityCount;

  const VideoInfo({
    required this.id,
    required this.name,
    required this.date,
    this.fps,
    required this.source,
    required this.activityCount,
  });

  factory VideoInfo.fromJson(Map<String, dynamic> j) => VideoInfo(
        id: j['video_id'] as int,
        name: j['video_name'] as String,
        date: parseApiDate(j['video_date'] as String),
        fps: (j['fps'] as num?)?.toDouble(),
        source: j['source'] as String,
        activityCount: j['activity_count'] as int,
      );
}

class ActivityRecord {
  final int id;
  final int personId;
  final int trackerId;
  final String buildingName;
  final int videoId;
  final String videoName;
  final String source;
  final String activityType;
  final DateTime date;
  final double startTimeSec;
  final double endTimeSec;
  final double durationSec;
  final bool alerted;

  const ActivityRecord({
    required this.id,
    required this.personId,
    required this.trackerId,
    required this.buildingName,
    required this.videoId,
    required this.videoName,
    required this.source,
    required this.activityType,
    required this.date,
    required this.startTimeSec,
    required this.endTimeSec,
    required this.durationSec,
    required this.alerted,
  });

  bool get isLive => source == 'live';

  /// Live rows: clock time of day. Recorded videos: offset into the video.
  String get startLabel {
    final s = startTimeSec.floor();
    String two(int n) => n.toString().padLeft(2, '0');
    if (isLive) return '${two(s ~/ 3600 % 24)}:${two(s ~/ 60 % 60)}:${two(s % 60)}';
    return '+${s ~/ 60}:${two(s % 60)}';
  }

  factory ActivityRecord.fromJson(Map<String, dynamic> j) => ActivityRecord(
        id: j['activity_id'] as int,
        personId: j['person_id'] as int,
        trackerId: j['tracker_id'] as int,
        buildingName: j['building_name'] as String,
        videoId: j['video_id'] as int,
        videoName: j['video_name'] as String,
        source: j['source'] as String,
        activityType: j['activity_type'] as String,
        date: parseApiDate(j['activity_date'] as String),
        startTimeSec: _d(j['start_time_sec']),
        endTimeSec: _d(j['end_time_sec']),
        durationSec: _d(j['duration_sec']),
        alerted: j['alerted'] as bool? ?? false,
      );
}

class RecordPage {
  final int total;
  final int limit;
  final int offset;
  final List<ActivityRecord> items;
  const RecordPage(this.total, this.limit, this.offset, this.items);

  factory RecordPage.fromJson(Map<String, dynamic> j) => RecordPage(
        j['total'] as int,
        j['limit'] as int,
        j['offset'] as int,
        [
          for (final e in j['items'] as List)
            ActivityRecord.fromJson(e as Map<String, dynamic>)
        ],
      );
}

class MaxActivityDay {
  final DateTime? date;
  final int count;
  const MaxActivityDay(this.date, this.count);

  factory MaxActivityDay.fromJson(Map<String, dynamic> j) =>
      MaxActivityDay(_date(j['date']), j['count'] as int);
}

/// One finished live episode, as sent to `POST /activities/live`.
class LiveActivity {
  final String activityType;
  final DateTime start;
  final DateTime end;
  final bool alerted;

  /// Visit id: the same for consecutive episodes of one person (until nobody
  /// is reported for a while). Seconds since epoch of the visit start.
  final int trackerId;

  const LiveActivity({
    required this.activityType,
    required this.start,
    required this.end,
    required this.alerted,
    required this.trackerId,
  });

  Map<String, dynamic> toJson() {
    final midnight = DateTime(start.year, start.month, start.day);
    final s = start.difference(midnight).inMilliseconds / 1000;
    final e = s + end.difference(start).inMilliseconds / 1000;
    return {
      'activity_type': activityType,
      'activity_date': apiDate(start),
      'start_time_sec': s,
      'end_time_sec': e,
      'alerted': alerted,
      'tracker_id': trackerId,
    };
  }
}
