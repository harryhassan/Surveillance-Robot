import 'app_config.dart';

/// One ROS process the Launcher can start/stop inside WSL.
class RosProcessDef {
  final String key;
  final String label;
  final String description;

  /// Final command; run with `exec` after the environment is set up.
  final String command;

  /// Extra bash lines run before [command] (e.g. activating a venv).
  final List<String> setupLines;

  /// `pkill -f` regex for leftovers (also used to detect processes started
  /// outside the app, e.g. from an Ubuntu terminal).
  final String killPattern;

  /// Preflight checks: fail fast with a clear message instead of a ROS error.
  final String? requiresPackage;
  final String? requiresFile;
  final String? missingHint; // e.g. "built in Phase 5"

  /// App assets copied into the launcher folder in WSL next to the scripts
  /// (by file name, e.g. the mock publisher or the analytics API).
  /// `{launcher_dir}` in [command] points there.
  final List<String> bundledAssets;

  /// Start All: include it, and how long to wait before starting the next one.
  final bool inStartAll;
  final bool showInUi;
  final Duration startAllWait;

  const RosProcessDef({
    required this.key,
    required this.label,
    required this.description,
    required this.command,
    required this.killPattern,
    this.setupLines = const [],
    this.requiresPackage,
    this.requiresFile,
    this.missingHint,
    this.bundledAssets = const [],
    this.inStartAll = true,
    this.showInUi = true,
    this.startAllWait = const Duration(seconds: 2),
  });
}

/// `~/x` → `$HOME/x` so it expands inside double quotes in bash.
String bashPath(String p) =>
    p.startsWith('~/') ? '\$HOME/${p.substring(2)}' : (p == '~' ? '\$HOME' : p);

/// Parses [AppConfig.gazeboLaunch] into ROS package + launch file/args.
/// Accepts either `<package> <launch_file> [args...]` (e.g.
/// `surveillance_sim surveillance_world.launch.py bridge_clock:=true`) or a
/// bare launch filename (defaulting `surveillance_world*` to `surveillance_sim`
/// and everything else to `turtlebot3_gazebo`).
({String pkg, String launch}) parseGazeboLaunch(String raw) {
  final parts = raw.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
  if (parts.isEmpty) {
    return (
      pkg: 'surveillance_sim',
      launch: 'surveillance_world.launch.py bridge_clock:=true',
    );
  }
  final first = parts.first;
  if (!first.endsWith('.py') && !first.endsWith('.xml')) {
    final launch = parts.length > 1
        ? parts.skip(1).join(' ')
        : 'surveillance_world.launch.py';
    return (pkg: first, launch: launch);
  }
  if (first.startsWith('surveillance_world')) {
    final hasClock = parts.any((p) => p.startsWith('bridge_clock:='));
    final args = hasClock ? parts : [...parts, 'bridge_clock:=true'];
    return (pkg: 'surveillance_sim', launch: args.join(' '));
  }
  return (pkg: 'turtlebot3_gazebo', launch: parts.join(' '));
}

