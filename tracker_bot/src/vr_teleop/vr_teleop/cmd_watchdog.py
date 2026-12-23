#!/usr/bin/env python3
"""ROS 2 safety watchdog for Meta Quest 2 WebXR teleoperation.

Subscribes to `/vr/cmd_vel` (geometry_msgs/msg/Twist), clamps commands to
TurtleBot3 Waffle velocity limits, forwards them to `/cmd_vel`, and emits
exactly ONE zero Twist if `timeout_sec` (default 0.5 s) elapses without a new
command. Uses wall-clock time (`time.monotonic()`) so safety stops still fire
when Gazebo simulation time is paused. Stays silent while idle so autonomous
navigation and Flutter manual drive are never blocked.
"""

from __future__ import annotations

import json
import math
import time
from typing import Tuple

import rclpy
from geometry_msgs.msg import Twist
from rclpy.node import Node
from std_msgs.msg import String


def _clamp_finite(value: float, limit: float) -> float:
    if not math.isfinite(value):
        return 0.0
    if value > limit:
        return limit
    if value < -limit:
        return -limit
    return value


class WatchdogCore:
    """Pure-Python command clamping and timeout state machine."""

    def __init__(
        self,
        timeout_sec: float = 0.5,
        max_linear: float = 0.26,
        max_angular: float = 1.82,
    ) -> None:
        self.timeout_sec = max(0.05, float(timeout_sec))
        self.max_linear = abs(float(max_linear))
        self.max_angular = abs(float(max_angular))
        self.moving: bool = False
        self.timed_out: bool = False
        self.last_cmd_mono: float = 0.0
        self.last_v: float = 0.0
        self.last_w: float = 0.0

    def on_command(
        self, linear_x: float, angular_z: float, now_mono: float
    ) -> Tuple[float, float]:
        v = _clamp_finite(float(linear_x), self.max_linear)
        w = _clamp_finite(float(angular_z), self.max_angular)
        self.last_cmd_mono = now_mono
        self.last_v = v
        self.last_w = w
        self.moving = (v != 0.0) or (w != 0.0)
        self.timed_out = False
        return v, w

    def check_timeout(self, now_mono: float) -> bool:
        """Returns True once when a moving robot exceeds timeout_sec."""
        if not self.moving:
            return False
        if (now_mono - self.last_cmd_mono) >= self.timeout_sec:
            self.moving = False
            self.timed_out = True
            self.last_v = 0.0
            self.last_w = 0.0
            return True
        return False


class VrCmdWatchdogNode(Node):
    """Forwards `/vr/cmd_vel` -> `/cmd_vel` with clamping and 0.5 s auto-stop."""

    def __init__(self) -> None:
        super().__init__("vr_cmd_watchdog")
        self.declare_parameter("input_topic", "/vr/cmd_vel")
        self.declare_parameter("output_topic", "/cmd_vel")
        self.declare_parameter("timeout_sec", 0.5)
        self.declare_parameter("max_linear", 0.26)
        self.declare_parameter("max_angular", 1.82)

        in_topic = str(self.get_parameter("input_topic").value)
        out_topic = str(self.get_parameter("output_topic").value)
        timeout_sec = float(self.get_parameter("timeout_sec").value)
        max_linear = float(self.get_parameter("max_linear").value)
        max_angular = float(self.get_parameter("max_angular").value)

        self.core = WatchdogCore(
            timeout_sec=timeout_sec,
            max_linear=max_linear,
            max_angular=max_angular,
        )
        self._last_status_json: str = ""

        self.cmd_pub = self.create_publisher(Twist, out_topic, 10)
        self.status_pub = self.create_publisher(String, "/vr/watchdog_status", 10)
        self.create_subscription(Twist, in_topic, self._cmd_cb, 10)

        # Wall-clock timer (20 Hz) via threading-safe monotonic check.
        # In rclpy, Node.create_timer respects use_sim_time; passing a WallRate
        # via ROS clock type ensures timeout fires even if /clock pauses.
        from rclpy.clock import Clock, ClockType

        self._wall_clock = Clock(clock_type=ClockType.STEADY_TIME)
        self.create_timer(0.05, self._timer_cb, clock=self._wall_clock)

        self._publish_status()
        self.get_logger().info(
            f"vr_cmd_watchdog ready [{in_topic} -> {out_topic}, "
            f"timeout={timeout_sec:.2f}s, max_v={max_linear:.2f}m/s, "
            f"max_w={max_angular:.2f}rad/s]"
        )

    def _publish_twist(self, v: float, w: float) -> None:
        msg = Twist()
        msg.linear.x = v
        msg.angular.z = w
        self.cmd_pub.publish(msg)

    def _publish_status(self) -> None:
        payload = json.dumps(
            {
                "active": self.core.moving,
                "timed_out": self.core.timed_out,
                "v": round(self.core.last_v, 4),
                "w": round(self.core.last_w, 4),
                "timeout_sec": self.core.timeout_sec,
            }
        )
        if payload == self._last_status_json:
            return
        self._last_status_json = payload
        msg = String()
        msg.data = payload
        self.status_pub.publish(msg)

    def _cmd_cb(self, msg: Twist) -> None:
        v, w = self.core.on_command(
            msg.linear.x, msg.angular.z, time.monotonic()
        )
        self._publish_twist(v, w)
        self._publish_status()

    def _timer_cb(self) -> None:
        if self.core.check_timeout(time.monotonic()):
            self._publish_twist(0.0, 0.0)
            self._publish_status()
            self.get_logger().warn(
                f"Watchdog timeout ({self.core.timeout_sec:.2f}s): sent zero Twist to stop robot."
            )

    def stop_if_moving(self) -> None:
        if self.core.moving:
            self.core.moving = False
            self.core.last_v = 0.0
            self.core.last_w = 0.0
            try:
                self._publish_twist(0.0, 0.0)
            except Exception:
                pass


def main(args=None) -> None:
    rclpy.init(args=args)
    node = VrCmdWatchdogNode()
    try:
        rclpy.spin(node)
    except KeyboardInterrupt:
        pass
    finally:
        node.stop_if_moving()
        node.destroy_node()
        rclpy.try_shutdown()


if __name__ == "__main__":
    main()
