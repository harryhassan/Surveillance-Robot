"""Milestone 3 verification tests for pan/tilt joints, bridge, and head tracking."""

from __future__ import annotations

import subprocess
import xml.etree.ElementTree as ET
from pathlib import Path

import yaml

PKG_ROOT = Path(__file__).resolve().parent.parent
SIM_ROOT = PKG_ROOT.parent / "surveillance_sim"
SDF_XACRO = SIM_ROOT / "urdf" / "gz_waffle.sdf.xacro"
URDF_FILE = SIM_ROOT / "urdf" / "turtlebot3_waffle.urdf"
BRIDGE_YAML = SIM_ROOT / "config" / "tb3_bridge.yaml"
APP_JS = PKG_ROOT / "web" / "app.js"


def test_sdf_xacro_expands_with_pan_tilt_and_controllers():
    res = subprocess.run(
        ["xacro", "namespace:=", str(SDF_XACRO)],
        capture_output=True,
        text=True,
        timeout=15,
        check=True,
    )
    root = ET.fromstring(res.stdout)

    joints = {j.attrib["name"]: j for j in root.iter("joint")}
    assert "camera_pan_joint" in joints
    assert "camera_tilt_joint" in joints

    pan = joints["camera_pan_joint"]
    assert pan.attrib["type"] == "revolute"
    assert pan.findtext("parent") == "base_link"
    assert pan.findtext("child") == "camera_pan_link"
    assert pan.findtext("axis/xyz") == "0 0 1"
    assert float(pan.findtext("axis/limit/lower")) == -1.57
    assert float(pan.findtext("axis/limit/upper")) == 1.57

    tilt = joints["camera_tilt_joint"]
    assert tilt.attrib["type"] == "revolute"
    assert tilt.findtext("parent") == "camera_pan_link"
    assert tilt.findtext("child") == "camera_link"
    assert tilt.findtext("axis/xyz") == "0 1 0"
    assert float(tilt.findtext("axis/limit/lower")) == -0.60
    assert float(tilt.findtext("axis/limit/upper")) == 0.60

    plugins = list(root.iter("plugin"))
    jsp = [p for p in plugins if "JointStatePublisher" in p.attrib.get("name", "")]
    assert len(jsp) == 1
    jsp_joints = {el.text for el in jsp[0].findall("joint_name")}
    assert {"wheel_left_joint", "wheel_right_joint", "camera_pan_joint", "camera_tilt_joint"} <= jsp_joints

    jpc = [p for p in plugins if "JointPositionController" in p.attrib.get("name", "")]
    assert len(jpc) == 2
    by_joint = {p.findtext("joint_name"): p.findtext("topic") for p in jpc}
    assert by_joint["camera_pan_joint"] == "/vr/camera_pan_cmd"
    assert by_joint["camera_tilt_joint"] == "/vr/camera_tilt_cmd"


def test_urdf_matches_pan_tilt_chain_and_preserves_frames():
    root = ET.parse(URDF_FILE).getroot()
    joints = {j.attrib["name"]: j for j in root.findall("joint")}
    links = {l.attrib["name"] for l in root.findall("link")}

    assert "camera_pan_joint" in joints and joints["camera_pan_joint"].attrib["type"] == "revolute"
    assert "camera_tilt_joint" in joints and joints["camera_tilt_joint"].attrib["type"] == "revolute"
    assert {"camera_pan_link", "camera_link", "camera_rgb_frame", "camera_depth_frame"} <= links


def test_tb3_bridge_yaml_adds_pan_tilt_and_keeps_contract():
    entries = yaml.safe_load(BRIDGE_YAML.read_text(encoding="utf-8"))
    by_topic = {
        (e.get("ros_topic_name") or e.get("topic_name")): e
        for e in entries
    }

    for legacy in ("joint_states", "odom", "tf", "scan", "cmd_vel"):
        assert legacy in by_topic, f"Legacy topic missing: {legacy}"

    assert by_topic["/vr/camera_pan_cmd"]["ros_type_name"] == "std_msgs/msg/Float64"
    assert by_topic["/vr/camera_pan_cmd"]["gz_type_name"] == "gz.msgs.Double"
    assert by_topic["/vr/camera_pan_cmd"]["direction"] == "ROS_TO_GZ"
    assert by_topic["/vr/camera_tilt_cmd"]["ros_type_name"] == "std_msgs/msg/Float64"
    assert by_topic["/vr/camera_tilt_cmd"]["gz_type_name"] == "gz.msgs.Double"
    assert by_topic["/vr/camera_tilt_cmd"]["direction"] == "ROS_TO_GZ"


def test_web_app_head_tracking_and_comfort_panel():
    js = APP_JS.read_text(encoding="utf-8")
    for token in (
        "PAN_LIMIT = 1.57",
        "TILT_LIMIT = 0.60",
        "HEAD_CMD_INTERVAL_MS",
        "/vr/camera_pan_cmd",
        "/vr/camera_tilt_cmd",
        "std_msgs/msg/Float64",
        "/joint_states",
        "sensor_msgs/msg/JointState",
        "gp.buttons[4]",
        "panelPivot.rotation.y",
        "panelPivot.rotation.x",
    ):
        assert token in js, f"Missing expected head-tracking token in app.js: {token}"
