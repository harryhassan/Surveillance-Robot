import 'dart:async';
import 'dart:typed_data';
import 'voice_recorder.dart';

class MicVoiceRecorder implements VoiceRecorder {
  @override
  bool get supported => false;

  @override
  Future<void> start() async {
    throw StateError('Voice recording is not available in the web build. Type your command instead.');
  }

  @override
  Future<Uint8List?> stop() async => null;

  @override
  Future<void> cancel() async {}

  @override
  Stream<double> get level => const Stream.empty();

  @override
  Future<void> dispose() async {}
}
