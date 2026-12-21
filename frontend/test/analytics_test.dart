// Step 12: models, ApiService (fake HTTP), ActivityUploader, Database screens.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:surveillance_app/models/analytics.dart';
import 'package:surveillance_app/screens/activity_records_screen.dart';
import 'package:surveillance_app/screens/dashboard_screen.dart';
import 'package:surveillance_app/services/activity_uploader.dart';
import 'package:surveillance_app/services/api_service.dart';
import 'package:surveillance_app/services/app_state.dart';
import 'package:surveillance_app/services/wsl_service.dart';

const base = 'http://api.test/api';

Map<String, dynamic> record(int id,
        {String type = 'Walking', String source = 'demo', double start = 75}) =>
    {
      'activity_id': id,
      'person_id': 10 + id,
      'tracker_id': 3,
      'building_name': 'Library',
      'video_id': 1,
      'video_name': source == 'live' ? 'live_2026-11-19' : 'demo_cam1.mp4',
      'source': source,
      'activity_type': type,
      'activity_date': '2026-11-19',
      'start_time_sec': start,
      'end_time_sec': start + 8.5,
      'duration_sec': 8.5,
      'alerted': type == 'Staying',
    };

List<Map<String, dynamic>> stats(int w, int r, int s) => [
      {'activity_type': 'Walking', 'count': w, 'total_duration_sec': w * 10.0},
      {'activity_type': 'Running', 'count': r, 'total_duration_sec': r * 5.0},
      {'activity_type': 'Staying', 'count': s, 'total_duration_sec': s * 30.0},
    ];

/// A fake Analytics API with [total] records. Logs every request.
MockClient fakeApi(
        {int total = 60,
        List<http.Request>? log,
        bool empty = false,
        bool Function()? online}) =>
    MockClient((req) async {
      if (online != null && !online()) throw http.ClientException('refused');
      log?.add(req);
      final q = req.url.queryParameters;
      Object body;
      switch (req.url.path) {
        case '/api/health':
          body = {
            'ok': true,
            'total_activities': empty ? 0 : total,
            'total_people': empty ? 0 : 25,
            'latest_date': empty ? null : '2026-11-19',
            'has_demo': !empty,
            'has_live': false,
          };
        case '/api/people/by-date':
          body = {'date': q['date'], 'count': 7};
        case '/api/activities/by-date':
          body = stats(5, 2, 3);
        case '/api/activities/by-video':
          body = stats(1, 1, 1);
        case '/api/videos':
          body = [
            {
              'video_id': 1,
              'video_name': 'demo_cam1.mp4',
              'video_date': '2026-11-19',
              'fps': 30.0,
              'source': 'demo',
              'activity_count': 3,
            }
          ];
        case '/api/activities/recent':
          body = [record(1, type: 'Staying'), record(2)];
        case '/api/activities/max-day':
          body = {'date': '2026-11-18', 'count': 42};
        case '/api/activities/all':
          final limit = int.parse(q['limit']!), offset = int.parse(q['offset']!);
          final n = (total - offset).clamp(0, limit);
          body = {
            'total': total,
            'limit': limit,
            'offset': offset,
            'items': [
              for (var i = 0; i < n; i++)
                record(offset + i + 1, type: q['activity'] ?? 'Walking')
            ],
          };
        case '/api/activities/live':
          body = {'activity_id': 1, 'person_id': 1};
          return http.Response(jsonEncode(body), 201);
        default:
          return http.Response('{"detail":"Not Found"}', 404);
      }
      return http.Response(jsonEncode(body), 200);
    });

