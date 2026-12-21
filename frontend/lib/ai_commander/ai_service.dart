import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../config/app_config.dart';
import '../services/api_service.dart' show ApiException;

/// One action the AI wants the app to perform (see ai_backend/app_schema.json).
class AiAction {
  final String type; // navigate | start_process | stop_process | start_all
  //                    | stop_all | send_goal | stop_robot
  final String? screen;
  final String? process;
  final double? x, y;
  const AiAction(this.type, {this.screen, this.process, this.x, this.y});

  factory AiAction.fromJson(Map<String, dynamic> j) => AiAction(
        j['type'] as String,
        screen: j['screen'] as String?,
        process: j['process'] as String?,
        x: (j['x'] as num?)?.toDouble(),
        y: (j['y'] as num?)?.toDouble(),
      );

  @override
  String toString() => switch (type) {
        'navigate' => 'open $screen',
        'start_process' => 'start $process',
        'stop_process' => 'stop $process',
        'send_goal' => 'goal (${x?.toStringAsFixed(2)}, ${y?.toStringAsFixed(2)})',
        _ => type.replaceAll('_', ' '),
      };
}

/// Answer from POST /ai or /ai/voice.
class AiResult {
  final bool success;
  final String query; // what was typed, or the voice transcript
  final String? engine; // groq | keywords
  final String? model;
  final String say;
  final List<AiAction> actions;
  final String? warning;

  const AiResult({
    required this.success,
    required this.query,
    this.engine,
    this.model,
    required this.say,
    this.actions = const [],
    this.warning,
  });

  factory AiResult.fromJson(Map<String, dynamic> j) => AiResult(
        success: j['success'] as bool? ?? false,
        query: j['query'] as String? ?? '',
        engine: j['engine'] as String?,
        model: j['model'] as String?,
        say: j['say'] as String? ?? '',
        actions: [
          for (final a in (j['actions'] as List? ?? const []))
            if (a is Map<String, dynamic> && a['type'] is String)
              AiAction.fromJson(a)
        ],
        warning: j['warning'] as String?,
      );
}

class AiHealth {
  final bool groqKey;
  final String? model;
  final String? error;
  const AiHealth({required this.groqKey, this.model, this.error});

  factory AiHealth.fromJson(Map<String, dynamic> j) => AiHealth(
        groqKey: j['groq_key'] as bool? ?? false,
        model: j['model'] as String?,
        error: j['error'] as String?,
      );
}

/// HTTP client for ai_backend/ai_server.py (Step 13).
/// Base URL comes from Settings (default http://localhost:5050).
class AiService {
  AiService({http.Client? client, this.baseUrlOverride})
      : _client = client ?? http.Client();
  static AiService instance = AiService();

  final http.Client _client;
  final String? baseUrlOverride;

  /// Groq transcription + LLM can take a few seconds.
  static const timeout = Duration(seconds: 30);

  String get baseUrl => baseUrlOverride ?? AppConfig.instance.aiUrl;

  Future<Map<String, dynamic>> _send(http.BaseRequest req) async {
    final http.Response res;
    try {
      res = await http.Response.fromStream(
          await _client.send(req).timeout(timeout));
    } on TimeoutException {
      throw ApiException('The AI Commander at $baseUrl did not answer in '
          '${timeout.inSeconds} s.');
    } catch (e) {
      throw ApiException("Can't reach the AI Commander at $baseUrl. "
          'Start it in the Launcher.');
    }
    final text = utf8.decode(res.bodyBytes);
    Object? body;
    try {
      body = jsonDecode(text);
    } catch (_) {}
    if (res.statusCode < 200 || res.statusCode >= 300) {
      final detail = body is Map ? body['detail'] : null;
      throw ApiException(
          detail is String
              ? detail
              : (detail is List && detail.isNotEmpty
                  ? '${(detail.first as Map)['msg']}'
                  : 'HTTP ${res.statusCode}'),
          status: res.statusCode);
    }
    if (body is! Map<String, dynamic>) {
      throw ApiException('Unexpected answer from the AI Commander.',
          status: res.statusCode);
    }
    return body;
  }

  Future<AiHealth> health({bool check = false}) async {
    final req = http.Request(
        'GET', Uri.parse('$baseUrl/ai/health${check ? '?check=true' : ''}'));
    return AiHealth.fromJson(await _send(req));
  }

  /// Text command.
  Future<AiResult> command(String query, Map<String, dynamic> context) async {
    final req = http.Request('POST', Uri.parse('$baseUrl/ai'))
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode({'query': query, 'context': context});
    return AiResult.fromJson(await _send(req));
  }

  /// Voice command: a WAV recording, transcribed by Groq Whisper.
  Future<AiResult> voice(Uint8List wav, Map<String, dynamic> context) async {
    final req = http.MultipartRequest('POST', Uri.parse('$baseUrl/ai/voice'))
      ..fields['context'] = jsonEncode(context)
      ..files.add(http.MultipartFile.fromBytes('audio', wav,
          filename: 'command.wav'));
    return AiResult.fromJson(await _send(req));
  }
}
