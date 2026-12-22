import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:record/record.dart';
import 'voice_recorder.dart';

class MicVoiceRecorder implements VoiceRecorder {
  final _rec = AudioRecorder();
  String? _path;

  @override
  bool get supported => !kIsWeb;

  @override
  Future<void> start() async {
    if (!await _rec.hasPermission()) {
      throw StateError('No microphone access. Allow it in Windows Settings → '
          'Privacy & security → Microphone (also "Let desktop apps access '
          'your microphone").');
    }
    _path = '${Directory.systemTemp.path}${Platform.pathSeparator}'
        'surveillance_ai_${DateTime.now().millisecondsSinceEpoch}.wav';
    await _rec.start(
      const RecordConfig(
          encoder: AudioEncoder.wav, sampleRate: 16000, numChannels: 1),
      path: _path!,
    );
  }

  @override
  Future<Uint8List?> stop() async {
    final p = await _rec.stop() ?? _path;
    _path = null;
    if (p == null) return null;
    final f = File(p);
    if (!await f.exists()) return null;
    final bytes = await f.readAsBytes();
    unawaited(f.delete().then((_) {}, onError: (_) {}));
    return bytes;
  }

  @override
  Future<void> cancel() async {
    await _rec.cancel();
    _path = null;
  }

  @override
  Stream<double> get level => _rec
      .onAmplitudeChanged(const Duration(milliseconds: 120))
      .map((a) => ((a.current + 60) / 60).clamp(0.0, 1.0));

  @override
  Future<void> dispose() => _rec.dispose();
}
