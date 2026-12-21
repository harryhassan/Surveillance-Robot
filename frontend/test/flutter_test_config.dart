// Flutter runs this before every test file (see flutter_test docs).
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:surveillance_app/ai_commander/ai_commander_controller.dart';
import 'package:surveillance_app/services/app_navigation.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  // AppNavigation is an app-wide singleton: start every test on the default
  // section/tab so one test's tab switch can't leak into the next.
  setUp(() {
    AppNavigation.instance.reset();
    // Fresh AI Commander (closed, empty history) for every test.
    AiCommanderController.instance = AiCommanderController();
  });
  await testMain();
}