/// The managed processes, in Start All order.
/// rosbridge goes first: the app needs it and it doesn't depend on anything.
List<RosProcessDef> buildRosProcesses(AppConfig c) {
  final map = bashPath(c.mapYaml);
  final outputPrefix = bashPath(c.outputMapPrefix);
  final gz = parseGazeboLaunch(c.gazeboLaunch);
  return [
    const RosProcessDef(
      key: 'rosbridge',
      label: 'ROS Bridge',
      description: 'WebSocket gateway for this app (port 9090)',
      command: 'ros2 launch rosbridge_server rosbridge_websocket_launch.xml',
      killPattern: 'rosbridge_websocket|rosapi_node',
      requiresPackage: 'rosbridge_server',
    ),
    RosProcessDef(
      key: 'gazebo',
      label: 'Gazebo Simulation',
      description: 'World + simulation (${gz.pkg}: ${gz.launch})',
      command: 'ros2 launch ${gz.pkg} ${gz.launch}',
      killPattern: 'gz sim|parameter_bridge|robot_state_publisher|turtlebot3_gazebo|surveillance_world\\.launch|robot_mapping\\.launch',
      requiresPackage: gz.pkg,
      startAllWait: const Duration(seconds: 8), // faster parallel bringup
    ),
    const RosProcessDef(
      key: 'cam_compress',
      label: 'Camera Compress',
      description: 'Legacy camera relay (camera relays now start with Gazebo)',
      command: 'ros2 run image_transport republish --ros-args '
          '-p in_transport:=raw -p out_transport:=compressed '
          '-r in:=/surveillance_camera/image_raw '
          '-r out/compressed:=/surveillance_camera/image_raw/compressed',
      killPattern: 'image_transport/republish',
      requiresPackage: 'image_transport',
      inStartAll: false,
      showInUi: false,
    ),
    RosProcessDef(
      key: 'localization',
      label: 'AMCL Localization',
      description: 'map_server + AMCL on the saved map',
      command: 'ros2 launch nav2_bringup localization_launch.py '
          'map:="$map" use_sim_time:=True',
      killPattern: 'localization_launch|nav2_amcl/amcl|'
          'nav2_map_server/map_server|lifecycle_manager_localization',
      requiresPackage: 'nav2_bringup',
      requiresFile: map,
      missingHint: 'the map is saved in Phase 3',
      inStartAll: false, // child owned by auto_map_manager
      showInUi: false,
      startAllWait: const Duration(seconds: 5),
    ),
    const RosProcessDef(
      key: 'custom_nav',
      label: 'Custom Navigation',
      description: 'A* planner → spline smoother → MPC controller',
      command: 'ros2 launch custom_navigation custom_nav.launch.py',
      killPattern: 'custom_nav.launch|planner_node|smoother_node|tb3_mpc_controller',
      requiresPackage: 'custom_navigation',
      missingHint: 'built in Phase 5',
      inStartAll: false, // child owned by auto_map_manager
      showInUi: false,
    ),
    RosProcessDef(
      key: 'auto_map',
      label: 'AMCL / SLAM Auto Map',
      description: 'Validate map, localize or explore, save and hand over',
      setupLines: const [
        'pkill -INT -f "auto_map_manager|localization_launch|nav2_amcl/amcl|nav2_map_server/map_server|lifecycle_manager_localization|slam_toolbox|custom_nav\\.launch|bringup_gate_node|planner_node|smoother_node|tb3_mpc_controller|frontier_explorer_node" 2>/dev/null || true',
        'sleep 0.3',
      ],
      command: 'ros2 run custom_navigation auto_map_manager --ros-args '
          '-p mapping_mode:="${c.mappingMode}" '
          '-p existing_map_yaml:="$map" '
          '-p output_map_prefix:="$outputPrefix" '
          '-p auto_explore_first_run:=${c.autoExploreFirstRun} '
          '-p pil:=${c.pilEnabled} '
          '-p pil_transport:=ws'
          '${c.pilWsUrl.trim().isNotEmpty ? ' -p pil_ws_url:="${c.pilWsUrl.trim()}"' : ''}',
      killPattern: 'auto_map_manager|auto_map_orchestrator|localization_launch|nav2_amcl/amcl|nav2_map_server/map_server|lifecycle_manager_localization|slam_toolbox|custom_nav\\.launch|bringup_gate_node|planner_node|smoother_node|tb3_mpc_controller|frontier_explorer_node',
      requiresPackage: 'custom_navigation',
      missingHint: 'built with AMCL and automatic mapping support',
      startAllWait: const Duration(seconds: 3),
    ),
    const RosProcessDef(
      key: 'rviz',
      label: 'RViz (Mapping & Nav)',
      description: 'Live 3D map, LiDAR, TF, A* & spline paths, AMCL, cameras',
      command: 'rviz2 -d "\$(ros2 pkg prefix surveillance_sim)/share/surveillance_sim/rviz/mapping.rviz" --ros-args -p use_sim_time:=true',
      killPattern: 'rviz2|rviz_launch',
      requiresPackage: 'surveillance_sim',
      inStartAll: false,
      startAllWait: Duration(seconds: 2),
    ),
    const RosProcessDef(
      key: 'yolo',
      label: 'YOLO Perception',
      description: 'YOLOv8 activity detection (Walking / Running / Staying)',
      // ros2 run uses the system python shebang, so put the venv's packages
      // on PYTHONPATH as well as activating it.
      setupLines: [
        'source "\$HOME/yolo_env/bin/activate"',
        'export PYTHONPATH="\$(echo \$HOME/yolo_env/lib/python3*/site-packages):\$PYTHONPATH"',
      ],
      command: 'ros2 run vision_perception yolo_node',
      killPattern: 'yolo_node',
      requiresPackage: 'vision_perception',
      missingHint: 'built in Phase 6',
    ),
    const RosProcessDef(
      key: 'db_api',
      label: 'Analytics API',
      description: 'FastAPI + PostgreSQL for the Database section (port 8000)',
      setupLines: [
        'if ! pg_isready -q -h localhost -p 5432 2>/dev/null; then '
            'echo "[LAUNCHER] ERROR: PostgreSQL is not running on port 5432. '
            'First time: run backend/setup_wsl.sh. Otherwise: sudo service postgresql start"; '
            'exit 3; fi',
      ],
      command: '"\$HOME/db_env/bin/uvicorn" --app-dir "{launcher_dir}" '
          'main:app --host 0.0.0.0 --port 8000',
      killPattern: 'uvicorn --app-dir .*main:app',
      requiresFile: '\$HOME/db_env/bin/uvicorn',
      missingHint: 'one-time setup: bash backend/setup_wsl.sh in Ubuntu',
      bundledAssets: ['backend/main.py', 'backend/setup_local_db.py'],
      startAllWait: Duration(seconds: 1),
    ),
    const RosProcessDef(
      key: 'ai_api',
      label: 'AI Commander',
      description: 'Voice/text commands via Groq (port 5050)',
      command: '"\$HOME/ai_env/bin/uvicorn" --app-dir "{launcher_dir}" '
          'ai_server:app --host 0.0.0.0 --port 5050',
      killPattern: 'uvicorn --app-dir .*ai_server:app',
      requiresFile: '\$HOME/ai_env/bin/uvicorn',
      missingHint: 'one-time setup: bash ai_backend/setup_ai_wsl.sh in Ubuntu',
      bundledAssets: ['ai_backend/ai_server.py', 'ai_backend/app_schema.json'],
      startAllWait: Duration(seconds: 1),
    ),
    const RosProcessDef(
      key: 'remote_bridge',
      label: 'Web & Mobile Bridge',
      description: 'Hosts parallel Web Dashboard + Android API/WS (port 5055)',
      command: '"\$HOME/ai_env/bin/uvicorn" --app-dir "{launcher_dir}" '
          'remote_control_server:app --host 0.0.0.0 --port 5055',
      killPattern: 'uvicorn --app-dir .*remote_control_server:app',
      requiresFile: '\$HOME/ai_env/bin/uvicorn',
      missingHint: 'install ~/ai_env (same venv as AI Commander)',
      bundledAssets: ['backend/remote_control_server.py'],
      startAllWait: Duration(seconds: 1),
    ),
    const RosProcessDef(
      key: 'mock',
      label: 'Mock Data (testing)',
      description: 'Fake YOLO / map / AMCL / paths; pauses for real nodes',
      command: 'python3 "{launcher_dir}/mock_ros.py"',
      killPattern: 'mock_ros.py',
      bundledAssets: ['ros_tools/mock_ros.py'],
      inStartAll: false,
    ),
  ];
}
