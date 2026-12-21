#!/usr/bin/env python3
"""Generate exact 2D occupancy grid maps (.pgm/.yaml) from Gazebo SDF worlds,
and verify camera calibration, robot spawn clearance, and actor trajectory clearance."""

from __future__ import annotations

import math
import os
import shutil
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import List, Tuple

import yaml

RES = 0.05
OX, OY = -8.5, -8.5
W, H = 340, 340  # 17.0m x 17.0m covering [-8.5, +8.5]

IGNORED_MODELS = {"floor", "corner_camera", "overhead_camera"}
WORLD_MAP_PAIRS = [
    ("warehouse_aisles.sdf", "warehouse_aisles"),
    ("office_corridor.sdf", "office_corridor"),
]
ROBOT_SPAWN = (6.2, 6.0)
MIN_CLEARANCE_M = 0.40


def parse_box_obstacles(root: ET.Element) -> List[Tuple[str, float, float, float, float, float]]:
    """Return list of (name, cx, cy, sx, sy, yaw) for all static box obstacles."""
    obstacles = []
    for model in root.findall(".//world/model"):
        name = model.attrib.get("name", "")
        if name in IGNORED_MODELS:
            continue
        pose_txt = model.findtext("pose", "0 0 0 0 0 0").strip()
        pose = [float(v) for v in pose_txt.split()]
        cx, cy, yaw = pose[0], pose[1], pose[5] if len(pose) >= 6 else 0.0
        size_txt = model.findtext(".//collision/geometry/box/size")
        if not size_txt:
            continue
        sx, sy, _sz = [float(v) for v in size_txt.split()]
        obstacles.append((name, cx, cy, sx, sy, yaw))
    return obstacles


def point_in_rot_box(px: float, py: float, cx: float, cy: float, sx: float, sy: float, yaw: float, pad: float = 0.0) -> bool:
    dx, dy = px - cx, py - cy
    c, s = math.cos(-yaw), math.sin(-yaw)
    lx = c * dx - s * dy
    ly = s * dx + c * dy
    return abs(lx) <= sx / 2.0 + pad and abs(ly) <= sy / 2.0 + pad


def is_clear(px: float, py: float, obstacles, pad: float = MIN_CLEARANCE_M) -> Tuple[bool, str]:
    for name, cx, cy, sx, sy, yaw in obstacles:
        if point_in_rot_box(px, py, cx, cy, sx, sy, yaw, pad=pad):
            return False, name
    return True, ""


def verify_cameras(root: ET.Element, cameras_cfg: dict, world_name: str) -> None:
    expected_map = {
        "overhead_camera": cameras_cfg["overhead_camera"],
        "corner_camera": cameras_cfg["corner_camera"],
    }
    for model_name, cfg in expected_map.items():
        model = root.find(f".//world/model[@name='{model_name}']")
        assert model is not None, f"{world_name}: missing model {model_name}"
        pose = [float(v) for v in model.findtext("pose").split()]
        for a, b in zip(pose, cfg["pose"]):
            assert math.isclose(a, b, abs_tol=1e-4), f"{world_name}: {model_name} pose mismatch {pose} vs {cfg['pose']}"
        hfov = float(model.findtext(".//sensor/camera/horizontal_fov"))
        assert math.isclose(hfov, float(cfg["hfov"]), abs_tol=1e-4), f"{world_name}: {model_name} hfov mismatch"


