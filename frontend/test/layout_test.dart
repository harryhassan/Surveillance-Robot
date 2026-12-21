// Opens every screen at several window sizes. Any overflow or build error
// fails the test, so layout bugs are caught for all screens at once.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:surveillance_app/main.dart';
import 'package:surveillance_app/services/wsl_service.dart';

const sizes = [
  Size(800, 600), // small laptop window
  Size(1024, 700),
  Size(1366, 768), // common laptop screen
  Size(1920, 1080),
];

const tabs = [
  'Launcher', 'Camera', 'YOLO', 'Map', 'Activity', 'Status', 'Drive'
];

void main() {
  setUpAll(() => WslService.debugNoProcesses = true);
  tearDownAll(() => WslService.debugNoProcesses = false);

  for (final size in sizes) {
    testWidgets('every screen lays out at ${size.width.toInt()}×'
        '${size.height.toInt()}', (tester) async {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(const SurveillanceApp());
      await tester.pump();

      for (final t in tabs) {
        await tester.tap(find.widgetWithText(Tab, t));
        await tester.pump(const Duration(milliseconds: 400)); // tab animation
        await tester.pump(const Duration(seconds: 1)); // 1 s tickers
        expect(tester.takeException(), isNull, reason: '$t tab at $size');
      }

      // Settings page.
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('WebSocket URL'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'Settings at $size');
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Database section.
      await tester.tap(find.text('Database'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull, reason: 'Database at $size');
      await tester.tap(find.text('Activity Records'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(tester.takeException(), isNull,
          reason: 'Activity Records at $size');

      // AI Commander panel open over the screen.
      await tester.tap(find.widgetWithText(FilledButton, 'AI Commander'));
      await tester.pump();
      expect(find.text('Type or say a command. Try:'), findsOneWidget);
      expect(tester.takeException(), isNull,
          reason: 'AI Commander panel at $size');
      await tester.tap(find.byTooltip('Close (Esc)'));
      await tester.pump();

      await tester.pumpWidget(const SizedBox()); // dispose timers
      await tester.binding.setSurfaceSize(null);
    });
  }
}
