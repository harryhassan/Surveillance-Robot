import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

enum DhtConnectionStatus { disabled, connecting, connected, disconnected }

class DhtReading {
  const DhtReading({
    required this.temperatureC,
    required this.humidityPercent,
    required this.receivedAt,
    this.sensorTimestamp,
  });
  final double temperatureC;
  final double humidityPercent;
  final DateTime receivedAt;
  final DateTime? sensorTimestamp;
}

class Dht11Service extends ChangeNotifier {
  Dht11Service._() {
    _ticker = Timer.periodic(
      const Duration(seconds: 1),
      (_) => notifyListeners(),
    );
  }
  static final Dht11Service instance = Dht11Service._();
  static const staleAfter = Duration(seconds: 8);

  DhtConnectionStatus status = DhtConnectionStatus.disabled;
  DhtReading? latest;
  String? lastError;
  String? _url;
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _retry;
  late final Timer _ticker;
  int _generation = 0;

  String? get url => _url;
  bool get isStale =>
      latest != null &&
      DateTime.now().difference(latest!.receivedAt) > staleAfter;

  void configure(String url) {
    final next = url.trim();
    if (_url == next &&
        (next.isEmpty || status != DhtConnectionStatus.disabled)) {
      return;
    }
    _url = next;
    _retry?.cancel();
    _retry = null;
    _closeChannel();
    latest = null;
    lastError = null;
    if (next.isEmpty) {
      status = DhtConnectionStatus.disabled;
      notifyListeners();
      return;
    }
    status = DhtConnectionStatus.connecting;
    notifyListeners();
    connect();
  }

  Future<void> connect() async {
    final endpoint = _url;
    if (endpoint == null || endpoint.isEmpty) return;
    _retry?.cancel();
    final generation = ++_generation;
    status = DhtConnectionStatus.connecting;
    notifyListeners();
    try {
      final channel = WebSocketChannel.connect(Uri.parse(endpoint));
      _channel = channel;
      await channel.ready.timeout(const Duration(seconds: 8));
      if (generation != _generation) {
        channel.sink.close();
        return;
      }
      lastError = null;
      status = DhtConnectionStatus.connected;
      _subscription = channel.stream.listen(
        _onMessage,
        onDone: () => _onDisconnect(generation),
        onError: (Object error) => _onDisconnect(generation, error),
      );
      notifyListeners();
    } catch (error) {
      _onDisconnect(generation, error);
    }
  }

  void _onMessage(dynamic raw) {
    try {
      final decoded = jsonDecode(raw as String);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Expected a JSON object');
      }
      final state = decoded['status']?.toString().toLowerCase();
      if (state == 'starting') {
        lastError = null;
        notifyListeners();
        return;
      }
      if (state != null && state != 'ok') {
        lastError = decoded['error']?.toString() ?? 'Sensor reported $state';
        notifyListeners();
        return;
      }
      final temperature = _number(
        decoded['temperature_c'] ?? decoded['temperature'],
      );
      final humidity = _number(decoded['humidity_pct'] ?? decoded['humidity']);
      if (temperature == null ||
          humidity == null ||
          humidity < 0 ||
          humidity > 100) {
        throw const FormatException('Missing or invalid temperature/humidity');
      }
      latest = DhtReading(
        temperatureC: temperature,
        humidityPercent: humidity,
        receivedAt: DateTime.now(),
        sensorTimestamp: _timestamp(
          decoded['timestamp_utc'] ?? decoded['timestamp'],
        ),
      );
      lastError = null;
      notifyListeners();
    } catch (error) {
      lastError = 'Invalid sensor message: $error';
      notifyListeners();
    }
  }

  static double? _number(dynamic value) {
    if (value is! num) return null;
    final result = value.toDouble();
    return result.isFinite ? result : null;
  }

  static DateTime? _timestamp(dynamic value) {
    if (value is num) {
      return DateTime.fromMillisecondsSinceEpoch(
        value > 100000000000 ? value.toInt() : (value * 1000).toInt(),
        isUtc: true,
      );
    }
    if (value is String) return DateTime.tryParse(value)?.toLocal();
    return null;
  }

  void _onDisconnect(int generation, [Object? error]) {
    if (generation != _generation) return;
    _generation++;
    _channel?.sink.close();
    _channel = null;
    _subscription = null;
    status = DhtConnectionStatus.disconnected;
    if (error != null) lastError = error.toString();
    notifyListeners();
    _retry?.cancel();
    if (_url != null && _url!.isNotEmpty) {
      _retry = Timer(const Duration(seconds: 3), connect);
    }
  }

  void _closeChannel() {
    _generation++;
    _subscription?.cancel();
    _subscription = null;
    _channel?.sink.close();
    _channel = null;
  }

  @override
  void dispose() {
    _ticker.cancel();
    _retry?.cancel();
    _closeChannel();
    super.dispose();
  }
}
