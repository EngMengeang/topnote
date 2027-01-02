"""The bar's private door to the program. Only this computer, and only with the secret given at start."""
import hmac
import json
import os
import secrets
import threading
from pathlib import Path
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import pen

WEB = Path(__file__).resolve().parent / "web"
FILES = {"/player": ("player.html", "text/html; charset=utf-8"), "/": ("index.html", "text/html; charset=utf-8"), "/pen.html": ("pen.html", "text/html; charset=utf-8"), "/icon.svg": ("icon.svg", "image/svg+xml")}
RULES = ("default-src 'none'; connect-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; "
         "img-src 'self' data: https://i.ytimg.com; frame-src 'self' http://localhost:*; base-uri 'none'; form-action 'none'; frame-ancestors 'none'")
PLAYER = ("default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; frame-src https://www.youtube.com; "
          "base-uri 'none'; form-action 'none'; frame-ancestors http://127.0.0.1:* http://localhost:*")
_tickets = {}


def ticket(token):
    """An address that opens the window once."""
    name = secrets.token_urlsafe(24)
    _tickets[name] = token
    return name


PORT = 8765  # a fixed number, so a second copy of TopNote cannot start


def make_server(app, token, port=PORT):
    class Handler(BaseHTTPRequestHandler):
        timeout = 60  # a caller that says nothing is not waited for
        server_version, sys_version = "TopNote", ""

        def do_GET(self):
            """The window for Windows and Linux. The page holds no notes; it needs the secret to ask for them."""
            secret = _tickets.pop(self.path[6:], None) if self.path.startswith("/open/") and self.headers.get("Host") == f"127.0.0.1:{self.server.server_port}" else None
            if secret:
                self.send_response(303)
                self.send_header("Location", "/#" + secret)
                self.send_header("Cache-Control", "no-store")
                self.send_header("Referrer-Policy", "no-referrer")
                return self.end_headers()
            if self.path not in FILES or self.headers.get("Host") not in (f"127.0.0.1:{self.server.server_port}", f"localhost:{self.server.server_port}"):
                return self.send_error(404)
            name, kind = FILES[self.path]
            data = (WEB / name).read_bytes()
            self.send_response(200)
            for key, value in {"Content-Type": kind, "Content-Length": str(len(data)), "Cache-Control": "no-cache", "Content-Security-Policy": pen.strict(PLAYER if name == "player.html" else pen.RULES + "'self'" if name == "pen.html" else RULES, data),
                               "X-Content-Type-Options": "nosniff", "Referrer-Policy": "strict-origin-when-cross-origin"}.items():
                self.send_header(key, value)
            self.end_headers()
            self.wfile.write(data)

        def do_POST(self):
            own = {f"127.0.0.1:{self.server.server_port}", f"localhost:{self.server.server_port}"}
            given = self.headers.get("X-Telenote-Token", "")
            length = self.headers.get("Content-Length", "")
            if (self.path != "/api" or self.headers.get("Host") not in own or self.headers.get("Origin", f"http://{self.headers.get('Host')}") != f"http://{self.headers.get('Host')}"
                    or not hmac.compare_digest(given.encode("utf-8"), token.encode("utf-8"))
                    or not length.isdigit() or int(length) > 500_000):
                return self.send_error(403)
            try:
                result = app.request(json.loads(self.rfile.read(int(length)).decode("utf-8")))
            except Exception as e:
                print(f"Could not handle that: {type(e).__name__}: {e}")
                result = {"message": "Something went wrong with that. Your text is still on the page."}
            data = json.dumps(result).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)

        def log_message(self, *args):
            pass

    class Server(ThreadingHTTPServer):
        allow_reuse_address = os.name != "nt"  # on Windows it would let a second copy start on the same number
        daemon_threads = True

    return Server(("127.0.0.1", port), Handler)


def start_in_background(app, token):
    try:
        server = make_server(app, token)
    except OSError:
        return None
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return f"http://127.0.0.1:{PORT}/"
