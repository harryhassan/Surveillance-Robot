"""Zero-dependency RFC-6455 WebSocket client/server helpers (Python stdlib only).

Used by both ROS 2 planner_node (laptop) and pi_worker/main.py (Raspberry Pi 3)
so Processor-in-the-Loop path planning works over Wi-Fi/LAN WebSockets without
requiring any extra pip packages.
"""

from __future__ import annotations

import base64
import hashlib
import os
import socket
import struct
from typing import Tuple
from urllib.parse import urlparse

_WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

OP_CONT = 0x0
OP_TEXT = 0x1
OP_BINARY = 0x2
OP_CLOSE = 0x8
OP_PING = 0x9
OP_PONG = 0xA


class WebSocketError(RuntimeError):
    """Raised on RFC-6455 handshake or framing errors."""


def _recv_exact(sock: socket.socket, n: int) -> bytes:
    buf = bytearray()
    while len(buf) < n:
        chunk = sock.recv(n - len(buf))
        if not chunk:
            raise EOFError("WebSocket connection closed unexpectedly")
        buf.extend(chunk)
    return bytes(buf)


def _recv_http_headers(sock: socket.socket, limit: int = 16384) -> bytes:
    buf = bytearray()
    while b"\r\n\r\n" not in buf:
        chunk = sock.recv(1024)
        if not chunk:
            raise EOFError("Connection closed during WebSocket handshake")
        buf.extend(chunk)
        if len(buf) > limit:
            raise WebSocketError("WebSocket handshake header too large")
    idx = buf.index(b"\r\n\r\n") + 4
    if idx != len(buf):
        raise WebSocketError("Unexpected trailing bytes after WebSocket handshake")
    return bytes(buf)


def _parse_headers(raw_head: bytes) -> Tuple[str, dict]:
    text = raw_head.decode("iso-8859-1", errors="replace")
    lines = text.split("\r\n")
    start_line = lines[0] if lines else ""
    headers = {}
    for line in lines[1:]:
        if ":" in line:
            k, v = line.split(":", 1)
            headers[k.strip().lower()] = v.strip()
    return start_line, headers


def _accept_value(client_key: str) -> str:
    digest = hashlib.sha1((client_key + _WS_GUID).encode("ascii")).digest()
    return base64.b64encode(digest).decode("ascii")


def server_handshake(conn: socket.socket) -> str:
    """Perform RFC-6455 server upgrade handshake and return requested path."""
    raw_head = _recv_http_headers(conn)
    start_line, headers = _parse_headers(raw_head)
    parts = start_line.split(" ")
    if len(parts) < 2 or parts[0].upper() != "GET":
        conn.sendall(b"HTTP/1.1 400 Bad Request\r\n\r\n")
        raise WebSocketError(f"Invalid handshake request line: {start_line!r}")
    if headers.get("upgrade", "").lower() != "websocket":
        conn.sendall(b"HTTP/1.1 426 Upgrade Required\r\n\r\n")
        raise WebSocketError("Missing Upgrade: websocket header")
    client_key = headers.get("sec-websocket-key", "")
    if not client_key:
        conn.sendall(b"HTTP/1.1 400 Bad Request\r\n\r\n")
        raise WebSocketError("Missing Sec-WebSocket-Key header")

    accept = _accept_value(client_key)
    response = (
        "HTTP/1.1 101 Switching Protocols\r\n"
        "Upgrade: websocket\r\n"
        "Connection: Upgrade\r\n"
        f"Sec-WebSocket-Accept: {accept}\r\n\r\n"
    ).encode("ascii")
    conn.sendall(response)
    return parts[1]


