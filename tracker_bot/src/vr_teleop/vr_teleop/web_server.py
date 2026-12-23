#!/usr/bin/env python3
"""Lightweight HTTP static server node for the Meta Quest 2 WebXR client."""

from __future__ import annotations

import functools
import http.server
import json
import mimetypes
import os
import socket
import threading
from pathlib import Path

import rclpy
from ament_index_python.packages import get_package_share_directory
from rclpy.node import Node

mimetypes.add_type("application/javascript", ".js")
mimetypes.add_type("text/css", ".css")
mimetypes.add_type("text/html", ".html")


def resolve_default_web_dir() -> str:
    """Resolve installed share/vr_teleop/web, falling back to source web/."""
    try:
        share_dir = Path(get_package_share_directory("vr_teleop")) / "web"
        if (share_dir / "index.html").is_file():
            return str(share_dir)
    except Exception:
        pass
    src_dir = Path(__file__).resolve().parent.parent / "web"
    return str(src_dir)


class ReusableThreadingHTTPServer(http.server.ThreadingHTTPServer):
    allow_reuse_address = True
    daemon_threads = True


class DualStackThreadingHTTPServer(ReusableThreadingHTTPServer):
    """Binds IPv6 :: with IPV6_V6ONLY=0 so both ::1 (localhost) and 127.0.0.1 work."""

    address_family = socket.AF_INET6

    def server_bind(self) -> None:
        self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
        super().server_bind()


def make_handler(web_dir: str, reported_port: int):
    class VrRequestHandler(http.server.SimpleHTTPRequestHandler):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=web_dir, **kwargs)

        def end_headers(self) -> None:
            self.send_header("Cache-Control", "no-store, max-age=0")
            self.send_header("X-Content-Type-Options", "nosniff")
            super().end_headers()

        def do_GET(self) -> None:
            if self.path.split("?", 1)[0] == "/health":
                payload = json.dumps(
                    {
                        "ok": True,
                        "port": self.server.server_address[1] or reported_port,
                        "milestone": 1,
                        "web_dir": web_dir,
                    }
                ).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(payload)))
                self.end_headers()
                self.wfile.write(payload)
                return
            super().do_GET()

        def log_message(self, format: str, *args) -> None:  # noqa: A002
            # Keep ROS console logs quiet except errors.
            return

    return VrRequestHandler


def create_http_server(
    host: str, port: int, web_dir: str
) -> ReusableThreadingHTTPServer:
    handler_cls = make_handler(web_dir=web_dir, reported_port=port)
    if host in ("", "0.0.0.0", "::"):
        try:
            return DualStackThreadingHTTPServer(("::", port), handler_cls)
        except OSError:
            return ReusableThreadingHTTPServer(("0.0.0.0", port), handler_cls)
    return ReusableThreadingHTTPServer((host, port), handler_cls)


class VrWebServerNode(Node):
    """Serves the bundled WebXR client over HTTP for Quest Browser via adb reverse."""

    def __init__(self) -> None:
        super().__init__("vr_web_server")
        self.declare_parameter("host", "0.0.0.0")
        self.declare_parameter("port", 8088)
        self.declare_parameter("web_dir", "")

        host = str(self.get_parameter("host").value)
        port = int(self.get_parameter("port").value)
        web_dir = str(self.get_parameter("web_dir").value).strip()
        if not web_dir:
            web_dir = resolve_default_web_dir()

        if not os.path.isdir(web_dir):
            raise FileNotFoundError(f"VR web directory not found: {web_dir}")

        self._httpd = create_http_server(host, port, web_dir)
        bind_host, actual_port = self._httpd.server_address[:2]
        self._thread = threading.Thread(target=self._httpd.serve_forever, daemon=True)
        self._thread.start()
        self.get_logger().info(
            f"vr_web_server listening on http://{bind_host}:{actual_port}/ (dir={web_dir})"
        )

    def shutdown(self) -> None:
        try:
            self._httpd.shutdown()
            self._httpd.server_close()
        except Exception:
            pass


def main(args=None) -> None:
    rclpy.init(args=args)
    node = VrWebServerNode()
    try:
        rclpy.spin(node)
    except KeyboardInterrupt:
        pass
    finally:
        node.shutdown()
        node.destroy_node()
        rclpy.try_shutdown()


if __name__ == "__main__":
    main()