def verify_actor_and_spawn(root: ET.Element, obstacles, world_name: str) -> None:
    ok, hit = is_clear(*ROBOT_SPAWN, obstacles, pad=MIN_CLEARANCE_M)
    assert ok, f"{world_name}: robot spawn {ROBOT_SPAWN} too close to {hit}"

    actor = root.find(".//world/actor[@name='human_subject']")
    assert actor is not None, f"{world_name}: missing human_subject actor"
    prev_xy = None
    for traj in actor.findall("./script/trajectory"):
        for wp in traj.findall("waypoint"):
            pose = [float(v) for v in wp.findtext("pose").split()]
            xy = (pose[0], pose[1])
            ok, hit = is_clear(*xy, obstacles, pad=MIN_CLEARANCE_M)
            assert ok, f"{world_name}: actor waypoint {xy} too close to {hit}"
            if prev_xy is not None:
                dist = math.hypot(xy[0] - prev_xy[0], xy[1] - prev_xy[1])
                steps = max(1, int(math.ceil(dist / 0.1)))
                for k in range(1, steps):
                    t = k / steps
                    ix = prev_xy[0] + t * (xy[0] - prev_xy[0])
                    iy = prev_xy[1] + t * (xy[1] - prev_xy[1])
                    ok, hit = is_clear(ix, iy, obstacles, pad=MIN_CLEARANCE_M)
                    assert ok, f"{world_name}: actor segment {prev_xy}->{xy} hits {hit} near ({ix:.2f}, {iy:.2f})"
            prev_xy = xy


def render_map(obstacles, pgm_path: Path, yaml_path: Path) -> None:
    # PGM P5: row 0 is top of image (highest y)
    rows = bytearray(W * H)
    for img_r in range(H):
        iy = H - 1 - img_r
        wy = OY + (iy + 0.5) * RES
        row_off = img_r * W
        for ix in range(W):
            wx = OX + (ix + 0.5) * RES
            if abs(wx) > 8.1 or abs(wy) > 8.1:
                px = 128
            else:
                px = 254
                for _name, cx, cy, sx, sy, yaw in obstacles:
                    if point_in_rot_box(wx, wy, cx, cy, sx, sy, yaw):
                        px = 0
                        break
            rows[row_off + ix] = px

    pgm_path.write_bytes(f"P5\n{W} {H}\n255\n".encode("ascii") + bytes(rows))
    yaml_path.write_text(
        f"image: {pgm_path.name}\n"
        "mode: trinary\n"
        f"resolution: {RES:.3f}\n"
        f"origin: [{OX:.3f}, {OY:.3f}, 0.0]\n"
        "negate: 0\n"
        "occupied_thresh: 0.65\n"
        "free_thresh: 0.196\n",
        encoding="utf-8",
    )


def main() -> None:
    script_dir = Path(__file__).resolve().parent
    repo_root = script_dir.parent
    worlds_dir = repo_root / "src" / "surveillance_sim" / "worlds"
    repo_maps_dir = repo_root / "maps"
    cameras_yaml = repo_root / "src" / "vision_perception" / "config" / "cameras.yaml"
    home_maps_dir = Path.home() / "maps"

    cameras_cfg = yaml.safe_load(cameras_yaml.read_text(encoding="utf-8"))
    repo_maps_dir.mkdir(parents=True, exist_ok=True)
    home_maps_dir.mkdir(parents=True, exist_ok=True)

    for sdf_name, map_stem in WORLD_MAP_PAIRS:
        sdf_path = worlds_dir / sdf_name
        assert sdf_path.is_file(), f"Missing SDF: {sdf_path}"
        root = ET.parse(sdf_path).getroot()
        world = root.find("./world")
        assert world is not None and world.attrib.get("name") == "surveillance_world", (
            f"{sdf_name}: <world name> must be 'surveillance_world'"
        )
        obstacles = parse_box_obstacles(root)
        verify_cameras(root, cameras_cfg, sdf_name)
        verify_actor_and_spawn(root, obstacles, sdf_name)

        pgm_path = repo_maps_dir / f"{map_stem}.pgm"
        yaml_path = repo_maps_dir / f"{map_stem}.yaml"
        render_map(obstacles, pgm_path, yaml_path)
        shutil.copy2(pgm_path, home_maps_dir / pgm_path.name)
        shutil.copy2(yaml_path, home_maps_dir / yaml_path.name)
        print(f"OK: {sdf_name} ({len(obstacles)} box obstacles) -> {yaml_path.name} + {pgm_path.name}")


if __name__ == "__main__":
    main()
