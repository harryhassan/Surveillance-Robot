import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../config/app_config.dart';

enum RosStatus { connecting, connected, disconnected }

/// Connection between the Flutter app and rosbridge (running in WSL on port 9090).
///
/// - [subscribe] returns a broadcast stream. rosbridge is subscribed when the
///   first listener attaches and unsubscribed when the last one cancels, so
///   screens just cancel their StreamSubscription in dispose().
/// - Reconnects automatically every 2 s and re-subscribes active topics.
/// - [lastSeen] / [messageCount] feed the Status tab.
class RosBridgeService {
  RosBridgeService._();
  static final RosBridgeService instance = RosBridgeService._();

  /// Explicit override (tests); otherwise the URL comes from AppConfig.
  String? urlOverride;
  String get url => urlOverride ?? AppConfig.instance.rosbridgeUrl;

  final ValueNotifier<RosStatus> status = ValueNotifier(RosStatus.disconnected);
  final ValueNotifier<bool> connected = ValueNotifier(false);
  String? lastError;

  final Map<String, DateTime> lastSeen = {};
  final Map<String, int> messageCount = {};

  WebSocketChannel? _channel;
  int _generation = 0; // ignores callbacks from a replaced channel
  Timer? _retry;
  bool _stopped = false;

  final Map<String, StreamController<Map<String, dynamic>>> _streams = {};
  final Map<String, Map<String, dynamic>> _activeSubs = {};
  final Set<String> _advertised = {};
  final Map<String, Completer<dynamic>> _pendingCalls = {};
  int _callId = 0;

  // ---------------------------------------------------------------- connect

  Future<void> connect() async {
    _stopped = false;
    _retry?.cancel();
    final gen = ++_generation;
    _setStatus(RosStatus.connecting);
    try {
      final ch = WebSocketChannel.connect(Uri.parse(url));
      await ch.ready;
      if (gen != _generation) {
        ch.sink.close();
        return;
      }
      _channel = ch;
      _advertised.clear();
      lastError = null;
      ch.stream.listen(_onMessage,
          onDone: () => _onDisconnect(gen),
          onError: (e) => _onDisconnect(gen, e));
      _setStatus(RosStatus.connected);
      for (final op in _activeSubs.values) {
        _send(op); // re-subscribe after a reconnect
      }
    } catch (e) {
      _onDisconnect(gen, e);
    }
  }

  /// Drop the current connection and connect again (e.g. after the URL changed).
  Future<void> reconnect() async {
    _closeChannel();
    await connect();
  }

  /// Close the connection and stop retrying.
  void disconnect() {
    _stopped = true;
    _retry?.cancel();
    _closeChannel();
    _setStatus(RosStatus.disconnected);
  }

  void _closeChannel() {
    _generation++;
    final ch = _channel;
    _channel = null;
    ch?.sink.close();
    _failPendingCalls('connection closed');
  }

  void _onDisconnect(int gen, [Object? error]) {
    if (gen != _generation) return;
    if (error != null) lastError = error.toString();
    _channel = null;
    _failPendingCalls('connection lost');
    _setStatus(RosStatus.disconnected);
    _retry?.cancel();
    if (!_stopped) _retry = Timer(const Duration(seconds: 2), connect);
  }

  void _setStatus(RosStatus s) {
    status.value = s;
    connected.value = s == RosStatus.connected;
  }

  // ------------------------------------------------------------- subscribe

  /// Returns a stream of [topic] messages. Each call is one subscriber with
  /// its own [throttleMs]; rosbridge gets ONE subscription per topic at the
  /// fastest rate any live subscriber wants. When a subscriber cancels, the
  /// rate relaxes again, and the last one to cancel unsubscribes.
  Stream<Map<String, dynamic>> subscribe(String topic, String type,
      {int throttleMs = 100}) {
    final token = Object();
    StreamSubscription<Map<String, dynamic>>? inner;
    late final StreamController<Map<String, dynamic>> out;
    out = StreamController<Map<String, dynamic>>(
      sync: true,
      onListen: () {
        final source = _streams.putIfAbsent(
            topic, () => StreamController<Map<String, dynamic>>.broadcast());
        inner = source.stream.listen(out.add);
        _addWant(topic, type, token, throttleMs);
      },
      onCancel: () {
        inner?.cancel();
        _removeWant(topic, token);
      },
    );
    return out.stream;
  }

