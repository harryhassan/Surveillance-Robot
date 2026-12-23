"""WebSocket Processor-in-the-Loop (PIL) client for Raspberry Pi 3 path planning.

Zero external dependencies: uses custom_navigation.ws_proto (stdlib RFC-6455).
Talks to pi_worker/main.py --ws-listen over Wi-Fi/LAN WebSocket (default port 8766)
using JSON envelopes carrying base64 map files and returning a base64 tar.gz output archive.
"""

from __future__ import annotations

import base64
import hashlib
import json
import os
import shutil
import socket
import threading
import time
from typing import Optional, Tuple
from urllib.parse import urlparse

from custom_navigation.pil_uart_client import (
    PilPlanError,
    PilPlanResult,
    parse_trajectory_csv,
    parse_xy_csv,
    safe_extract_tar_gz,
)
from custom_navigation.ws_proto import (
    OP_CLOSE,
    client_connect,
    recv_message,
    send_close,
    send_text,
)


class PilWsClient:
    """Thread-safe persistent WebSocket client for running path planning on Raspberry Pi 3."""

    def __init__(
        self,
        ws_url: str,
        output_dir: str = "~/pil_output",
        timeout_sec: float = 30.0,
        cache_map: bool = True,
        yaml_name: str = "sim_world.yaml",
        pgm_name: str = "sim_world.pgm",
    ) -> None:
        self.ws_url = ws_url.strip()
        self.output_dir = os.path.expanduser(output_dir)
        self.timeout_sec = float(timeout_sec)
        self.cache_map = bool(cache_map)
        self.yaml_name = yaml_name
        self.pgm_name = pgm_name

        self._lock = threading.Lock()
        self._sock = None
        self._last_map_digest: Optional[str] = None

    def close(self) -> None:
        with self._lock:
            self._reset_sock()

    def is_reachable(self, timeout_sec: float = 1.5) -> bool:
        """Fast TCP check to verify the Raspberry Pi WebSocket server is listening."""
        if not self.ws_url:
            return False
        try:
            parsed = urlparse(self.ws_url)
            host = parsed.hostname
            if not host:
                return False
            port = parsed.port or (443 if parsed.scheme == "wss" else 80)
            with socket.create_connection((host, port), timeout=timeout_sec):
                return True
        except OSError:
            return False

    def _reset_sock(self) -> None:
        if self._sock is not None:
            try:
                send_close(self._sock, mask_payload=True)
            except Exception:
                pass
            try:
                self._sock.close()
            except Exception:
                pass
            self._sock = None
        self._last_map_digest = None

    def _ensure_sock(self):
        if self._sock is not None:
            return self._sock
        self._sock = client_connect(self.ws_url, timeout_sec=self.timeout_sec)
        self._last_map_digest = None
        return self._sock

    def plan_over_ws(
        self,
        yaml_bytes: bytes,
        pgm_bytes: bytes,
        start_xy: Tuple[float, float],
        goal_xy: Tuple[float, float],
        robot_radius_m: float = 0.22,
        safety_margin_m: float = 0.03,
        heuristic: str = "octile",
        smoother: str = "cubic",
        snap: bool = True,
    ) -> PilPlanResult:
        """Send map (when changed) + command to Pi over WebSocket and parse output/."""
        if not self.ws_url:
            raise PilPlanError("PIL WebSocket URL is empty")

        digest = hashlib.sha256(yaml_bytes + pgm_bytes).hexdigest()
        cmd = (
            f"python3 main.py --map {self.yaml_name} "
            f"--start {start_xy[0]:.4f} {start_xy[1]:.4f} "
            f"--goal {goal_xy[0]:.4f} {goal_xy[1]:.4f} "
            f"--robot-radius {robot_radius_m:.4f} "
            f"--safety-margin {safety_margin_m:.4f} "
            f"--heuristic {heuristic} "
            f"--smoother {smoother} "
            f"--no-plot"
        )
        if snap:
            cmd += " --snap"

        with self._lock:
            t0 = time.monotonic()
            need_map = (not self.cache_map) or (digest != self._last_map_digest)
            try:
                archive_bytes, sent_map = self._transact_with_retry(
                    yaml_bytes, pgm_bytes, cmd, need_map
                )
            except PilPlanError:
                raise
            except Exception as exc:
                self._reset_sock()
                raise PilPlanError(str(exc)) from exc

            if sent_map:
                self._last_map_digest = digest

            os.makedirs(self.output_dir, exist_ok=True)
            out_subdir = os.path.join(self.output_dir, "output")
            shutil.rmtree(out_subdir, ignore_errors=True)
            safe_extract_tar_gz(archive_bytes, self.output_dir)

            waypoints_path = os.path.join(out_subdir, "waypoints.csv")
            traj_path = os.path.join(out_subdir, "trajectory.csv")
            if not os.path.isfile(waypoints_path) or not os.path.isfile(traj_path):
                raise PilPlanError(
                    f"Pi WebSocket output archive missing CSVs in {out_subdir}"
                )

            waypoints = parse_xy_csv(waypoints_path)
            trajectory = parse_trajectory_csv(traj_path)
            if not waypoints or not trajectory:
                raise PilPlanError("Pi WebSocket returned empty waypoints or trajectory CSV")

            return PilPlanResult(
                waypoints_xy=waypoints,
                trajectory_xyyaw=trajectory,
                output_dir=out_subdir,
                map_sent=sent_map,
                elapsed_sec=time.monotonic() - t0,
            )

    # Alias for symmetry
    plan = plan_over_ws

    def _transact_with_retry(
        self, yaml_bytes: bytes, pgm_bytes: bytes, cmd: str, send_map: bool
    ) -> Tuple[bytes, bool]:
        try:
            return self._do_transact(yaml_bytes, pgm_bytes, cmd, send_map), send_map
        except PilPlanError as exc:
            msg = str(exc).lower()
            if (not send_map) and (
                "no map yaml" in msg or "not found" in msg or "missing" in msg
            ):
                self._last_map_digest = None
                return self._do_transact(yaml_bytes, pgm_bytes, cmd, True), True
            raise
        except Exception:
            self._reset_sock()
            return self._do_transact(yaml_bytes, pgm_bytes, cmd, True), True

    def _do_transact(
        self, yaml_bytes: bytes, pgm_bytes: bytes, cmd: str, send_map: bool
    ) -> bytes:
        sock = self._ensure_sock()
        files = {}
        if send_map:
            files[self.yaml_name] = base64.b64encode(yaml_bytes).decode("ascii")
            files[self.pgm_name] = base64.b64encode(pgm_bytes).decode("ascii")
        payload = json.dumps({"cmd": cmd, "files": files})
        send_text(sock, payload, mask_payload=True)

        opcode, raw = recv_message(sock, expect_masked=False, reply_masked=True)
        if opcode == OP_CLOSE:
            self._reset_sock()
            raise ConnectionError("Pi WebSocket server closed connection")

        resp = json.loads(raw.decode("utf-8"))
        if not resp.get("ok"):
            raise PilPlanError(str(resp.get("error", "Pi WebSocket planning failed")))
        archive_b64 = resp.get("archive_b64")
        if not archive_b64:
            raise PilPlanError("Pi WebSocket response missing archive_b64")
        return base64.b64decode(archive_b64)
