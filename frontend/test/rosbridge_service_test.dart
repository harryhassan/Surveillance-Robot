import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:surveillance_app/config/app_config.dart';
import 'package:surveillance_app/config/ros_processes.dart';
import 'package:surveillance_app/services/app_state.dart';
import 'package:surveillance_app/services/rosbridge_service.dart';

/// Minimal fake rosbridge: records ops from the client, can push messages.
class FakeRosbridge {
  late HttpServer _server;
  WebSocket? socket;
  final ops = <Map<String, dynamic>>[];
  final _opCtrl = StreamController<Map<String, dynamic>>.broadcast();
  final _connections = StreamController<void>.broadcast();

  int get port => _server.port;
  Stream<void> get onConnection => _connections.stream;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((req) async {
      final ws = await WebSocketTransformer.upgrade(req);
      socket = ws;
      _connections.add(null);
      ws.listen((data) {
        final m = jsonDecode(data as String) as Map<String, dynamic>;
        ops.add(m);
        _opCtrl.add(m);
        if (m['op'] == 'call_service') {
          ws.add(jsonEncode({
            'op': 'service_response',
            'id': m['id'],
            'service': m['service'],
            'result': true,
            'values': {'topics': ['/odom', '/scan']},
          }));
        }
      });
    });
  }

  Future<Map<String, dynamic>> nextOp(String op) =>
      _opCtrl.stream.firstWhere((m) => m['op'] == op).timeout(
          const Duration(seconds: 3));

  void push(String topic, Map<String, dynamic> msg) =>
      socket!.add(jsonEncode({'op': 'publish', 'topic': topic, 'msg': msg}));

  int count(String op, String topic) =>
      ops.where((m) => m['op'] == op && m['topic'] == topic).length;

  Future<void> stop() => _server.close(force: true);
}

