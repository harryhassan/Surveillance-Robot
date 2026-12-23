"""Milestone 1 verification tests for vr_teleop and camera rate config."""

from __future__ import annotations

import json
import threading
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path

from vr_teleop.web_server import create_http_server

PKG_ROOT = Path(__file__).resolve().parent.parent
WEB_DIR = PKG_ROOT / "web"
SDF_XACRO = PKG_ROOT.parent / "surveillance_sim" / "urdf" / "gz_waffle.sdf.xacro"


def test_web_assets_exist_and_nonempty():
    required = [
        WEB_DIR / "index.html",
        WEB_DIR / "app.js",
        WEB_DIR / "vendor" / "three.module.min.js",
        WEB_DIR / "vendor" / "roslib.min.js",
    ]
    for path in required:
        assert path.is_file(), f"Missing asset: {path}"
        size = path.stat().st_size
        if path.parent.name == "vendor":
            assert size > 10_000, f"Vendor JS looks too small ({size} bytes): {path}"
            head = path.read_text(encoding="utf-8", errors="ignore")[:200].lower()
            assert "<html" not in head, f"Vendor JS appears to be an HTML page: {path}"
        else:
            assert size > 200, f"Asset unexpectedly small ({size} bytes): {path}"


def test_http_server_health_and_static_routes():
    httpd = create_http_server("127.0.0.1", 0, str(WEB_DIR))
    port = httpd.server_address[1]
    thread = threading.Thread(target=httpd.serve_forever, daemon=True)
    thread.start()
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/health", timeout=3) as resp:
            assert resp.status == 200
            data = json.loads(resp.read().decode("utf-8"))
            assert data["ok"] is True
            assert data["milestone"] == 3
            assert data["port"] == port

        with urllib.request.urlopen(f"http://127.0.0.1:{port}/", timeout=3) as resp:
            assert resp.status == 200
            html = resp.read().decode("utf-8")
            assert "Enter VR" in html or "Checking WebXR" in html

        with urllib.request.urlopen(f"http://127.0.0.1:{port}/app.js", timeout=3) as resp:
            assert resp.status == 200
            js = resp.read().decode("utf-8")
            assert "queue_length" in js
            assert "createImageBitmap" in js
    finally:
        httpd.shutdown()
        httpd.server_close()


def test_tb3_rgb_camera_config_25fps_640x480():
    assert SDF_XACRO.is_file(), f"Missing SDF xacro: {SDF_XACRO}"
    tree = ET.parse(SDF_XACRO)
    root = tree.getroot()
    sensors = [s for s in root.iter("sensor") if s.attrib.get("name") == "tb3_rgb_camera"]
    assert len(sensors) == 1, "Expected exactly one tb3_rgb_camera sensor"
    sensor = sensors[0]
    assert sensor.findtext("update_rate") == "25"
    assert sensor.findtext("topic") == "/tb3_camera/image_raw"
    cam = sensor.find("camera")
    assert cam is not None
    assert cam.findtext("image/width") == "640"
    assert cam.findtext("image/height") == "480"
