/// Velocity limits for manual driving.
class DriveLimits {
  DriveLimits._();

  /// Hard caps from the assignment (SiL scenario 2): v ≤ 1.0 m/s, ω ≤ 2.0 rad/s.
  static const maxLinear = 1.0;
  static const maxAngular = 2.0;

  /// Lowest slider values.
  static const minLinear = 0.05;
  static const minAngular = 0.1;

  /// Start-up speeds (same as the Phase 1 buttons).
  static const defaultLinear = 0.2;
  static const defaultAngular = 0.8;

  /// Real TurtleBot3 Waffle spec, shown as a hint on the slider.
  static const waffleMaxLinear = 0.26;
  static const waffleMaxAngular = 1.82;
}
