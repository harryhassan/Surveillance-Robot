#!/usr/bin/env python3
"""Frontier detection and autonomous SLAM exploration controller."""

from __future__ import annotations

import math
import subprocess
import time
from collections import deque
from dataclasses import dataclass
from pathlib import Path
from typing import List, Optional, Set, Tuple

import numpy as np
import rclpy
from geometry_msgs.msg import PoseStamped, Twist
from nav_msgs.msg import OccupancyGrid
from rclpy.node import Node
from std_msgs.msg import Bool, String
import tf2_ros

from custom_navigation.grid_map import GridMap
from custom_navigation.map_validator import validate_map_yaml
from custom_navigation.ros_utils import lookup_robot_pose, make_pose_stamped, transient_local_qos


@dataclass(frozen=True)
class FrontierCandidate:
    wx: float
    wy: float
    size: int
    score: float


def find_frontier_candidates(
    occ: np.ndarray,
    grid_map: GridMap,
    robot_xy: Tuple[float, float],
    min_cluster_size: int = 5,
    blacklist: Optional[Set[Tuple[int, int]]] = None,
    blacklist_radius_cells: int = 6,
) -> List[FrontierCandidate]:
    """Detect free cells adjacent to unknown (-1), cluster them, and return safe reachable targets."""
    h, w = occ.shape
    free_mask = occ == 0
    unknown_mask = occ == -1

    # 4-connected adjacency to unknown
    adj_unknown = np.zeros_like(free_mask, dtype=bool)
    adj_unknown[1:, :] |= unknown_mask[:-1, :]
    adj_unknown[:-1, :] |= unknown_mask[1:, :]
    adj_unknown[:, 1:] |= unknown_mask[:, :-1]
    adj_unknown[:, :-1] |= unknown_mask[:, 1:]

    frontier_mask = free_mask & adj_unknown
    visited = np.zeros_like(frontier_mask, dtype=bool)
    bl = blacklist or set()

    rx, ry = robot_xy
    candidates: List[FrontierCandidate] = []

    fr_rows, fr_cols = np.where(frontier_mask)
    for sr, sc in zip(fr_rows.tolist(), fr_cols.tolist()):
        if visited[sr, sc]:
            continue
        cluster: List[Tuple[int, int]] = []
        q = deque([(sr, sc)])
        visited[sr, sc] = True
        while q:
            r, c = q.popleft()
            cluster.append((r, c))
            for dr in (-1, 0, 1):
                for dc in (-1, 0, 1):
                    if dr == 0 and dc == 0:
                        continue
                    nr, nc = r + dr, c + dc
                    if 0 <= nr < h and 0 <= nc < w and not visited[nr, nc] and frontier_mask[nr, nc]:
                        visited[nr, nc] = True
                        q.append((nr, nc))

        if len(cluster) < min_cluster_size:
            continue

        mean_r = sum(p[0] for p in cluster) / len(cluster)
        mean_c = sum(p[1] for p in cluster) / len(cluster)
        rr, cc = grid_map.world_to_grid(rx, ry)

        # Sample multiple representative points so ring-shaped corner scans
        # never collapse to a single medoid inside the robot's minimum radius.
        med_cell = min(cluster, key=lambda p: (p[0] - mean_r) ** 2 + (p[1] - mean_c) ** 2)
        far_cell = max(cluster, key=lambda p: (p[0] - rr) ** 2 + (p[1] - cc) ** 2)
        sample_cells: List[Tuple[int, int]] = [med_cell, far_cell]
        if len(cluster) >= 12:
            quad_best: dict[int, Tuple[int, Tuple[int, int]]] = {}
            for p in cluster:
                ang = math.atan2(p[0] - rr, p[1] - cc)
                q_idx = int(((ang + math.pi) / (0.5 * math.pi))) % 4
                d2 = (p[0] - rr) ** 2 + (p[1] - cc) ** 2
                if q_idx not in quad_best or d2 > quad_best[q_idx][0]:
                    quad_best[q_idx] = (d2, p)
            sample_cells.extend(item[1] for item in quad_best.values())

        seen_samples: Set[Tuple[int, int]] = set()
        cluster_targets: List[Tuple[float, float]] = []
        for sr_p, sc_p in sample_cells:
            if (sr_p, sc_p) in seen_samples:
                continue
            seen_samples.add((sr_p, sc_p))
            target_rc: Optional[Tuple[int, int]] = (
                (sr_p, sc_p)
                if grid_map.is_free(sr_p, sc_p)
                else grid_map.nearest_free_cell(sr_p, sc_p, max_radius_cells=15)
            )
            if target_rc is None:
                continue
            tr, tc = target_rc
            if any(abs(tr - br) <= blacklist_radius_cells and abs(tc - bc) <= blacklist_radius_cells for br, bc in bl):
                continue
            wx, wy = grid_map.grid_to_world(tr, tc)
            dist = math.hypot(wx - rx, wy - ry)
            if dist < 0.35:
                continue
            if any(math.hypot(wx - ux, wy - uy) < 0.40 for ux, uy in cluster_targets):
                continue
            cluster_targets.append((wx, wy))
            # Favor larger frontiers that are reasonably close
            score = len(cluster) / (1.0 + 0.6 * dist)
            candidates.append(FrontierCandidate(wx=wx, wy=wy, size=len(cluster), score=score))

    candidates.sort(key=lambda c: c.score, reverse=True)
    return candidates


