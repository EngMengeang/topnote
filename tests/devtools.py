"""Looks inside the Windows app while it is tested. Only here: TopNote itself never opens a port for its browser."""
import base64
import json
import os
import socket
import struct
import sys
import threading
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import cdp
from cdp import CDPError, Closed


class Socket:
    """A web socket: one message out, one message in."""
    def __init__(self, port, path, timeout=30):
        self.sock = socket.create_connection(("127.0.0.1", int(port)), timeout)
        self.file = self.sock.makefile("rb")
        key = base64.b64encode(os.urandom(16)).decode()
        self.sock.sendall((f"GET {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                           f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n").encode())
        if b" 101 " not in self.file.readline():
            self.close()
            raise CDPError("this is not the browser TopNote started")
        while self.file.readline().strip():
            pass

    def _frame(self, kind, data):
        size, mask = len(data), os.urandom(4)
        head = bytes([0x80 | kind]) + (bytes([0x80 | size]) if size < 126 else bytes([0xfe]) + struct.pack(">H", size) if size < 65536
                                       else bytes([0xff]) + struct.pack(">Q", size))
        long = int.from_bytes((mask * (size // 4 + 1))[:size], "big") ^ int.from_bytes(data, "big")
        self.sock.sendall(head + mask + long.to_bytes(size, "big"))

    def send(self, text):
        self._frame(1, text.encode("utf-8"))

    def _read(self, size):
        data = self.file.read(size)
        if data is None or len(data) < size:
            raise Closed("the browser was closed")
        return data

    def receive(self, timeout):
        """The next message, or None if nothing comes in time."""
        parts = []
        while True:
            self.sock.settimeout(max(0.01, timeout) if not parts else 30)
            try:
                first = self.file.peek(1) if not parts else b"x"
            except (TimeoutError, socket.timeout):
                self.file = self.sock.makefile("rb")  # a reader that has timed out cannot be used again
                return None
            if not first:
                raise Closed("the browser was closed")
            self.sock.settimeout(30)
            one, two = self._read(2)
            size = two & 127
            size = struct.unpack(">H", self._read(2))[0] if size == 126 else struct.unpack(">Q", self._read(8))[0] if size == 127 else size
            data = self._read(size)
            if one & 15 == 8:
                raise Closed("the browser was closed")
            if one & 15 == 9:
                self._frame(10, data)
            elif one & 15 in (0, 1, 2):
                parts.append(data)
                if one & 0x80:
                    return b"".join(parts).decode("utf-8")

    def close(self):
        for thing in (self.file, self.sock):
            try:
                thing.close()
            except OSError:
                pass


class Port(cdp.Browser):
    def __init__(self, profile):
        port, path = (Path(profile) / "DevToolsActivePort").read_text().split()[:2]
        self.socket, self.gone = Socket(port, path), False
        self._news, self._count, self._answers, self._events = threading.Condition(), 0, {}, {}
        threading.Thread(target=self._hear, daemon=True).start()

    def _hear(self):
        try:
            while True:
                text = self.socket.receive(3600)
                if text:
                    self._heard(json.loads(text))
        except (CDPError, OSError, ValueError):
            pass
        with self._news:
            self.gone = True
            self._news.notify_all()

    def send(self, text):
        self.socket.send(text)