  /// Per topic: the throttle each live subscriber asked for.
  final Map<String, Map<Object, int>> _wants = {};

  static int _fastest(Map<Object, int> w) => w.values.reduce(math.min);

  void _addWant(String topic, String type, Object token, int throttle) {
    final w = _wants.putIfAbsent(topic, () => {});
    final before = w.isEmpty ? null : _fastest(w);
    w[token] = throttle;
    final after = _fastest(w);
    if (before == null) {
      final op = {
        'op': 'subscribe',
        'id': 'sub:$topic',
        'topic': topic,
        'type': type,
        'throttle_rate': after,
        'queue_length': 1,
      };
      _activeSubs[topic] = op;
      if (connected.value) _send(op);
    } else if (after != before) {
      _setThrottle(topic, after);
    }
  }

  void _removeWant(String topic, Object token) {
    final w = _wants[topic];
    if (w == null || w.remove(token) == null) return;
    if (w.isEmpty) {
      _wants.remove(topic);
      _activeSubs.remove(topic);
      if (connected.value) {
        _send({'op': 'unsubscribe', 'id': 'sub:$topic', 'topic': topic});
      }
    } else {
      _setThrottle(topic, _fastest(w));
    }
  }

  /// Same subscription id → rosbridge updates the existing subscription.
  void _setThrottle(String topic, int throttle) {
    final op = _activeSubs[topic];
    if (op == null || op['throttle_rate'] == throttle) return;
    op['throttle_rate'] = throttle;
    if (connected.value) _send(op);
  }

  bool isSubscribed(String topic) => _activeSubs.containsKey(topic);

  /// Throttle rosbridge currently applies to [topic] (null = not subscribed).
  int? effectiveThrottle(String topic) =>
      _activeSubs[topic]?['throttle_rate'] as int?;

  // --------------------------------------------------------------- publish

  void publish(String topic, String type, Map<String, dynamic> msg) {
    if (!connected.value) return;
    if (_advertised.add(topic)) {
      _send({'op': 'advertise', 'topic': topic, 'type': type});
    }
    _send({'op': 'publish', 'topic': topic, 'msg': msg});
  }

  // -------------------------------------------------------------- services

  /// Calls a ROS service through rosbridge, e.g.
  /// `callService('/rosapi/topics')` → `{'topics': [...], 'types': [...]}`.
  Future<Map<String, dynamic>> callService(String service,
      {Map<String, dynamic> args = const {},
      Duration timeout = const Duration(seconds: 5)}) async {
    if (!connected.value) throw StateError('rosbridge not connected');
    final id = 'call:${++_callId}';
    final c = Completer<dynamic>();
    _pendingCalls[id] = c;
    _send({'op': 'call_service', 'id': id, 'service': service, 'args': args});
    try {
      final values = await c.future.timeout(timeout);
      return (values as Map?)?.cast<String, dynamic>() ?? {};
    } finally {
      _pendingCalls.remove(id);
    }
  }

  void _failPendingCalls(String reason) {
    for (final c in _pendingCalls.values) {
      if (!c.isCompleted) c.completeError(StateError(reason));
    }
    _pendingCalls.clear();
  }

  // -------------------------------------------------------------- internals

  void _send(Map<String, dynamic> m) => _channel?.sink.add(jsonEncode(m));

  void _onMessage(dynamic raw) {
    final Map<String, dynamic> m;
    try {
      m = jsonDecode(raw as String) as Map<String, dynamic>;
    } catch (_) {
      return; // ignore malformed frames
    }
    switch (m['op']) {
      case 'publish':
        final topic = m['topic'] as String?;
        if (topic == null) return;
        lastSeen[topic] = DateTime.now();
        messageCount[topic] = (messageCount[topic] ?? 0) + 1;
        final msg = m['msg'];
        if (msg is Map<String, dynamic>) _streams[topic]?.add(msg);
      case 'service_response':
        final c = _pendingCalls[m['id']];
        if (c == null || c.isCompleted) return;
        if (m['result'] == false) {
          c.completeError(StateError('service failed: ${m['values']}'));
        } else {
          c.complete(m['values']);
        }
      case 'status':
        debugPrint('rosbridge ${m['level']}: ${m['msg']}');
    }
  }
}
