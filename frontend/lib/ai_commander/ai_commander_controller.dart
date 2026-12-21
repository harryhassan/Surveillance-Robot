import 'dart:async';
import 'package:flutter/foundation.dart';
import '../services/api_service.dart' show ApiException;
import 'ai_actions.dart';
import 'ai_service.dart';
import 'voice_recorder.dart';

/// One request and what came of it.
class AiExchange {
  String query;
  final bool voice;
  final DateTime time;
  AiResult? result;
  List<ActionOutcome> outcomes = const [];
  String? error;
  bool offline = false; // the AI server could not be reached
  AiExchange(this.query, {this.voice = false, DateTime? time})
      : time = time ?? DateTime.now();

  bool get pending => result == null && error == null;
}

/// State and logic of the AI Commander panel (Step 13): text and voice
/// commands → AI server → actions run in the app.
class AiCommanderController extends ChangeNotifier {
  AiCommanderController({
    this.serviceOverride,
    this.runnerOverride,
    VoiceRecorder Function()? recorderFactory,
    Map<String, dynamic> Function()? context,
  })  : _recorderFactory = recorderFactory ?? MicVoiceRecorder.new,
        _context = context ?? buildAiContext;

  static AiCommanderController? _instance;
  static AiCommanderController get instance =>
      _instance ??= AiCommanderController();
  @visibleForTesting
  static set instance(AiCommanderController c) => _instance = c;

  /// Test doubles; null = the real service / runner.
  final AiService? serviceOverride;
  final AiActionRunner? runnerOverride;
  final VoiceRecorder Function() _recorderFactory;
  final Map<String, dynamic> Function() _context;
  AiService get service => serviceOverride ?? AiService.instance;
  AiActionRunner get runner => runnerOverride ?? AiActionRunner();

  static const maxHistory = 20;
  static const maxRecording = Duration(seconds: 10);
  static const minVoiceBytes = 2000; // shorter = nothing was said

  bool open = false;
  bool busy = false;
  bool recording = false;
  double level = 0;
  DateTime? _recordStart;
  final List<AiExchange> history = [];

  VoiceRecorder? _recorder; // created on first use only
  StreamSubscription<double>? _levelSub;
  Timer? _autoStop;
  Timer? _clock;

  Duration get recorded => _recordStart == null
      ? Duration.zero
      : DateTime.now().difference(_recordStart!);

  void toggleOpen() => setOpen(!open);

  void setOpen(bool v) {
    if (open == v) return;
    open = v;
    if (!v && recording) unawaited(cancelRecording());
    notifyListeners();
  }

  void clearHistory() {
    history.clear();
    notifyListeners();
  }

  AiExchange _add(AiExchange e) {
    history.add(e);
    if (history.length > maxHistory) history.removeAt(0);
    busy = true;
    notifyListeners();
    return e;
  }

  Future<void> _finish(AiExchange e, Future<AiResult> call) async {
    try {
      final r = await call;
      if (r.query.isNotEmpty) e.query = r.query; // voice: the transcript
      e.result = r;
      e.outcomes = await runner.run(r.actions);
    } on ApiException catch (err) {
      e.error = err.message;
      e.offline = err.offline;
    } catch (err) {
      e.error = '$err';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Sends a typed command. Ignored while another request is running.
  Future<void> sendText(String text) async {
    final q = text.trim();
    if (q.isEmpty || busy || recording) return;
    final e = _add(AiExchange(q));
    await _finish(e, service.command(q, _context()));
  }

  /// Mic button: start listening, or stop and send.
  Future<void> toggleRecording() =>
      recording ? stopRecording() : startRecording();

  Future<void> startRecording() async {
    if (busy || recording) return;
    final rec = _recorder ??= _recorderFactory();
    if (!rec.supported) {
      _error('Voice works in the Windows desktop app only. Type instead.');
      return;
    }
    try {
      await rec.start();
    } catch (err) {
      _error(err is StateError ? err.message : 'Microphone error: $err');
      return;
    }
    recording = true;
    level = 0;
    _recordStart = DateTime.now();
    _levelSub = rec.level.listen((l) {
      level = l;
      notifyListeners();
    });
    _autoStop = Timer(maxRecording, stopRecording);
    _clock = Timer.periodic(
        const Duration(milliseconds: 250), (_) => notifyListeners());
    notifyListeners();
  }

  void _stopTimers() {
    _autoStop?.cancel();
    _clock?.cancel();
    _levelSub?.cancel();
    _autoStop = _clock = null;
    _levelSub = null;
    recording = false;
    level = 0;
    _recordStart = null;
  }

  Future<void> stopRecording() async {
    if (!recording) return;
    _stopTimers();
    notifyListeners();
    Uint8List? wav;
    try {
      wav = await _recorder!.stop();
    } catch (err) {
      _error('Microphone error: $err');
      return;
    }
    if (wav == null || wav.length < minVoiceBytes) {
      _error("I didn't catch that. Hold on a little longer and speak.");
      return;
    }
    final e = _add(AiExchange('…', voice: true));
    await _finish(e, service.voice(wav, _context()));
  }

  Future<void> cancelRecording() async {
    if (!recording) return;
    _stopTimers();
    notifyListeners();
    try {
      await _recorder?.cancel();
    } catch (_) {}
  }

  void _error(String msg) {
    history.add(AiExchange('', voice: true)..error = msg);
    if (history.length > maxHistory) history.removeAt(0);
    notifyListeners();
  }

  @override
  void dispose() {
    _stopTimers();
    unawaited(_recorder?.dispose());
    super.dispose();
  }
}
