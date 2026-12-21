import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../config/app_config.dart';
import '../models/analytics.dart';

/// Failure talking to the Analytics API. [status] is null when the server
/// could not be reached at all (not started, wrong URL, timeout).
class ApiException implements Exception {
  final String message;
  final int? status;
  const ApiException(this.message, {this.status});

  bool get offline => status == null;

  /// 503 from the API: it runs, but PostgreSQL doesn't answer.
  bool get databaseDown => status == 503;

  @override
  String toString() => message;
}

/// HTTP client for backend/main.py (FastAPI + PostgreSQL), Step 12.
/// Base URL comes from Settings (default http://localhost:8000/api).
class ApiService {
  ApiService({http.Client? client, this.baseUrlOverride})
      : _client = client ?? http.Client();
  static ApiService instance = ApiService();

  final http.Client _client;
  /// Fixed base URL (tests); null = the one from Settings.
  final String? baseUrlOverride;
  static const timeout = Duration(seconds: 8);

  String get baseUrl => baseUrlOverride ?? AppConfig.instance.apiUrl;

  Future<dynamic> _send(String method, String path,
      {Map<String, String>? query, Object? body}) async {
    final uri = Uri.parse('$baseUrl$path').replace(
        queryParameters: (query == null || query.isEmpty) ? null : query);
    final http.Response res;
    try {
      final req = http.Request(method, uri);
      if (body != null) {
        req.headers['Content-Type'] = 'application/json';
        req.body = jsonEncode(body);
      }
      res = await http.Response.fromStream(
          await _client.send(req).timeout(timeout));
    } on TimeoutException {
      throw ApiException('The Analytics API at $baseUrl did not answer in '
          '${timeout.inSeconds} s.');
    } catch (e) {
      // SocketException / ClientException: nothing listening.
      if (e is ApiException) rethrow;
      throw ApiException("Can't reach the Analytics API at $baseUrl.");
    }
    final text = utf8.decode(res.bodyBytes);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException(_detail(text) ?? 'HTTP ${res.statusCode}',
          status: res.statusCode);
    }
    return text.isEmpty ? null : jsonDecode(text);
  }

  /// FastAPI puts the reason in `detail` (a string, or a validation list).
  static String? _detail(String body) {
    try {
      final d = (jsonDecode(body) as Map)['detail'];
      if (d is String) return d;
      if (d is List && d.isNotEmpty) return (d.first as Map)['msg']?.toString();
    } catch (_) {}
    return null;
  }

  Future<Map<String, dynamic>> _obj(String path, [Map<String, String>? q]) async =>
      (await _send('GET', path, query: q)) as Map<String, dynamic>;

  Future<List<Map<String, dynamic>>> _list(String path,
          [Map<String, String>? q]) async =>
      ((await _send('GET', path, query: q)) as List).cast<Map<String, dynamic>>();

  // ------------------------------------------------------------- reads

  Future<ApiHealth> health() async => ApiHealth.fromJson(await _obj('/health'));

  Future<int> peopleByDate(DateTime date) async =>
      (await _obj('/people/by-date', {'date': apiDate(date)}))['count'] as int;

  Future<List<ActivityStat>> activitiesByDate(DateTime date) async =>
      (await _list('/activities/by-date', {'date': apiDate(date)}))
          .map(ActivityStat.fromJson)
          .toList();

  Future<List<ActivityStat>> activitiesByVideo(int videoId) async =>
      (await _list('/activities/by-video', {'video_id': '$videoId'}))
          .map(ActivityStat.fromJson)
          .toList();

  Future<List<VideoInfo>> videos() async =>
      (await _list('/videos')).map(VideoInfo.fromJson).toList();

  Future<List<ActivityRecord>> recent({int limit = 10}) async =>
      (await _list('/activities/recent', {'limit': '$limit'}))
          .map(ActivityRecord.fromJson)
          .toList();

  Future<RecordPage> activities({
    String search = '',
    String? activity,
    DateTime? date,
    bool? alerted,
    int limit = 25,
    int offset = 0,
  }) async =>
      RecordPage.fromJson(await _obj('/activities/all', {
        if (search.trim().isNotEmpty) 'search': search.trim(),
        'activity': ?activity,
        if (date != null) 'date': apiDate(date),
        if (alerted != null) 'alerted': '$alerted',
        'limit': '$limit',
        'offset': '$offset',
      }));

  Future<MaxActivityDay> maxDay() async =>
      MaxActivityDay.fromJson(await _obj('/activities/max-day'));

  // ------------------------------------------------------------ writes

  Future<void> postLive(LiveActivity a) =>
      _send('POST', '/activities/live', body: a.toJson());

  Future<int> seedDemo() async =>
      ((await _send('POST', '/admin/seed-demo')) as Map)['inserted'] as int;

  Future<int> deleteDemo() async =>
      ((await _send('DELETE', '/admin/demo')) as Map)['removed_videos'] as int;

  @visibleForTesting
  void close() => _client.close();
}
