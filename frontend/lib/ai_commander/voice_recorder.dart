import 'dart:async';
import 'dart:typed_data';

export 'voice_recorder_stub.dart'
    if (dart.library.io) 'voice_recorder_io.dart';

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
