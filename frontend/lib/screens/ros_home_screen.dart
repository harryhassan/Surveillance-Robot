import 'package:flutter/material.dart';

import '../services/app_navigation.dart';
import '../services/map_data.dart';
import '../services/wsl_service.dart';
import '../widgets/connection_badge.dart';
import 'ros_activity_log_screen.dart';
import 'ros_camera_screen.dart';
import 'ros_drive_screen.dart';
import 'ros_launcher_screen.dart';
import 'ros_map_screen.dart';
import 'ros_pi_screen.dart';
import 'ros_status_screen.dart';
import 'ros_yolo_screen.dart';
import 'settings_screen.dart';

/// ROS2 Control section: 8 tabs. The selected tab follows [AppNavigation]
/// (so the AI Commander can switch it) and reports the user's choice back.
class RosHomeScreen extends StatefulWidget {
  const RosHomeScreen({super.key});

  @override
  State<RosHomeScreen> createState() => _RosHomeScreenState();
}

class _RosHomeScreenState extends State<RosHomeScreen>
    with SingleTickerProviderStateMixin {
  final _nav = AppNavigation.instance;
  late final TabController _tabs = TabController(
    length: _tabWidgets.length,
    vsync: this,
    initialIndex: _nav.rosTab,
  );

  @override
  void initState() {
    super.initState();
    MapData.instance.attach(); // keep ROS map/localization state available to AI actions on every tab
    if (WslService.isRemote) {
      WslService.instance.connectRemoteStatusStream();
    }
    _tabs.addListener(_onTab);
    _nav.addListener(_onNav);
  }

  @override
  void dispose() {
    MapData.instance.detach();
    _nav.removeListener(_onNav);
    _tabs.removeListener(_onTab);
    _tabs.dispose();
    super.dispose();
  }

  void _onTab() => _nav.setRosTab(_tabs.index); // user picked a tab

  void _onNav() {
    if (_tabs.index != _nav.rosTab) _tabs.animateTo(_nav.rosTab);
  }

  static const _tabWidgets = [
    Tab(icon: Icon(Icons.terminal), text: 'Launcher'),
    Tab(icon: Icon(Icons.videocam), text: 'Camera'),
    Tab(icon: Icon(Icons.person_search), text: 'YOLO'),
    Tab(icon: Icon(Icons.map), text: 'Map'),
    Tab(icon: Icon(Icons.list_alt), text: 'Activity'),
    Tab(icon: Icon(Icons.monitor_heart), text: 'Status'),
    Tab(icon: Icon(Icons.gamepad), text: 'Drive'),
    Tab(icon: Icon(Icons.memory), text: 'Pi'),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('ROS2 Control'),
        actions: [
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings),
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const SettingsScreen())),
          ),
          const ConnectionBadge(),
        ],
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabs: _tabWidgets,
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        physics:
            const NeverScrollableScrollPhysics(), // no swipe: map needs drag
        children: const [
          RosLauncherScreen(),
          RosCameraScreen(),
          RosYoloScreen(),
          RosMapScreen(),
          RosActivityLogScreen(),
          RosStatusScreen(),
          RosDriveScreen(),
          RosPiScreen(),
        ],
      ),
    );
  }
}
