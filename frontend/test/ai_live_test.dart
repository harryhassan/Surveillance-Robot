// Opt-in: the app's AiService against the REAL AI Commander server.
//   $env:RUN_AI_TESTS='1'; flutter test test/ai_live_test.dart
//   (optional) $env:AI_URL='http://localhost:5050'
// Works with or without a Groq key: without one the server uses keyword
// matching, with one it uses the LLM (the same commands must still work).
// Read-only: actions are parsed and checked, not executed.
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:surveillance_app/ai_commander/ai_service.dart';
import 'package:surveillance_app/services/api_service.dart' show ApiException;

void main() {
  final run = Platform.environment['RUN_AI_TESTS'] == '1';
  final ai = AiService(
      baseUrlOverride: Platform.environment['AI_URL'] ?? 'http://localhost:5050');
  final ctx = {'screen': 'ros_drive', 'rosbridge_connected': true};

  test('health answers', () async {
    final h = await ai.health();
    // ignore: avoid_print
    print('Groq key: ${h.groqKey}');
  }, skip: !run);

  for (final (query, type, field) in [
    ('open the map', 'navigate', 'ros_map'),
    ('show me the activity records', 'navigate', 'activity_records'),
    ('start gazebo', 'start_process', 'gazebo'),
    ('stop the robot', 'stop_robot', null),
  ]) {
    test('"$query" → $type', () async {
      final r = await ai.command(query, ctx);
      // ignore: avoid_print
      print('  [${r.engine}] say: ${r.say}  actions: ${r.actions}');
      expect(r.success, true);
      final a = r.actions.firstWhere((a) => a.type == type,
          orElse: () => fail('no $type in ${r.actions}'));
      if (field != null) expect(a.screen ?? a.process, field);
    }, skip: !run);
  }

  test('goal with coordinates', () async {
    final r = await ai.command('drive to 1.5, -0.5', ctx);
    final g = r.actions.firstWhere((a) => a.type == 'send_goal');
    expect((g.x, g.y), (1.5, -0.5));
  }, skip: !run);

  test('voice: 503 without a key, a transcript with one', () async {
    final h = await ai.health();
    final silence = Uint8List(32044); // 1 s of 16 kHz mono silence + header
    _wavHeader(silence, 32000);
    try {
      final r = await ai.voice(silence, ctx);
      expect(h.groqKey, true, reason: 'server accepted voice without a key');
      // ignore: avoid_print
      print('  silence transcribed as: "${r.query}"');
    } on ApiException catch (e) {
      expect(h.groqKey, false, reason: 'voice failed with a key: ${e.message}');
      expect(e.status, 503);
    }
  }, skip: !run);
}

void _wavHeader(Uint8List b, int dataLen) {
  final d = ByteData.sublistView(b);
  void s(int o, String t) {
    for (var i = 0; i < 4; i++) {
      d.setUint8(o + i, t.codeUnitAt(i));
    }
  }

  s(0, 'RIFF');
  d.setUint32(4, 36 + dataLen, Endian.little);
  s(8, 'WAVE');
  s(12, 'fmt ');
  d.setUint32(16, 16, Endian.little);
  d.setUint16(20, 1, Endian.little); // PCM
  d.setUint16(22, 1, Endian.little); // mono
  d.setUint32(24, 16000, Endian.little);
  d.setUint32(28, 32000, Endian.little);
  d.setUint16(32, 2, Endian.little);
  d.setUint16(34, 16, Endian.little);
  s(36, 'data');
  d.setUint32(40, dataLen, Endian.little);
}
