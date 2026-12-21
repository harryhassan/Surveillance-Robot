import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:surveillance_app/screens/ros_camera_screen.dart';
import 'package:surveillance_app/widgets/ros_image_view.dart';

void main() {
  test('snapshot file names sort by time and name the source', () {
    expect(
        RosCameraScreenTestHooks.name('robot', DateTime(2026, 11, 19, 9, 5, 7)),
        'robot_20261119_090507.jpg');
  });

  testWidgets('empty state explains what is missing; source + split switch',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: RosCameraScreen())));

    // Overhead camera by default, with the reason and its topic.
    expect(find.text('No frames from the overhead camera'), findsOneWidget);
    expect(find.textContaining('Phase 2 world'), findsOneWidget);
    expect(find.text('/surveillance_camera/image_raw/compressed'),
        findsWidgets);

    // Switch to the robot camera.
    await tester.tap(find.byType(DropdownButton<CameraSource>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Robot camera').last);
    await tester.pumpAndSettle();
    expect(find.text('No frames from the robot camera'), findsOneWidget);
    expect(find.textContaining('TURTLEBOT3_MODEL=waffle'), findsOneWidget);

    // Split view shows both cameras at once.
    await tester.tap(find.text('Split'));
    await tester.pumpAndSettle();
    expect(find.byType(RosImageView), findsNWidgets(2));
    expect(find.text('No frames from the overhead camera'), findsOneWidget);
    expect(find.text('No frames from the robot camera'), findsOneWidget);
    expect(find.byType(DropdownButton<CameraSource>), findsNothing);

    // Back to single for other tests (the choice is remembered statically).
    await tester.tap(find.text('Single'));
    await tester.pumpAndSettle();
    await tester.binding.setSurfaceSize(null);
  });
}
