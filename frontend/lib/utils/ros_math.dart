import 'dart:math' as math;

/// Yaw (rotation about Z, radians, −π..π) from a ROS quaternion map
/// `{x, y, z, w}`.
double yawFromQuaternion(Map q) {
  final x = (q['x'] as num).toDouble();
  final y = (q['y'] as num).toDouble();
  final z = (q['z'] as num).toDouble();
  final w = (q['w'] as num).toDouble();
  return math.atan2(2 * (w * z + x * y), 1 - 2 * (y * y + z * z));
}

double radToDeg(double r) => r * 180 / math.pi;