class FrontierExplorerNode(Node):
    """Autonomous frontier explorer for SLAM mode (single /goal_pose -> custom_navigation)."""

    def __init__(self) -> None:
        super().__init__("frontier_explorer_node")
        self.declare_parameter("map_frame", "map")
        self.declare_parameter("base_frame", "base_footprint")
        self.declare_parameter("inflation_radius_m", 0.38)
        self.declare_parameter("min_frontier_cells", 6)
        self.declare_parameter("goal_timeout_sec", 20.0)
        self.declare_parameter("stall_timeout_sec", 4.5)
        self.declare_parameter("stall_min_move_m", 0.15)
        self.declare_parameter("settle_empty_ticks", 5)
        self.declare_parameter("min_explore_sec", 6.0)
        self.declare_parameter("min_mapped_free_cells", 2000)
        self.declare_parameter("auto_start", True)
        self.declare_parameter("save_on_complete", True)
        self.declare_parameter("output_map_prefix", "~/maps/auto_map")

        self.map_frame = str(self.get_parameter("map_frame").value)
        self.base_frame = str(self.get_parameter("base_frame").value)
        self.inflation_radius_m = float(self.get_parameter("inflation_radius_m").value)
        self.min_frontier_cells = int(self.get_parameter("min_frontier_cells").value)
        self.goal_timeout_sec = float(self.get_parameter("goal_timeout_sec").value)
        self.stall_timeout_sec = float(self.get_parameter("stall_timeout_sec").value)
        self.stall_min_move_m = float(self.get_parameter("stall_min_move_m").value)
        self.settle_empty_ticks = int(self.get_parameter("settle_empty_ticks").value)
        self.min_explore_sec = float(self.get_parameter("min_explore_sec").value)
        self.min_mapped_free_cells = int(self.get_parameter("min_mapped_free_cells").value)
        self.save_on_complete = bool(self.get_parameter("save_on_complete").value)
        self.output_map_prefix = str(Path(str(self.get_parameter("output_map_prefix").value)).expanduser())

        self.state = "exploring" if bool(self.get_parameter("auto_start").value) else "idle"
        self.occ: Optional[np.ndarray] = None
        self.grid_map: Optional[GridMap] = None
        self._latest_map_msg: Optional[OccupancyGrid] = None
        self._map_dirty: bool = False
        self.active_goal: Optional[Tuple[float, float]] = None
        self.goal_sent_mono: float = 0.0
        self._last_progress_xy: Optional[Tuple[float, float]] = None
        self._last_progress_mono: float = 0.0
        self._empty_ticks: int = 0
        self.blacklist: Set[Tuple[int, int]] = set()
        self.saved_ok: bool = False
        self._started_mono: float = time.monotonic()
        self._blacklist_cleared_once: bool = False

        self.tf_buffer = tf2_ros.Buffer()
        self.tf_listener = tf2_ros.TransformListener(self.tf_buffer, self)

        latched = transient_local_qos(depth=1)
        self.goal_pub = self.create_publisher(PoseStamped, "/goal_pose", 10)
        self.stop_pub = self.create_publisher(Bool, "/stop_robot", 10)
        self.cmd_pub = self.create_publisher(Twist, "/cmd_vel", 10)
        self.status_pub = self.create_publisher(String, "/exploration_status", latched)

        self.create_subscription(OccupancyGrid, "/map", self._map_cb, latched)
        self.create_subscription(String, "/nav_status", self._nav_status_cb, 10)
        self.create_subscription(String, "/exploration_cmd", self._cmd_cb, 10)

        self.create_timer(0.25, self._tick)
        self._publish_status(self.state)
        self.get_logger().info(
            f"FrontierExplorerNode ready (state={self.state}, output={self.output_map_prefix})"
        )

    def _publish_status(self, status: str) -> None:
        self.state = status
        msg = String()
        msg.data = status
        self.status_pub.publish(msg)

    def _stop_motion(self) -> None:
        self.active_goal = None
        msg = Bool()
        msg.data = True
        self.stop_pub.publish(msg)

    def _map_cb(self, msg: OccupancyGrid) -> None:
        if msg.info.width <= 0 or msg.info.height <= 0:
            return
        # Defer expensive GridMap distance-transform rebuild to _tick().
        self._latest_map_msg = msg
        self._map_dirty = True

    def _rebuild_map_if_dirty(self) -> None:
        if not self._map_dirty or self._latest_map_msg is None:
            return
        msg = self._latest_map_msg
        self._map_dirty = False
        w, h = msg.info.width, msg.info.height
        self.occ = np.asarray(msg.data, dtype=np.int16).reshape((h, w))
        self.grid_map = GridMap.from_occupancy_data(
            msg.data,
            width=w,
            height=h,
            resolution=msg.info.resolution,
            origin_x=msg.info.origin.position.x,
            origin_y=msg.info.origin.position.y,
            inflation_radius_m=self.inflation_radius_m,
            occupied_thresh=50,
            treat_unknown_as_occupied=False,
        )

    def _nav_status_cb(self, msg: String) -> None:
        if self.state != "exploring" or self.active_goal is None:
            return
        if msg.data == "reached":
            self.get_logger().info("Reached frontier goal; selecting next frontier.")
            self.active_goal = None
        elif msg.data in ("failed", "blocked"):
            self.get_logger().warn(f"Frontier goal {msg.data}; blacklisting and retrying.")
            self._blacklist_active_goal()
            self.active_goal = None

    def _cmd_cb(self, msg: String) -> None:
        cmd = msg.data.strip().lower()
        if cmd in ("start", "resume"):
            self._publish_status("exploring")
        elif cmd == "pause":
            self._stop_motion()
            self._publish_status("paused")
        elif cmd == "stop":
            self._stop_motion()
            self._publish_status("stopped")
        elif cmd == "save":
            self._stop_motion()
            self._save_map()

    def _blacklist_active_goal(self) -> None:
        if self.active_goal is None or self.grid_map is None:
            return
        rc = self.grid_map.world_to_grid(*self.active_goal)
        self.blacklist.add(rc)

    def _save_map(self) -> bool:
        self._publish_status("saving_map")
        out_prefix = Path(self.output_map_prefix)
        out_prefix.parent.mkdir(parents=True, exist_ok=True)
        try:
            proc = subprocess.run(
                [
                    "ros2",
                    "run",
                    "nav2_map_server",
                    "map_saver_cli",
                    "-f",
                    str(out_prefix),
                    "--ros-args",
                    "-p",
                    "save_map_timeout:=10.0",
                    "-p",
                    "map_subscribe_transient_local:=true",
                ],
                capture_output=True,
                text=True,
                timeout=15.0,
                check=False,
            )
            yaml_path = Path(f"{out_prefix}.yaml")
            res = validate_map_yaml(yaml_path)
            if proc.returncode == 0 and res.ok:
                self.saved_ok = True
                self._publish_status("completed")
                self.get_logger().info(f"Saved and validated new map at {yaml_path}")
                return True
            self.get_logger().error(f"Map save/validation failed: rc={proc.returncode} err={res.error or proc.stderr}")
            self._publish_status("failed")
            return False
        except Exception as exc:
            self.get_logger().error(f"Map saver exception: {exc}")
            self._publish_status("failed")
            return False

    def _has_frontier_near(self, wx: float, wy: float, radius_cells: int = 16) -> bool:
        if self.occ is None or self.grid_map is None:
            return True
        h, w = self.occ.shape
        cr, cc = self.grid_map.world_to_grid(wx, wy)
        r0 = max(0, cr - radius_cells)
        r1 = min(h, cr + radius_cells + 1)
        c0 = max(0, cc - radius_cells)
        c1 = min(w, cc + radius_cells + 1)
        if r0 >= r1 or c0 >= c1:
            return False
        patch = self.occ[r0:r1, c0:c1]
        free_mask = patch == 0
        if not np.any(free_mask):
            return False
        unknown_mask = patch == -1
        if not np.any(unknown_mask):
            return False
        adj_unknown = np.zeros_like(free_mask, dtype=bool)
        adj_unknown[1:, :] |= unknown_mask[:-1, :]
        adj_unknown[:-1, :] |= unknown_mask[1:, :]
        adj_unknown[:, 1:] |= unknown_mask[:, :-1]
        adj_unknown[:, :-1] |= unknown_mask[:, 1:]
        return bool(np.any(free_mask & adj_unknown))

    def _tick(self) -> None:
        if self.state != "exploring":
            return
        self._rebuild_map_if_dirty()
        if self.occ is None or self.grid_map is None:
            return

        pose = lookup_robot_pose(self.tf_buffer, target_frame=self.map_frame)
        if pose is None:
            return

        rx, ry, _ = pose
        if self.active_goal is not None:
            now_mono = time.monotonic()
            if self._last_progress_xy is None:
                self._last_progress_xy = (rx, ry)
                self._last_progress_mono = now_mono
            elif math.hypot(rx - self._last_progress_xy[0], ry - self._last_progress_xy[1]) >= self.stall_min_move_m:
                self._last_progress_xy = (rx, ry)
                self._last_progress_mono = now_mono

            if not self._has_frontier_near(*self.active_goal):
                self.get_logger().info("Active frontier already cleared by LiDAR; retargeting next frontier.")
                self.active_goal = None
                self._last_progress_xy = None
            elif (now_mono - self.goal_sent_mono) > self.goal_timeout_sec:
                self.get_logger().warn("Frontier goal timed out; blacklisting.")
                self._blacklist_active_goal()
                self.active_goal = None
                self._last_progress_xy = None
            elif (now_mono - self._last_progress_mono) > self.stall_timeout_sec:
                self.get_logger().warn("Robot stalled on frontier goal; blacklisting.")
                self._blacklist_active_goal()
                self.active_goal = None
                self._last_progress_xy = None
            else:
                return

        candidates = find_frontier_candidates(
            self.occ,
            self.grid_map,
            (rx, ry),
            min_cluster_size=self.min_frontier_cells,
            blacklist=self.blacklist,
        )
        if not candidates:
            if self.blacklist and not self._blacklist_cleared_once:
                self.get_logger().info("No unblacklisted frontiers left; clearing blacklist once to retry.")
                self.blacklist.clear()
                self._blacklist_cleared_once = True
                self._empty_ticks = 0
                return
            free_cells = int(np.count_nonzero(self.occ == 0))
            elapsed = time.monotonic() - self._started_mono
            if (free_cells < self.min_mapped_free_cells or elapsed < self.min_explore_sec) and elapsed < 25.0:
                kick = Twist()
                kick.linear.x = 0.16
                kick.angular.z = 0.95
                self.cmd_pub.publish(kick)
                self._empty_ticks = 0
                return
            self._empty_ticks += 1
            if self._empty_ticks < self.settle_empty_ticks:
                return
            self._stop_motion()
            self.get_logger().info("All reachable frontiers exhausted.")
            if self.save_on_complete:
                self._save_map()
            else:
                self._publish_status("completed")
            return

        best = candidates[0]
        self.cmd_pub.publish(Twist())
        self.active_goal = (best.wx, best.wy)
        now_mono = time.monotonic()
        self.goal_sent_mono = now_mono
        self._last_progress_xy = (rx, ry)
        self._last_progress_mono = now_mono
        self._empty_ticks = 0
        now = self.get_clock().now().to_msg()
        self.goal_pub.publish(make_pose_stamped(best.wx, best.wy, 0.0, self.map_frame, now))
        self.get_logger().info(
            f"Exploring frontier ({best.wx:.2f}, {best.wy:.2f}) [cells={best.size}, candidates={len(candidates)}]"
        )


def main(args=None) -> None:
    rclpy.init(args=args)
    node = FrontierExplorerNode()
    try:
        rclpy.spin(node)
    except KeyboardInterrupt:
        pass
    finally:
        node._stop_motion()
        node.destroy_node()
        rclpy.try_shutdown()


if __name__ == "__main__":
    main()
