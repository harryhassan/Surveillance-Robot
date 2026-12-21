// Opt-in: the Flutter ApiService against a REAL Analytics API + PostgreSQL.
//   $env:RUN_API_TESTS='1'; flutter test test/api_live_test.dart
//   (optional) $env:API_URL='http://localhost:8000/api'
// WARNING: reloads, then removes, the demo data. Live rows are kept; two test
// rows dated 2000-01-01 are added and deleted again.
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:surveillance_app/models/analytics.dart';
import 'package:surveillance_app/services/activity_uploader.dart';
import 'package:surveillance_app/services/api_service.dart';
import 'package:surveillance_app/services/app_state.dart';

void main() {
  final run = Platform.environment['RUN_API_TESTS'] == '1';
  final url = Platform.environment['API_URL'] ?? 'http://localhost:8000/api';
  final api = ApiService(baseUrlOverride: url);
  final testDay = DateTime(2000, 1, 1);

  Future<void> cleanup() async {
    await http.delete(Uri.parse('$url/activities/live?date=2000-01-01'));
  }

  test('demo data: every read endpoint parses', () async {
    expect(await api.seedDemo(), greaterThan(0));
    final h = await api.health();
    expect(h.hasDemo, true);
    final day = h.latestDate!;
    expect(await api.peopleByDate(day), greaterThan(0));
    expect((await api.activitiesByDate(day)).map((s) => s.activityType),
        ['Walking', 'Running', 'Staying']);
    final videos = await api.videos();
    final byVideo = await api.activitiesByVideo(videos.first.id);
    expect(byVideo.fold<int>(0, (t, s) => t + s.count),
        videos.first.activityCount);
    expect((await api.recent(limit: 5)).length, 5);
    final p1 = await api.activities(limit: 10);
    final p2 = await api.activities(limit: 10, offset: 10);
    expect(p1.items.map((r) => r.id).toSet().intersection(
        p2.items.map((r) => r.id).toSet()), isEmpty);
    final staying = await api.activities(activity: 'Staying', limit: 500);
    expect(staying.items.every((r) => r.activityType == 'Staying'), true);
    expect((await api.maxDay()).count, greaterThan(0));
  }, skip: !run);

  test('uploader → API → PostgreSQL: one visit, alert flag kept', () async {
    await cleanup();
    final log = ActivityLog();
    var now = DateTime(2000, 1, 1, 9, 30);
    final up = ActivityUploader(
        log: log, post: api.postLive, clock: () => now, enabled: () => true);
    for (final (label, secs) in [('Walking', 3), ('Staying', 7)]) {
      for (var i = 0; i <= secs * 2; i++) {
        log.record(label, now);
        if (label == 'Staying' && i == 12) log.entries.last.alerted = true;
        now = now.add(const Duration(milliseconds: 500));
      }
    }
    now = now.add(const Duration(seconds: 3));
    up.scan();
    for (var i = 0; i < 50 && up.sent < 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(up.sent, 2, reason: up.lastError ?? '');

    final rows = await api.activities(date: testDay);
    expect(rows.total, 2);
    expect(rows.items.map((r) => r.personId).toSet().length, 1,
        reason: 'same visit = same person');
    final staying = rows.items.firstWhere((r) => r.activityType == 'Staying');
    expect(staying.alerted, true);
    expect(staying.isLive, true);
    expect(staying.startLabel, '09:30:03'); // after 3.5 s of Walking
    expect(await api.peopleByDate(testDay), 1);

    await api.deleteDemo();
    expect((await api.health()).hasDemo, false);
    await cleanup();
  }, skip: !run);

  test('a bad label is rejected with the API\'s reason', () async {
    try {
      await api.postLive(LiveActivity(
          activityType: 'Flying',
          start: DateTime(2000, 1, 1, 1),
          end: DateTime(2000, 1, 1, 1, 0, 1),
          alerted: false,
          trackerId: 1));
      fail('should be rejected');
    } on ApiException catch (e) {
      expect(e.status, 422);
    }
  }, skip: !run);
}