Future<void> waitFor(bool Function() cond) async {
  for (var i = 0; i < 100 && !cond(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(cond(), isTrue);
}

void main() {
  late FakeRosbridge server;
  final ros = RosBridgeService.instance;

  setUp(() async {
    server = FakeRosbridge();
    await server.start();
    ros.urlOverride = 'ws://127.0.0.1:${server.port}';
    final connected = server.onConnection.first;
    await ros.reconnect();
    await connected;
    expect(ros.status.value, RosStatus.connected);
  });

  tearDown(() async {
    ros.disconnect();
    await server.stop();
  });

  test('two listeners share one subscription; unsubscribe after the last',
      () async {
    final a = ros.subscribe('/odom', 'nav_msgs/msg/Odometry').listen((_) {});
    final b = ros.subscribe('/odom', 'nav_msgs/msg/Odometry').listen((_) {});
    await server.nextOp('subscribe');
    await a.cancel();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(server.count('unsubscribe', '/odom'), 0);
    await b.cancel();
    await server.nextOp('unsubscribe');
    expect(server.count('subscribe', '/odom'), 1);
    expect(ros.isSubscribed('/odom'), isFalse);
  });

  test('faster second listener tightens throttle on the same id', () async {
    final a = ros
        .subscribe('/scan', 'sensor_msgs/msg/LaserScan', throttleMs: 2000)
        .listen((_) {});
    await server.nextOp('subscribe');
    final b = ros
        .subscribe('/scan', 'sensor_msgs/msg/LaserScan', throttleMs: 100)
        .listen((_) {});
    final again = await server.nextOp('subscribe');
    expect(again['throttle_rate'], 100);
    expect(again['id'], 'sub:/scan');
    await a.cancel();
    await b.cancel();
  });

  test('throttle relaxes when the fast subscriber leaves (no lingering cost)',
      () async {
    final slow = ros
        .subscribe('/odom', 'nav_msgs/msg/Odometry', throttleMs: 200)
        .listen((_) {});
    await server.nextOp('subscribe');
    final fast = ros
        .subscribe('/odom', 'nav_msgs/msg/Odometry', throttleMs: 0)
        .listen((_) {});
    expect((await server.nextOp('subscribe'))['throttle_rate'], 0);
    expect(ros.effectiveThrottle('/odom'), 0);

    await fast.cancel(); // e.g. leaving the Status tab
    final relaxed = await server.nextOp('subscribe');
    expect(relaxed['throttle_rate'], 200);
    expect(relaxed['id'], 'sub:/odom');
    expect(ros.effectiveThrottle('/odom'), 200);

    await slow.cancel();
    await server.nextOp('unsubscribe');
    expect(ros.effectiveThrottle('/odom'), isNull);
  });

  test('each subscriber gets every message on a shared topic', () async {
    final a = <String>[], b = <String>[];
    final sa = ros
        .subscribe('/nav_status', 'std_msgs/msg/String')
        .listen((m) => a.add('${m['data']}'));
    final sb = ros
        .subscribe('/nav_status', 'std_msgs/msg/String')
        .listen((m) => b.add('${m['data']}'));
    await server.nextOp('subscribe');
    server.push('/nav_status', {'data': 'following'});
    await waitFor(() => a.isNotEmpty && b.isNotEmpty);
    expect(a, ['following']);
    expect(b, ['following']);
    await sa.cancel();
    await sb.cancel();
  });

  test('published messages reach the stream and update lastSeen', () async {
    final got = Completer<Map<String, dynamic>>();
    final s = ros
        .subscribe('/person_activity', 'std_msgs/msg/String')
        .listen(got.complete);
    await server.nextOp('subscribe');
    server.push('/person_activity', {'data': 'Staying'});
    expect((await got.future.timeout(const Duration(seconds: 3)))['data'],
        'Staying');
    expect(ros.lastSeen['/person_activity'], isNotNull);
    expect(ros.messageCount['/person_activity'], greaterThan(0));
    await s.cancel();
  });

  test('callService returns the response values', () async {
    final r = await ros.callService('/rosapi/topics');
    expect(r['topics'], ['/odom', '/scan']);
  });

  test('re-subscribes active topics after the connection drops', () async {
    final s = ros.subscribe('/map', 'nav_msgs/msg/OccupancyGrid').listen((_) {});
    await server.nextOp('subscribe');
    final reconnected = server.onConnection.first;
    await server.socket!.close(); // server drops us
    await reconnected.timeout(const Duration(seconds: 5)); // 2 s retry
    await waitFor(() => server.count('subscribe', '/map') == 2);
    await s.cancel();
  });

  test('publish advertises once per connection', () async {
    ros.publish('/cmd_vel', 'geometry_msgs/msg/TwistStamped', {'x': 1});
    ros.publish('/cmd_vel', 'geometry_msgs/msg/TwistStamped', {'x': 2});
    await waitFor(() => server.count('publish', '/cmd_vel') == 2);
    expect(server.count('advertise', '/cmd_vel'), 1);
  });

  group('AppConfig', () {
    test('URL validation', () {
      expect(AppConfig.validateWsUrl('ws://localhost:9090'), isNull);
      expect(AppConfig.validateWsUrl('ws://127.0.0.1:9090'), isNull);
      expect(AppConfig.validateWsUrl('http://localhost:9090'), isNotNull);
      expect(AppConfig.validateWsUrl('localhost:9090'), isNotNull);
    });

    test('save then load round-trips through shared_preferences', () async {
      SharedPreferences.setMockInitialValues({});
      final cfg = AppConfig.instance;
      await cfg.save(
          rosbridgeUrl: ' ws://127.0.0.1:9090 ',
          wslDistro: 'Ubuntu-24.04',
          linuxUser: 'hamza',
          workspace: '~/wahab_ros_work',
          mapYaml: '~/maps/x.yaml',
          rosDomainId: 30,
          gazeboLaunch: 'turtlebot3_world.launch.py');
      await cfg.resetToDefaults();
      expect(cfg.rosbridgeUrl, 'ws://localhost:9090');
      SharedPreferences.setMockInitialValues(
          {'rosbridge_url': 'ws://127.0.0.1:9090'});
      await cfg.load();
      expect(cfg.rosbridgeUrl, 'ws://127.0.0.1:9090');
      await cfg.resetToDefaults();
    });

    test('parseGazeboLaunch supports surveillance_sim and turtlebot3_gazebo',
        () {
      final a = parseGazeboLaunch(
          'surveillance_sim surveillance_world.launch.py bridge_clock:=true');
      expect(a.pkg, 'surveillance_sim');
      expect(a.launch, 'surveillance_world.launch.py bridge_clock:=true');

      final b = parseGazeboLaunch('surveillance_world.launch.py');
      expect(b.pkg, 'surveillance_sim');
      expect(b.launch, 'surveillance_world.launch.py bridge_clock:=true');

      final c = parseGazeboLaunch('turtlebot3_world.launch.py');
      expect(c.pkg, 'turtlebot3_gazebo');
      expect(c.launch, 'turtlebot3_world.launch.py');
    });
  });

  test('AppState keeps logs and caps their length', () {
    final st = AppState.instance;
    for (var i = 0; i < AppState.maxLogLines + 10; i++) {
      st.addLog('gazebo', 'line $i');
    }
    expect(st.launcherLogs['gazebo']!.length, AppState.maxLogLines);
    expect(st.launcherLogs['gazebo']!.last, 'line ${AppState.maxLogLines + 9}');
    final t = DateTime(2026);
    st.activity.record('Staying', t);
    st.activity.record('Staying', t.add(const Duration(seconds: 1)));
    expect(st.activity.counts['Staying'], 1, reason: 'one episode');
  });
}
