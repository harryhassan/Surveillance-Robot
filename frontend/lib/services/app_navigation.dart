import 'package:flutter/foundation.dart';

/// Which section / tab is showing. Shared so the AI Commander (Step 13) can
/// switch screens, and so it can tell the AI where the user is.
/// AppShell, RosHomeScreen and DashboardScreen follow it and report back
/// tab changes the user makes.
class AppNavigation extends ChangeNotifier {
  AppNavigation._();
  static final AppNavigation instance = AppNavigation._();

  static const database = 0;
  static const ros = 1;

  /// Screen keys, as in ai_backend/app_schema.json, in tab order.
  static const dbTabs = ['dashboard', 'activity_records'];
  static const rosTabs = [
    'ros_launcher', 'ros_camera', 'ros_yolo', 'ros_map',
    'ros_activity', 'ros_status', 'ros_drive', 'ros_pi',
  ];
  static const defaultRosTab = 6; // Drive

  int section = ros;
  int dbTab = 0;
  int rosTab = defaultRosTab;

  String get currentScreen =>
      section == database ? dbTabs[dbTab] : rosTabs[rosTab];

  static bool isScreen(String key) =>
      dbTabs.contains(key) || rosTabs.contains(key);

  void setSection(int s) => _set(() => section = s);
  void setDbTab(int i) => _set(() => dbTab = i);
  void setRosTab(int i) => _set(() => rosTab = i);

  /// Shows [screen] (a schema key). Returns false if it is unknown.
  bool open(String screen) {
    final db = dbTabs.indexOf(screen);
    final r = rosTabs.indexOf(screen);
    if (db < 0 && r < 0) return false;
    _set(() {
      if (db >= 0) {
        section = database;
        dbTab = db;
      } else {
        section = ros;
        rosTab = r;
      }
    });
    return true;
  }

  void _set(VoidCallback change) {
    final before = (section, dbTab, rosTab);
    change();
    if ((section, dbTab, rosTab) != before) notifyListeners();
  }

  @visibleForTesting
  void reset() {
    section = ros;
    dbTab = 0;
    rosTab = defaultRosTab;
    notifyListeners();
  }
}
