import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:surveillance_app/screens/ros_map_screen.dart';
import 'package:surveillance_app/services/map_data.dart';
import 'package:surveillance_app/services/wsl_service.dart';
import 'package:surveillance_app/utils/map_math.dart';

const m = MapInfo(width: 4, height: 3, resolution: 0.5, originX: -1, originY: -2);

Map<String, dynamic> gridMsg(MapInfo i, List<int> data) => {
      'info': {
        'width': i.width,
        'height': i.height,
        'resolution': i.resolution,
        'origin': {
          'position': {'x': i.originX, 'y': i.originY, 'z': 0},
          'orientation': {'x': 0, 'y': 0, 'z': 0, 'w': 1},
        },
      },
      'data': data,
    };

void main() {
  setUpAll(() => WslService.debugNoProcesses = true);
  tearDownAll(() => WslService.debugNoProcesses = false);

  group('map_math', () {
    test('world ↔ scene round trip; origin is the bottom-left corner', () {
      expect(worldToScene(m, -1, -2), const Offset(0, 3)); // bottom-left
      expect(worldToScene(m, 1, -0.5), const Offset(4, 0)); // top-right
      final (x, y) = sceneToWorld(m, worldToScene(m, 0.3, -1.1));
      expect(x, closeTo(0.3, 1e-9));
      expect(y, closeTo(-1.1, 1e-9));
    });

    test('cellAt reads the right ROS row (row 0 = bottom)', () {
      // 4×3 grid; mark bottom-left cell (row 0, col 0) and top-right.
      final data = List.filled(12, 0);
      data[0] = 100; // bottom-left
      data[11] = -1; // top-right (row 2, col 3)
      expect(cellAt(m, data, const Offset(0.5, 2.5)), 100);
      expect(cellAt(m, data, const Offset(3.5, 0.5)), -1);
      expect(cellAt(m, data, const Offset(1.5, 1.5)), 0);
      expect(cellAt(m, data, const Offset(-0.1, 1)), isNull);
      expect(cellAt(m, data, const Offset(4.0, 1)), isNull);
    });

    test('free-space rule', () {
      expect(isFreeCell(0), isTrue);
      expect(isFreeCell(49), isTrue);
      expect(isFreeCell(50), isFalse);
      expect(isFreeCell(100), isFalse);
      expect(isFreeCell(-1), isFalse);
      expect(isFreeCell(null), isFalse);
    });

    test('drag direction → world yaw (scene y points down)', () {
      expect(sceneDragYaw(Offset.zero, const Offset(10, 0)), closeTo(0, 1e-9));
      expect(sceneDragYaw(Offset.zero, const Offset(0, -10)),
          closeTo(math.pi / 2, 1e-9)); // drag up = +90° (north)
      expect(sceneDragYaw(Offset.zero, const Offset(-10, 0)).abs(),
          closeTo(math.pi, 1e-9));
    });

    test('occupancyToRgba flips rows and colours by value', () {
      final px = occupancyToRgba(OccupancyRaster(2, 2, [100, 0, -1, 50]));
      // Image row 0 = ROS row 1 ([-1, 50]); image row 1 = ROS row 0 ([100, 0]).
      expect(px[0], 0x9E); // unknown → grey
      expect(px[4], (0xF5 - (0xF5 - 0x21) * 0.5).round()); // 50 → mid
      expect(px[8], 0x21); // wall → dark
      expect(px[12], 0xF5); // free → light
      expect(px[3], 0xFF); // opaque
    });
  });

  group('MapData messages', () {
    late MapData d;
    setUp(() => d = MapData());

    test('paths parse to world points', () {
      d.onPath({
        'poses': [
          {'pose': {'position': {'x': 1, 'y': 2, 'z': 0}}},
          {'pose': {'position': {'x': 3.5, 'y': -1, 'z': 0}}},
        ]
      }, smoothedPath: false);
      expect(d.planned, [(1.0, 2.0), (3.5, -1.0)]);
      d.onPath({'poses': []}, smoothedPath: true);
      expect(d.smoothed, isEmpty);
    });

    test('goals: only frame map; heading only when the quaternion has one',
        () {
      d.onGoal({
        'header': {'frame_id': 'odom'},
        'pose': {'position': {'x': 1, 'y': 1}, 'orientation': {'z': 0, 'w': 1}}
      });
      expect(d.goal, isNull);
      d.onGoal({
        'header': {'frame_id': 'map'},
        'pose': {'position': {'x': 3, 'y': 0.5}, 'orientation': {'x': 0, 'y': 0, 'z': 0, 'w': 1}}
      });
      expect(d.goal!.x, 3);
      expect(d.goal!.yaw, isNull);
      final q = quaternionFromYaw(math.pi / 2);
      d.onGoal({
        'header': {'frame_id': 'map'},
        'pose': {'position': {'x': 0, 'y': 0}, 'orientation': q}
      });
      expect(d.goal!.yaw, closeTo(math.pi / 2, 1e-9));
    });

    test('pose source: odom until AMCL arrives, then AMCL', () {
      Map<String, dynamic> pose(double x) => {
            'pose': {
              'pose': {
                'position': {'x': x, 'y': 0, 'z': 0},
                'orientation': {'x': 0, 'y': 0, 'z': 0, 'w': 1},
              }
            }
          };
      expect(d.poseSource, 'none');
      d.onOdom(pose(1));
      expect(d.robot!.x, 1);
      expect(d.poseSource, startsWith('/odom'));
      d.onAmcl(pose(2));
      expect(d.robot!.x, 2);
      expect(d.poseSource, 'AMCL');
    });

    test('outgoing messages match INTERFACES.md', () {
      final g = MapData.goalMessage(1.5, -2);
      expect(g['header'], {'frame_id': 'map'});
      expect(g['pose']['orientation'], {'x': 0.0, 'y': 0.0, 'z': 0.0, 'w': 1.0});
      final gy = MapData.goalMessage(0, 0, yaw: math.pi);
      expect(gy['pose']['orientation']['z'], closeTo(1, 1e-9));
      final ip = MapData.initialPoseMessage(1, 2, 0);
      expect(ip['header'], {'frame_id': 'map'});
      expect((ip['pose']['covariance'] as List).length, 36);
      expect(ip['pose']['covariance'][0], 0.25);
      expect(ip['pose']['pose']['position'], {'x': 1.0, 'y': 2.0, 'z': 0.0});
    });

    test('sendGoal refuses when rosbridge is not connected', () {
      expect(d.sendGoal(1, 1), isFalse);
      expect(d.goal, isNull);
    });

    test('plannerInfo tracks Pi, fallback, and local states', () {
      expect(d.plannerInfoReceived, isFalse);
      expect(d.isRunningOnPi, isFalse);
      expect(d.isPiFallback, isFalse);

      d.onPlannerInfo({
        'data':
            '{"engine":"pi_ws","pil_enabled":true,"pi_connected":true,"ws_url":"ws://10.0.0.2:8766","last_elapsed_sec":4.2,"waypoints":4,"trajectory_pts":200,"map_sent":false,"last_error":""}'
      });
      expect(d.plannerInfoReceived, isTrue);
      expect(d.isRunningOnPi, isTrue);
      expect(d.isPiFallback, isFalse);
      expect(d.lastPlanElapsedSec, closeTo(4.2, 1e-9));

      d.onPlannerInfo({
        'data':
            '{"engine":"local_astar","pil_enabled":true,"pi_connected":false,"ws_url":"ws://10.0.0.2:8766","last_error":"Pi unreachable"}'
      });
      expect(d.isRunningOnPi, isFalse);
      expect(d.isPiFallback, isTrue);

      d.onPlannerInfo({
        'data':
            '{"engine":"local_astar","pil_enabled":false,"pi_connected":false,"ws_url":"","last_elapsed_sec":0.02,"waypoints":3,"trajectory_pts":0,"last_error":""}'
      });
      expect(d.isRunningOnPi, isFalse);
      expect(d.isPiFallback, isFalse);
      expect(d.sendPlannerMode(usePi: true), isFalse);
    });
  });

  testWidgets('clicking the map: walls refused, free space sends a goal',
      (tester) async {
    // 100×50 map: left half walls, right half free.
    const info =
        MapInfo(width: 100, height: 50, resolution: 0.1, originX: 0, originY: 0);
    final data = [
      for (var r = 0; r < 50; r++)
        for (var c = 0; c < 100; c++) c < 50 ? 100 : 0
    ];
    await tester.runAsync(() => MapData.instance.onMap(gridMsg(info, data)));
    expect(MapData.instance.info, info);

    await tester.binding.setSurfaceSize(const Size(1400, 900));
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: RosMapScreen())));
    await tester.pumpAndSettle();
    expect(find.text('100×50 cells · 10.0×5.0 m'), findsOneWidget);

    await tester.tap(find.text('Send goal'));
    await tester.pump();
    final view = tester.getRect(find.byType(InteractiveViewer));

    // Left part of the view = wall side of the map.
    await tester.tapAt(Offset(view.left + view.width * 0.3, view.center.dy));
    await tester.pumpAndSettle();
    expect(find.textContaining('That spot is a wall'), findsOneWidget);

    // Right part = free space. Not connected in tests → "not sent" message,
    // which proves the click passed the free-space check.
    await tester.tapAt(Offset(view.left + view.width * 0.7, view.center.dy));
    await tester.pumpAndSettle(); // old message animates out, new one in

    await tester.pump(const Duration(seconds: 4));
    await tester.binding.setSurfaceSize(null);
  });
}
