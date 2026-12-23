"""Milestone 2 verification tests for vr_cmd_watchdog and WebXR drive controls."""

from __future__ import annotations

import math
import time
from pathlib import Path

from vr_teleop.cmd_watchdog import WatchdogCore

PKG_ROOT = Path(__file__).resolve().parent.parent
APP_JS = PKG_ROOT / "web" / "app.js"


def test_watchdog_clamps_to_waffle_limits():
    wd = WatchdogCore(timeout_sec=0.5, max_linear=0.26, max_angular=1.82)
    v, w = wd.on_command(1.5, -5.0, now_mono=10.0)
    assert math.isclose(v, 0.26)
    assert math.isclose(w, -1.82)
    assert wd.moving is True
    assert wd.timed_out is False

    v, w = wd.on_command(-0.9, 3.3, now_mono=10.1)
    assert math.isclose(v, -0.26)
    assert math.isclose(w, 1.82)


def test_watchdog_rejects_nan_and_inf():
    wd = WatchdogCore(timeout_sec=0.5, max_linear=0.26, max_angular=1.82)
    v, w = wd.on_command(float("nan"), float("inf"), now_mono=1.0)
    assert v == 0.0
    assert w == 0.0
    assert wd.moving is False


def test_watchdog_timeout_fires_once_then_silent():
    wd = WatchdogCore(timeout_sec=0.5, max_linear=0.26, max_angular=1.82)
    wd.on_command(0.2, 0.5, now_mono=100.0)

    # Heartbeat inside timeout keeps it alive.
    assert wd.check_timeout(100.4) is False
    wd.on_command(0.2, 0.5, now_mono=100.4)
    assert wd.check_timeout(100.8) is False

    # Past 0.5 s without new command -> fires exactly ONCE.
    assert wd.check_timeout(100.91) is True
    assert wd.moving is False
    assert wd.timed_out is True
    assert wd.last_v == 0.0 and wd.last_w == 0.0

    # Stays silent thereafter so nav/Flutter drive aren't blocked.
    assert wd.check_timeout(101.5) is False
    assert wd.check_timeout(105.0) is False


def test_watchdog_explicit_zero_disarms_timeout():
    wd = WatchdogCore(timeout_sec=0.5, max_linear=0.26, max_angular=1.82)
    wd.on_command(0.2, 0.0, now_mono=5.0)
    wd.on_command(0.0, 0.0, now_mono=5.1)
    assert wd.moving is False
    assert wd.check_timeout(6.0) is False


def test_web_app_drive_controls_and_safety_hooks():
    js = APP_JS.read_text(encoding="utf-8")
    assert "DEADZONE = 0.1" in js
    assert "MAX_LINEAR = 0.26" in js
    assert "MAX_ANGULAR = 1.82" in js
    assert "gp.buttons[1]" in js
    assert "/vr/cmd_vel" in js
    assert "geometry_msgs/msg/Twist" in js
    assert "sendZeroStop('XR session end')" in js
    assert "sendZeroStop('grip released'" in js or "grip released" in js
    assert "pendingReconnectStop" in js


def test_watchdog_ros_node_clamp_timeout_and_idle_silence():
    import rclpy
    from geometry_msgs.msg import Twist
    from rclpy.executors import SingleThreadedExecutor
    from rclpy.node import Node
    from vr_teleop.cmd_watchdog import VrCmdWatchdogNode

    rclpy.init()
    wd = VrCmdWatchdogNode()
    client = Node("vr_watchdog_test_client")
    executor = SingleThreadedExecutor()
    executor.add_node(wd)
    executor.add_node(client)
    rx = []
    sub = client.create_subscription(
        Twist,
        "/cmd_vel",
        lambda m: rx.append((time.monotonic(), m.linear.x, m.angular.z)),
        10,
    )
    pub = client.create_publisher(Twist, "/vr/cmd_vel", 10)
    try:
        deadline = time.monotonic() + 5.0
        while time.monotonic() < deadline:
            executor.spin_once(timeout_sec=0.05)
            if pub.get_subscription_count() >= 1 and sub.get_publisher_count() >= 1:
                break
        assert pub.get_subscription_count() >= 1 and sub.get_publisher_count() >= 1

        settle = time.monotonic() + 0.15
        while time.monotonic() < settle:
            executor.spin_once(timeout_sec=0.02)

        msg = Twist()
        msg.linear.x = 0.5
        msg.angular.z = -3.0
        t_pub = time.monotonic()
        pub.publish(msg)

        t_end = t_pub + 0.85
        while time.monotonic() < t_end:
            executor.spin_once(timeout_sec=0.02)

        assert len(rx) >= 2, f"Expected clamped + timeout zero, got {rx}"
        t1, v1, w1 = rx[0]
        t2, v2, w2 = rx[1]
        assert math.isclose(v1, 0.26, abs_tol=1e-4)
        assert math.isclose(w1, -1.82, abs_tol=1e-4)
        assert math.isclose(v2, 0.0, abs_tol=1e-6)
        assert math.isclose(w2, 0.0, abs_tol=1e-6)
        assert 0.45 <= (t2 - t1) <= 0.75, f"Unexpected timeout delay: {t2 - t1:.3f}s"

        count_after_stop = len(rx)
        t_idle = time.monotonic() + 0.35
        while time.monotonic() < t_idle:
            executor.spin_once(timeout_sec=0.05)
        assert len(rx) == count_after_stop, f"Unexpected idle msgs: {rx[count_after_stop:]}"
    finally:
        executor.shutdown()
        client.destroy_node()
        wd.destroy_node()
        rclpy.try_shutdown()
