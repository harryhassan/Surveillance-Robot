import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:record/record.dart';

/// Records one spoken command as 16 kHz mono WAV (what Whisper wants).
/// An interface so widget tests can use a fake microphone.
abstract class VoiceRecorder {
  /// False on platforms without a microphone path (the web build).
  bool get supported;

  /// Starts recording; throws a [StateError] with a readable message if the
  /// microphone can't be used.
  Future<void> start();

  /// Stops and returns the WAV bytes (null if nothing was recorded).
  Future<Uint8List?> stop();

  /// Stops and throws the recording away.
  Future<void> cancel();

  /// 0..1 loudness while recording, for the pulse animation.
  Stream<double> get level;

  Future<void> dispose();
}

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
    await _rec.cancel(); // also deletes the file
    _path = null;
  }

  /// Amplitude is in dBFS (about -60 silent .. 0 loud) → 0..1.
  @override
  Stream<double> get level => _rec
      .onAmplitudeChanged(const Duration(milliseconds: 120))
      .map((a) => ((a.current + 60) / 60).clamp(0.0, 1.0));

  @override
  Future<void> dispose() => _rec.dispose();
}