def client_connect(ws_url: str, timeout_sec: float = 30.0) -> socket.socket:
    """Open a TCP socket and complete an RFC-6455 client handshake (ws://)."""
    parsed = urlparse(ws_url)
    if parsed.scheme != "ws":
        raise WebSocketError(f"Only ws:// URLs are supported (got {ws_url!r})")
    host = parsed.hostname
    if not host:
        raise WebSocketError(f"Missing host in WebSocket URL: {ws_url!r}")
    port = parsed.port or 80
    path = parsed.path or "/"
    if parsed.query:
        path = f"{path}?{parsed.query}"

    sock = socket.create_connection((host, port), timeout=timeout_sec)
    sock.settimeout(timeout_sec)
    try:
        key = base64.b64encode(os.urandom(16)).decode("ascii")
        expected_accept = _accept_value(key)
        host_header = f"{host}:{port}" if parsed.port else host
        req = (
            f"GET {path} HTTP/1.1\r\n"
            f"Host: {host_header}\r\n"
            "Upgrade: websocket\r\n"
            "Connection: Upgrade\r\n"
            f"Sec-WebSocket-Key: {key}\r\n"
            "Sec-WebSocket-Version: 13\r\n\r\n"
        ).encode("ascii")
        sock.sendall(req)

        raw_head = _recv_http_headers(sock)
        start_line, headers = _parse_headers(raw_head)
        if " 101 " not in f"{start_line} ":
            raise WebSocketError(f"WebSocket upgrade rejected: {start_line}")
        if headers.get("sec-websocket-accept", "") != expected_accept:
            raise WebSocketError("Invalid Sec-WebSocket-Accept from server")
        return sock
    except Exception:
        try:
            sock.close()
        except Exception:
            pass
        raise


def _xor_mask(data: bytes, mask: bytes) -> bytes:
    out = bytearray(data)
    mlen = len(mask)
    for i in range(len(out)):
        out[i] ^= mask[i % mlen]
    return bytes(out)


def send_frame(
    sock: socket.socket,
    payload: bytes,
    opcode: int = OP_TEXT,
    mask_payload: bool = False,
) -> None:
    """Send a single unfragmented RFC-6455 frame."""
    first = 0x80 | (opcode & 0x0F)
    length = len(payload)
    mask_bit = 0x80 if mask_payload else 0x00

    header = bytearray([first])
    if length < 126:
        header.append(mask_bit | length)
    elif length < 65536:
        header.append(mask_bit | 126)
        header.extend(struct.pack(">H", length))
    else:
        header.append(mask_bit | 127)
        header.extend(struct.pack(">Q", length))

    if mask_payload:
        mask = os.urandom(4)
        header.extend(mask)
        body = _xor_mask(payload, mask)
    else:
        body = payload

    sock.sendall(bytes(header) + body)


def send_text(sock: socket.socket, text: str, mask_payload: bool = False) -> None:
    send_frame(sock, text.encode("utf-8"), opcode=OP_TEXT, mask_payload=mask_payload)


def send_close(sock: socket.socket, mask_payload: bool = False) -> None:
    try:
        send_frame(sock, struct.pack(">H", 1000), opcode=OP_CLOSE, mask_payload=mask_payload)
    except Exception:
        pass


def recv_message(
    sock: socket.socket,
    expect_masked: bool = False,
    reply_masked: bool = False,
) -> Tuple[int, bytes]:
    """Receive a complete WebSocket message (reassembling continuations, replying to pings)."""
    fragments = bytearray()
    msg_opcode: int | None = None

    while True:
        b1, b2 = _recv_exact(sock, 2)
        fin = bool(b1 & 0x80)
        opcode = b1 & 0x0F
        is_masked = bool(b2 & 0x80)
        length = b2 & 0x7F

        if length == 126:
            (length,) = struct.unpack(">H", _recv_exact(sock, 2))
        elif length == 127:
            (length,) = struct.unpack(">Q", _recv_exact(sock, 8))

        if expect_masked and not is_masked:
            raise WebSocketError("Expected masked frame from WebSocket client")
        mask = _recv_exact(sock, 4) if is_masked else b""
        payload = _recv_exact(sock, length) if length else b""
        if is_masked and payload:
            payload = _xor_mask(payload, mask)

        if opcode == OP_CLOSE:
            return OP_CLOSE, payload
        if opcode == OP_PING:
            send_frame(sock, payload, opcode=OP_PONG, mask_payload=reply_masked)
            continue
        if opcode == OP_PONG:
            continue

        if opcode == OP_CONT:
            if msg_opcode is None:
                raise WebSocketError("Unexpected continuation frame")
            fragments.extend(payload)
        else:
            msg_opcode = opcode
            fragments = bytearray(payload)

        if fin:
            return msg_opcode, bytes(fragments)
