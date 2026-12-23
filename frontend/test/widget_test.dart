import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:surveillance_app/screens/dashboard_screen.dart';
import 'package:surveillance_app/screens/ros_home_screen.dart';

void main() {
  testWidgets('ROS2 Control shows the 8 tabs', (tester) async {
    // No rosbridge needed: subscribe() just queues until connected.
    await tester.pumpWidget(const MaterialApp(home: RosHomeScreen()));
    for (final t in [
      'Launcher', 'Camera', 'YOLO', 'Map', 'Activity', 'Status', 'Drive', 'Pi'
    ]) {
      expect(find.text(t), findsOneWidget);
    }
  });

  testWidgets('Database section shows its two tabs', (tester) async {
    // active: false → loads nothing, so no API is needed.
    await tester
        .pumpWidget(const MaterialApp(home: DashboardScreen(active: false)));
    expect(find.text('Surveillance Analytics'), findsOneWidget);
    expect(find.text('Overview'), findsOneWidget);
    expect(find.text('Activity Records'), findsOneWidget);
  });
}
