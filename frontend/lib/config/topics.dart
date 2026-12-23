/// Every ROS topic the app uses, with its message type (ROS 2 Jazzy names).
/// Screens use these constants instead of hard-coding strings.
class RosTopic {
  final String name;
  final String type;
  const RosTopic(this.name, this.type);
}

class Topics {
  Topics._();

  // ---- Incoming (ROS -> app) ----
  static const surveillanceCamera = RosTopic(
      '/surveillance_camera/image_raw/compressed',
      'sensor_msgs/msg/CompressedImage');
  static const robotCamera = RosTopic(
      '/camera/image_raw/compressed', 'sensor_msgs/msg/CompressedImage');
  static const yoloAnnotated = RosTopic(
      '/yolo/annotated/compressed', 'sensor_msgs/msg/CompressedImage');
  static const yoloCornerAnnotated = RosTopic(
      '/yolo/corner/annotated/compressed', 'sensor_msgs/msg/CompressedImage');
  static const personActivity =
      RosTopic('/person_activity', 'std_msgs/msg/String');
  static const map = RosTopic('/map', 'nav_msgs/msg/OccupancyGrid');
  static const clock = RosTopic('/clock', 'rosgraph_msgs/msg/Clock');
  static const amclPose = RosTopic(
      '/amcl_pose', 'geometry_msgs/msg/PoseWithCovarianceStamped');
  static const plannedPath = RosTopic('/planned_path', 'nav_msgs/msg/Path');
  static const smoothedPath = RosTopic('/smoothed_path', 'nav_msgs/msg/Path');
  static const odom = RosTopic('/odom', 'nav_msgs/msg/Odometry');
  static const scan = RosTopic('/scan', 'sensor_msgs/msg/LaserScan');
  /// Optional (INTERFACES.md §4): idle / planning / following / reached / failed.
  static const navStatus = RosTopic('/nav_status', 'std_msgs/msg/String');
  static const orchestratorState = RosTopic('/orchestrator_state', 'std_msgs/msg/String');
  static const localizationState = RosTopic('/localization_state', 'std_msgs/msg/String');
  static const localizationReady = RosTopic('/localization_ready', 'std_msgs/msg/Bool');
  static const localizationError = RosTopic('/localization_error', 'std_msgs/msg/String');
  static const explorationStatus = RosTopic('/exploration_status', 'std_msgs/msg/String');
  static const plannerInfo = RosTopic('/planner_info', 'std_msgs/msg/String');

  // ---- Outgoing (app -> ROS) ----
  static const goalPose =
      RosTopic('/goal_pose', 'geometry_msgs/msg/PoseStamped');
  static const initialPose = RosTopic(
      '/initialpose', 'geometry_msgs/msg/PoseWithCovarianceStamped');
  static const orchestratorCommand = RosTopic('/orchestrator_cmd', 'std_msgs/msg/String');
  static const explorationCommand = RosTopic('/exploration_cmd', 'std_msgs/msg/String');
  static const plannerCommand = RosTopic('/planner_cmd', 'std_msgs/msg/String');
  /// Matches surveillance_sim/config/tb3_bridge.yaml.
  static const cmdVel = RosTopic('/cmd_vel', 'geometry_msgs/msg/Twist');
}