void main() {
  group('models', () {
    test('dates round-trip', () {
      expect(apiDate(DateTime(2026, 1, 5)), '2026-01-05');
      expect(parseApiDate('2026-11-19'), DateTime(2026, 11, 19));
    });

    test('record start label: clock time for live, offset for video', () {
      final live = ActivityRecord.fromJson(
          record(1, source: 'live', start: 13 * 3600 + 5 * 60 + 9.7));
      expect(live.startLabel, '13:05:09');
      expect(ActivityRecord.fromJson(record(2, start: 75)).startLabel, '+1:15');
    });

    test('LiveActivity JSON: local date and seconds since midnight', () {
      final a = LiveActivity(
        activityType: 'Staying',
        start: DateTime(2026, 11, 19, 10, 0, 1, 500),
        end: DateTime(2026, 11, 19, 10, 0, 9),
        alerted: true,
        trackerId: 99,
      ).toJson();
      expect(a['activity_date'], '2026-11-19');
      expect(a['start_time_sec'], 36001.5);
      expect(a['end_time_sec'], 36009.0);
      expect(a['alerted'], true);
      expect(a['tracker_id'], 99);
    });
  });

  group('ApiService', () {
    test('parses every endpoint and sends the right query', () async {
      final log = <http.Request>[];
      final api = ApiService(client: fakeApi(log: log), baseUrlOverride: base);
      final day = DateTime(2026, 11, 19);
      expect((await api.health()).latestDate, day);
      expect(await api.peopleByDate(day), 7);
      expect(log.last.url.queryParameters['date'], '2026-11-19');
      expect((await api.activitiesByDate(day)).map((s) => s.count), [5, 2, 3]);
      expect((await api.videos()).single.fps, 30.0);
      expect((await api.recent()).first.alerted, true);
      expect((await api.maxDay()).count, 42);
      final page = await api.activities(
          search: ' lib ', activity: 'Running', alerted: true, offset: 25);
      expect(log.last.url.queryParameters, {
        'search': 'lib',
        'activity': 'Running',
        'alerted': 'true',
        'limit': '25',
        'offset': '25',
      });
      expect(page.items.first.activityType, 'Running');
    });

    test('errors: offline, database down, validation detail', () async {
      Future<ApiException> fails(MockClient c) async {
        try {
          await ApiService(client: c, baseUrlOverride: base).health();
        } on ApiException catch (e) {
          return e;
        }
        fail('expected ApiException');
      }

      final off = await fails(MockClient((_) => throw http.ClientException('refused')));
      expect(off.offline, true);
      expect(off.message, contains(base));

      final down = await fails(MockClient((_) async =>
          http.Response('{"detail":"PostgreSQL unreachable: x"}', 503)));
      expect(down.databaseDown, true);
      expect(down.message, 'PostgreSQL unreachable: x');

      final bad = await fails(MockClient((_) async => http.Response(
          '{"detail":[{"msg":"Input should be Walking"}]}', 422)));
      expect(bad.status, 422);
      expect(bad.message, 'Input should be Walking');
    });
  });

  group('ActivityUploader', () {
    late ActivityLog log;
    late DateTime now;
    late List<LiveActivity> posted;
    late Future<void> Function(LiveActivity) post;
    late ActivityUploader up;
    final t0 = DateTime(2026, 11, 19, 12);

    setUp(() {
      log = ActivityLog();
      now = t0;
      posted = [];
      post = (a) async => posted.add(a);
      up = ActivityUploader(
          log: log, post: (a) => post(a), clock: () => now, enabled: () => true);
    });

    /// One message per 0.5 s for [secs] seconds, starting at [now].
    void feed(String label, double secs) {
      for (var t = 0.0; t <= secs; t += 0.5) {
        log.record(label, now);
        now = now.add(const Duration(milliseconds: 500));
      }
      now = now.subtract(const Duration(milliseconds: 500));
    }

    test('sends finished episodes only; one visit = one tracker id', () async {
      feed('Walking', 4);
      up.scan();
      expect(posted, isEmpty, reason: 'still ongoing');
      now = now.add(const Duration(milliseconds: 500));
      feed('Staying', 6); // label change ends Walking
      log.entries.last.alerted = true;
      up.scan();
      await pumpEventQueue();
      expect(posted.map((a) => a.activityType), ['Walking']);

      now = now.add(const Duration(seconds: 3)); // person gone
      up.scan();
      await pumpEventQueue();
      expect(posted.map((a) => a.activityType), ['Walking', 'Staying']);
      expect(posted[1].alerted, true);
      expect(posted[1].trackerId, posted[0].trackerId, reason: 'same visit');

      feed('Running', 2); // a new person later
      now = now.add(const Duration(seconds: 3));
      up.scan();
      await pumpEventQueue();
      expect(posted.length, 3);
      expect(posted[2].trackerId, isNot(posted[0].trackerId));
      expect(up.sent, 3);
      up.scan();
      await pumpEventQueue();
      expect(posted.length, 3, reason: 'never sent twice');
    });

    test('offline: queues, retries after the delay, keeps order', () async {
      var online = false;
      post = (a) async {
        if (!online) throw const ApiException('down');
        posted.add(a);
      };
      feed('Walking', 1);
      now = now.add(const Duration(seconds: 3));
      up.scan();
      await pumpEventQueue();
      feed('Running', 1);
      now = now.add(const Duration(seconds: 3));
      up.scan();
      await pumpEventQueue();
      expect(up.offline, true);
      expect(up.queue.length, 2);

      online = true;
      up.scan(); // before the retry delay: waits
      await pumpEventQueue();
      expect(posted, isEmpty);
      now = now.add(ActivityUploader.retryEvery);
      up.scan();
      await pumpEventQueue();
      expect(posted.map((a) => a.activityType), ['Walking', 'Running']);
      expect(up.offline, false);
      expect(up.queue, isEmpty);
    });

    test('rejected (4xx) episodes are dropped; unknown labels are skipped',
        () async {
      post = (a) async => throw const ApiException('bad', status: 422);
      feed('Dancing', 1);
      now = now.add(const Duration(milliseconds: 500));
      feed('Walking', 1);
      now = now.add(const Duration(seconds: 3));
      up.scan();
      await pumpEventQueue();
      expect(up.dropped, 1);
      expect(up.queue, isEmpty);
    });

    test('disabled in Settings: nothing is queued', () async {
      up = ActivityUploader(
          log: log, post: post, clock: () => now, enabled: () => false);
      feed('Walking', 1);
      now = now.add(const Duration(seconds: 3));
      up.scan();
      await pumpEventQueue();
      expect(posted, isEmpty);
      expect(up.queue, isEmpty);
    });
  });

  group('Database screens', () {
    final original = ApiService.instance;
    setUp(() => WslService.debugNoProcesses = true);
    tearDown(() {
      ApiService.instance = original;
      WslService.debugNoProcesses = false;
    });

    Future<void> pump(WidgetTester tester, Widget w) async {
      await tester.binding.setSurfaceSize(const Size(1400, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(home: w));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('overview shows the 6 cards with API data', (tester) async {
      ApiService.instance = ApiService(client: fakeApi(), baseUrlOverride: base);
      await pump(tester, const DashboardScreen());
      expect(find.text('People on 2026-11-19'), findsOneWidget);
      expect(find.text('7'), findsOneWidget);
      expect(find.text('Activities on 2026-11-19'), findsOneWidget);
      expect(find.text('10 total'), findsOneWidget);
      expect(find.text('Activities by video'), findsOneWidget);
      expect(find.text('Recent activity'), findsOneWidget);
      expect(find.text('Staying · person 11'), findsOneWidget);
      expect(find.text('2026-11-18'), findsOneWidget); // busiest day
      expect(find.text('60'), findsOneWidget); // all records
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Open Activity Records'));
      await tester.pumpAndSettle();
      expect(find.text('1–25 of 60'), findsOneWidget);
    });

    for (final size in const [
      Size(800, 600), Size(1024, 700), Size(1366, 768), Size(1920, 1080)
    ]) {
      testWidgets('cards and table with data fit at $size', (tester) async {
        ApiService.instance =
            ApiService(client: fakeApi(), baseUrlOverride: base);
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(const MaterialApp(home: DashboardScreen()));
        await tester.pump();
        await tester.pump();
        expect(find.textContaining('People on'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'Overview at $size');
        await tester.scrollUntilVisible(find.text('Open Activity Records'), 200,
            scrollable: find
                .descendant(
                    of: find.byType(CustomScrollView),
                    matching: find.byType(Scrollable))
                .first);
        expect(tester.takeException(), isNull, reason: 'scrolled at $size');
        await tester.tap(find.text('Activity Records'));
        await tester.pumpAndSettle();
        expect(find.text('1–25 of 60'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'Records at $size');
      });
    }

    testWidgets('inactive section loads nothing', (tester) async {
      final log = <http.Request>[];
      ApiService.instance =
          ApiService(client: fakeApi(log: log), baseUrlOverride: base);
      await pump(tester, const DashboardScreen(active: false));
      expect(log, isEmpty);
    });

    testWidgets('empty database offers demo data', (tester) async {
      ApiService.instance =
          ApiService(client: fakeApi(empty: true), baseUrlOverride: base);
      await pump(tester, const DashboardScreen());
      expect(find.text('No activity records yet'), findsOneWidget);
      expect(find.text('Load demo data'), findsOneWidget);
    });

    testWidgets('API offline: explains how to start it, then recovers',
        (tester) async {
      var up = false;
      ApiService.instance = ApiService(
          baseUrlOverride: base, client: fakeApi(online: () => up));
      await pump(tester, const DashboardScreen());
      expect(find.text('Analytics API not reachable'), findsOneWidget);
      expect(find.textContaining('setup_wsl.sh'), findsOneWidget);
      up = true;
      await tester.pump(const Duration(seconds: 6)); // auto-retry
      await tester.pump();
      await tester.pump();
      expect(find.text('People on 2026-11-19'), findsOneWidget);
    });

    testWidgets('records: paging and activity filter', (tester) async {
      final log = <http.Request>[];
      ApiService.instance =
          ApiService(client: fakeApi(log: log), baseUrlOverride: base);
      await pump(tester, const Scaffold(body: ActivityRecordsScreen()));
      expect(find.text('1–25 of 60'), findsOneWidget);
      await tester.tap(find.byTooltip('Next page'));
      await tester.pump();
      await tester.pump();
      expect(find.text('26–50 of 60'), findsOneWidget);
      expect(log.last.url.queryParameters['offset'], '25');

      await tester.tap(find.widgetWithText(ChoiceChip, 'Staying'));
      await tester.pump();
      await tester.pump();
      expect(log.last.url.queryParameters['activity'], 'Staying');
      expect(log.last.url.queryParameters['offset'], '0', reason: 'back to page 1');
      expect(find.text('1–25 of 60'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
