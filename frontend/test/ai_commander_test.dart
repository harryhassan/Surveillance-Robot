// Step 13: AI Commander client, action runner, controller and panel.
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:surveillance_app/ai_commander/ai_actions.dart';
import 'package:surveillance_app/ai_commander/ai_commander_controller.dart';
import 'package:surveillance_app/ai_commander/ai_floating_widget.dart';
import 'package:surveillance_app/ai_commander/ai_service.dart';
import 'package:surveillance_app/ai_commander/voice_recorder.dart';
import 'package:surveillance_app/services/api_service.dart' show ApiException;
import 'package:surveillance_app/services/app_navigation.dart';
import 'package:surveillance_app/services/map_data.dart';
import 'package:surveillance_app/services/wsl_service.dart';
import 'package:surveillance_app/utils/map_math.dart';

const base = 'http://ai.test';

String reply(List<Map<String, dynamic>> actions,
        {String say = 'OK.', String query = '', String engine = 'groq'}) =>
    jsonEncode({
      'success': true,
      'query': query,
      'engine': engine,
      'model': 'test-model',
      'say': say,
      'actions': actions,
      'screen': null,
      'fields': {},
      'warning': null,
    });

/// Fake AI server: answers every POST /ai with [answer]; logs requests.
MockClient fakeAi(String Function(http.Request) answer,
        {List<http.Request>? log, int status = 200}) =>
    MockClient((req) async {
      log?.add(req);
      return http.Response(answer(req), status);
    });

class FakeRecorder implements VoiceRecorder {
  FakeRecorder({this.bytes, this.supported = true, this.failStart});
  Uint8List? bytes;
  @override
  final bool supported;
  final String? failStart;
  bool started = false, cancelled = false;
  final _level = StreamController<double>.broadcast();

  @override
  Future<void> start() async {
    if (failStart != null) throw StateError(failStart!);
    started = true;
  }

  @override
  Future<Uint8List?> stop() async => bytes;
  @override
  Future<void> cancel() async => cancelled = true;
  @override
  Stream<double> get level => _level.stream;
  @override
  Future<void> dispose() => _level.close();
}

