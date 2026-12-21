import 'package:flutter/material.dart';
import 'ai_commander/ai_floating_widget.dart';
import 'config/app_config.dart';
import 'screens/dashboard_screen.dart';
import 'screens/ros_home_screen.dart';
import 'services/activity_monitor.dart';
import 'services/dht11_service.dart';
import 'services/activity_uploader.dart';
import 'services/app_navigation.dart';
import 'services/rosbridge_service.dart';
import 'widgets/alert_banner.dart';
import 'widgets/exit_guard.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppConfig.instance.load(); // saved URL etc. before connecting
  RosBridgeService.instance.connect();
  Dht11Service.instance.configure(AppConfig.instance.piSensorWsUrl);
  ActivityMonitor.instance.start(); // logs activity + alerts for the whole session
  ActivityUploader.instance.start(); // finished episodes → PostgreSQL (Step 12)
  runApp(const SurveillanceApp());
}

class SurveillanceApp extends StatelessWidget {
  const SurveillanceApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Surveillance Robot',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      theme: ThemeData(
        colorSchemeSeed: Colors.teal,
        brightness: Brightness.light,
      ),
      darkTheme: ThemeData(
        colorSchemeSeed: Colors.teal,
        brightness: Brightness.dark,
      ),
      // Asks to stop running ROS processes when the window is closed.
      home: const ExitGuard(child: AppShell()),
    );
  }
}

/// Bottom navigation: Database | ROS2 Control.
/// IndexedStack keeps both sections alive when switching.
class AppShell extends StatefulWidget {
  const AppShell({super.key});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final _nav = AppNavigation.instance; // section follows it (AI Commander)

  @override
  void initState() {
    super.initState();
    _nav.addListener(_rebuild);
  }

  @override
  void dispose() {
    _nav.removeListener(_rebuild);
    super.dispose();
  }

  void _rebuild() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final index = _nav.section;
    return Scaffold(
      body: Column(children: [
        const AlertBanner(), // intruder / dispatch alerts on every screen
        Expanded(
          child: Stack(children: [
            Positioned.fill(
              child: IndexedStack(
                index: index,
                children: [
                  // Loads only once opened; auto-refreshes only while visible.
                  DashboardScreen(active: index == AppNavigation.database),
                  const RosHomeScreen(),
                ],
              ),
            ),
            // Floating over every screen while open (Step 13).
            const Positioned.fill(child: AiCommanderPanel()),
          ]),
        ),
      ]),
      bottomNavigationBar: ColoredBox(
        color: NavigationBarTheme.of(context).backgroundColor ??
            Theme.of(context).colorScheme.surfaceContainer,
        child: Row(children: [
          Expanded(
            child: NavigationBar(
              selectedIndex: index,
              onDestinationSelected: _nav.setSection,
              destinations: const [
                NavigationDestination(
                    icon: Icon(Icons.analytics_outlined),
                    selectedIcon: Icon(Icons.analytics),
                    label: 'Database'),
                NavigationDestination(
                    icon: Icon(Icons.smart_toy_outlined),
                    selectedIcon: Icon(Icons.smart_toy),
                    label: 'ROS2 Control'),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(right: 16),
            child: AiCommanderButton(),
          ),
        ]),
      ),
    );
  }
}