void main() {
  final nav = AppNavigation.instance;

  group('AiService', () {
    test('text command: posts query + context, parses actions', () async {
      final log = <http.Request>[];
      final ai = AiService(
          baseUrlOverride: base,
          client: fakeAi(
              (_) => reply([
                    {'type': 'navigate', 'screen': 'ros_map'},
                    {'type': 'send_goal', 'x': 1, 'y': -2.5},
                  ], say: 'Going.'),
              log: log));
      final r = await ai.command('go', {'screen': 'ros_drive'});
      expect(log.single.url.toString(), '$base/ai');
      expect(jsonDecode(log.single.body),
          {'query': 'go', 'context': {'screen': 'ros_drive'}});
      expect(r.say, 'Going.');
      expect(r.engine, 'groq');
      expect(r.actions.map((a) => a.toString()),
          ['open ros_map', 'goal (1.00, -2.50)']);
    });

    test('voice: multipart with the wav and the context', () async {
      final log = <http.Request>[];
      final ai = AiService(
          baseUrlOverride: base,
          client: fakeAi((_) => reply([], query: 'open the map'), log: log));
      final r = await ai.voice(Uint8List.fromList(List.filled(3000, 7)),
          {'screen': 'dashboard'});
      final req = log.single;
      expect(req.url.path, '/ai/voice');
      expect(req.headers['content-type'], startsWith('multipart/form-data'));
      final body = latin1.decode(req.bodyBytes);
      expect(body, contains('name="audio"; filename="command.wav"'));
      expect(body, contains('name="context"'));
      expect(body, contains('{"screen":"dashboard"}'));
      expect(r.query, 'open the map');
    });

    test('errors: offline, server detail, ignores unknown action shapes',
        () async {
      final off = AiService(
          baseUrlOverride: base,
          client: MockClient((_) => throw http.ClientException('refused')));
      await expectLater(
          off.command('x', {}),
          throwsA(isA<ApiException>()
              .having((e) => e.offline, 'offline', true)
              .having((e) => e.message, 'message', contains('Launcher'))));

      final noKey = AiService(
          baseUrlOverride: base,
          client: fakeAi((_) => '{"detail":"Voice needs a Groq API key"}',
              status: 503));
      await expectLater(
          noKey.voice(Uint8List(5000), {}),
          throwsA(isA<ApiException>()
              .having((e) => e.message, 'message', contains('Groq API key'))));

      final odd = AiService(
          baseUrlOverride: base,
          client: fakeAi((_) => jsonEncode({
                'success': true,
                'say': 'hi',
                'actions': ['junk', {'no_type': 1}, {'type': 'stop_robot'}],
              })));
      expect((await odd.command('x', {})).actions.single.type, 'stop_robot');
    });
  });

  group('AiActionRunner', () {
    setUp(() => WslService.debugNoProcesses = true);
    tearDown(() => WslService.debugNoProcesses = false);

    test('navigate switches section and tab', () async {
      final out = await AiActionRunner().run(const [
        AiAction('navigate', screen: 'activity_records'),
      ]);
      expect(out.single.ok, true);
      expect(out.single.message, 'Opened Activity Records');
      expect(nav.section, AppNavigation.database);
      expect(nav.dbTab, 1);
      await AiActionRunner().run(const [AiAction('navigate', screen: 'ros_yolo')]);
      expect(nav.currentScreen, 'ros_yolo');
    });

    test('rejects unknown screens, processes and actions', () async {
      final out = await AiActionRunner(launcherSupported: true).run(const [
        AiAction('navigate', screen: 'kitchen'),
        AiAction('start_process', process: 'rm -rf /'),
        AiAction('format_disk'),
      ]);
      expect(out.map((o) => o.ok), [false, false, false]);
      expect(nav.currentScreen, 'ros_drive', reason: 'unchanged');
    });

    test('processes: start / stop through the launcher', () async {
      final out = await AiActionRunner(launcherSupported: true).run(const [
        AiAction('start_process', process: 'gazebo'),
        AiAction('stop_process', process: 'yolo'),
        AiAction('stop_all'),
      ]);
      expect(out.map((o) => o.message),
          ['Starting Gazebo Simulation', 'Stopping YOLO Perception',
           'Stopping all processes']);
      final web = await AiActionRunner(launcherSupported: false)
          .run(const [AiAction('start_all')]);
      expect(web.single.ok, false);
    });

    test('goal: refused on a wall, needs rosbridge, opens the map', () async {
      final map = MapData()
        ..info = const MapInfo(
            width: 4, height: 4, resolution: 1, originX: 0, originY: 0)
        // ROS row order (row 0 = bottom). Cell (col 3, row 0) is a wall.
        ..cells = [0, 0, 0, 100, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
      final r = AiActionRunner(map: map);
      final wall = await r.run(const [AiAction('send_goal', x: 3.5, y: 0.5)]);
      expect(wall.single.ok, false);
      expect(wall.single.message, contains('not free space'));
      // Free cell, but rosbridge isn't connected in tests.
      final free = await r.run(const [AiAction('send_goal', x: 0.5, y: 0.5)]);
      expect(free.single.message, 'rosbridge is not connected');
      final stop = await r.run(const [AiAction('stop_robot')]);
      expect(stop.single.ok, false);
      expect(nav.currentScreen, 'ros_drive', reason: 'no goal was sent');
    });

    test('stop message is a zero TwistStamped', () {
      final m = AiActionRunner.stopMessage;
      expect(m['header'], {'frame_id': 'base_link'});
      expect((m['twist'] as Map)['linear'], {'x': 0.0, 'y': 0.0, 'z': 0.0});
    });
  });

  group('AiCommanderController', () {
    AiCommanderController make(
            {required MockClient client, FakeRecorder? recorder}) =>
        AiCommanderController(
          serviceOverride: AiService(baseUrlOverride: base, client: client),
          recorderFactory: () => recorder ?? FakeRecorder(),
          context: () => {'screen': 'test'},
        );

    test('text: runs the actions and keeps the history', () async {
      final c = make(
          client: fakeAi((_) => reply([
                {'type': 'navigate', 'screen': 'ros_map'}
              ], say: 'Opening the map.')));
      await c.sendText('  open the map ');
      final e = c.history.single;
      expect(e.query, 'open the map');
      expect(e.result!.say, 'Opening the map.');
      expect(e.outcomes.single.ok, true);
      expect(nav.currentScreen, 'ros_map');
      expect(c.busy, false);
      await c.sendText('   ');
      expect(c.history.length, 1, reason: 'empty text ignored');
    });

    test('offline: error marked so the panel can offer Start', () async {
      final c = make(client: MockClient((_) => throw http.ClientException('x')));
      await c.sendText('open the map');
      expect(c.history.single.offline, true);
      expect(c.history.single.error, contains("Can't reach"));
    });

    testWidgets('voice: record → transcript → action', (tester) async {
      final rec = FakeRecorder(bytes: Uint8List(8000));
      final log = <http.Request>[];
      final c = make(
          recorder: rec,
          client: fakeAi(
              (_) => reply([
                    {'type': 'navigate', 'screen': 'ros_camera'}
                  ], query: 'show the camera'),
              log: log));
      await c.toggleRecording();
      expect(c.recording, true);
      expect(rec.started, true);
      await c.toggleRecording(); // stop + send
      expect(c.recording, false);
      expect(log.single.url.path, '/ai/voice');
      expect(c.history.single.voice, true);
      expect(c.history.single.query, 'show the camera');
      expect(nav.currentScreen, 'ros_camera');
      c.dispose();
    });

    testWidgets('voice: auto-stops after 10 s', (tester) async {
      final c = make(
          recorder: FakeRecorder(bytes: Uint8List(8000)),
          client: fakeAi((_) => reply([], query: 'hello')));
      await c.startRecording();
      await tester.pump(const Duration(seconds: 9));
      expect(c.recording, true);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(c.recording, false);
      expect(c.history.single.query, 'hello');
      c.dispose();
    });

    test('voice problems become readable messages', () async {
      final short = make(
          recorder: FakeRecorder(bytes: Uint8List(100)),
          client: fakeAi((_) => reply([])));
      await short.startRecording();
      await short.stopRecording();
      expect(short.history.single.error, contains("didn't catch"));

      final denied = make(
          recorder: FakeRecorder(failStart: 'No microphone access.'),
          client: fakeAi((_) => reply([])));
      await denied.startRecording();
      expect(denied.recording, false);
      expect(denied.history.single.error, 'No microphone access.');

      final web = make(
          recorder: FakeRecorder(supported: false),
          client: fakeAi((_) => reply([])));
      await web.startRecording();
      expect(web.history.single.error, contains('Windows desktop app'));
      short.dispose();
      denied.dispose();
      web.dispose();
    });

    test('closing the panel cancels a recording', () async {
      final rec = FakeRecorder(bytes: Uint8List(8000));
      final c = make(recorder: rec, client: fakeAi((_) => reply([])));
      c.setOpen(true);
      await c.startRecording();
      c.setOpen(false);
      await Future<void>.delayed(Duration.zero);
      expect(c.recording, false);
      expect(rec.cancelled, true);
      expect(c.history, isEmpty);
      c.dispose();
    });
  });

  group('panel', () {
    Future<void> pumpShell(WidgetTester tester, MockClient client) async {
      AiCommanderController.instance = AiCommanderController(
        serviceOverride: AiService(baseUrlOverride: base, client: client),
        recorderFactory: () => FakeRecorder(),
        context: () => {},
      );
      await tester.binding.setSurfaceSize(const Size(1000, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: Stack(children: [
            Positioned.fill(child: Center(child: Text('screen'))),
            Positioned.fill(child: AiCommanderPanel()),
          ]),
          bottomNavigationBar: SizedBox(
            height: 64, // like the real bottom bar (a bare Align fills the screen)
            child: Align(
                alignment: Alignment.centerRight, child: AiCommanderButton()),
          ),
        ),
      ));
    }

    testWidgets('opens, sends an example, shows reply and outcome, Esc closes',
        (tester) async {
      await pumpShell(
          tester,
          fakeAi((_) => reply([
                {'type': 'navigate', 'screen': 'ros_map'},
                {'type': 'start_process', 'process': 'nope'},
              ], say: 'Opening the map.', engine: 'keywords')));
      expect(find.text('Type or say a command. Try:'), findsNothing);
      await tester.tap(find.text('AI Commander'));
      await tester.pump();
      expect(find.text('Type or say a command. Try:'), findsOneWidget);

      await tester.tap(find.widgetWithText(ActionChip, 'Open the map'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Open the map'), findsOneWidget); // the user's bubble
      expect(find.text('Opening the map.'), findsOneWidget);
      expect(find.text('Opened Map'), findsOneWidget);
      expect(find.byIcon(Icons.error), findsOneWidget); // the rejected action
      expect(find.text('keyword matching'), findsOneWidget);
      expect(nav.currentScreen, 'ros_map');
      expect(tester.takeException(), isNull);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.text('Opening the map.'), findsNothing);
    });

    testWidgets('typing + Enter sends; offline shows the error',
        (tester) async {
      await pumpShell(
          tester, MockClient((_) => throw http.ClientException('refused')));
      await tester.tap(find.text('AI Commander'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'start gazebo');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();
      await tester.pump();
      expect(find.text('start gazebo'), findsOneWidget);
      expect(find.textContaining("Can't reach the AI Commander"), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
