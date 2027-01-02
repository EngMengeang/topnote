"""What you write and draw by hand. Each drawing is one picture, Pen/<id>.svg; the note says [pen:<id>] where it belongs.
The strokes are kept inside the picture, so you can go on with it later. The AI never gets any of it."""
import base64
import hashlib
import hmac
import json
import math
import os
import re
import secrets
import socket
import threading
import time
from collections import deque
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import qr
import trash

MARK = re.compile(r"\[pen:([0-9a-f]{10})\]")
LINE = re.compile(r"\s*\[pen:([0-9a-f]{10})\]\s*")
WIDE, LONG = 1000, 40000  # the paper: every screen is 1000 wide
PAGE = Path(__file__).resolve().parent / "web" / "pen.html"
RULES = ("default-src 'none'; connect-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:; "
         "base-uri 'none'; form-action 'none'; frame-ancestors ")
IDLE = 300  # seconds without the computer's own page: then the phone's door closes


def settle(body, ids):
    """Each drawing of the draft is in the note once, on a line of its own, also if the AI moved or lost it."""
    left = list(dict.fromkeys(ids))

    def one(match):
        if match.group(1) not in left:
            return ""
        left.remove(match.group(1))
        return f"\n[pen:{match.group(1)}]\n"
    body = re.sub(r"[ \t]*(?:(?<=\n)[-•*][ \t]*)?\[pen:([0-9a-f]{10})\][ \t]*", one, "\n" + body)
    body = re.sub(r"\n{3,}", "\n\n", body).strip("\n")
    return "\n\n".join([body] * bool(body) + [f"[pen:{x}]" for x in left])


def clean(stroke):
    """One line of a pen: numbers and a colour, and nothing else. None if it is something else."""
    try:
        points = [float(x) for x in stroke["p"]]
        if not (re.fullmatch(r"[A-Za-z0-9]{1,16}", stroke["k"]) and stroke["t"] in ("pen", "marker") and re.fullmatch(r"#[0-9a-f]{6}", stroke["c"])
                and points and len(points) % 3 == 0 and len(points) <= 60000 and all(map(math.isfinite, points))):
            return None
        ends = (WIDE, LONG, 1)
        points = [round(min(max(x, 0), ends[i % 3]), 2 if i % 3 == 2 else 1) for i, x in enumerate(points)]
        return {"k": stroke["k"], "t": stroke["t"], "c": stroke["c"], "w": round(min(max(float(stroke["w"]), 0.5), 60), 1), "p": points}
    except (KeyError, TypeError, ValueError, OverflowError):
        return None


def path(s):
    """The line as a picture. A pen gets thicker when you press; a marker lets you see through."""
    p = s["p"]
    dots = [(p[i], p[i + 1], p[i + 2]) for i in range(0, len(p), 3)]
    if len(dots) == 1:
        dots.append((dots[0][0] + 0.1, dots[0][1], dots[0][2]))
    steps, at = [], dots[0]
    for i in range(1, len(dots)):
        a, b = dots[i], dots[min(i + 1, len(dots) - 1)]
        to = ((a[0] + b[0]) / 2, (a[1] + b[1]) / 2)
        wide = s["w"] if s["t"] == "marker" else round(s["w"] * (0.35 + 1.3 * a[2]) * 2) / 2 or 0.5
        steps.append((wide, at, a, to))
        at = to
    out, last, d = [], None, ""
    for wide, start, a, to in steps:
        if wide != last:
            if d:
                out.append(f'<path stroke-width="{last:g}" d="{d}"/>')
            last, d = wide, f"M{start[0]:.1f} {start[1]:.1f}"
        d += f"Q{a[0]:.1f} {a[1]:.1f} {to[0]:.1f} {to[1]:.1f}"
    out.append(f'<path stroke-width="{last:g}" d="{d}"/>')
    return f'<g stroke="{s["c"]}"{" stroke-opacity=" + chr(34) + "0.35" + chr(34) if s["t"] == "marker" else ""}>{"".join(out)}</g>'


class Page:
    def __init__(self, file):
        self.file, self.strokes, self.cache = file, {}, {}
        self.rev = int(time.time() * 1000)  # always more than before TopNote was started again
        self.log = deque(maxlen=400)
        try:
            kept = re.search(r"<metadata>(.*?)</metadata>", file.read_text(encoding="utf-8"), re.S)
            for s in map(clean, json.loads(kept.group(1)) if kept else []):
                if s:
                    self.put(s)
        except (OSError, ValueError):
            pass

    def put(self, s):
        self.strokes[s["k"]] = s
        self.cache[s["k"]] = path(s), json.dumps(s, separators=(",", ":"))

    def change(self, add, gone):
        new = [s for s in map(clean, add) if s and s["k"] not in self.strokes][:max(0, 20000 - len(self.strokes))]
        off = [k for k in map(str, gone) if k in self.strokes]
        for s in new:
            self.put(s)
        for k in off:
            del self.strokes[k], self.cache[k]
        if new or off:
            self.rev += 1
            self.log.append((self.rev, [s["k"] for s in new], off))
            self.save()

    def since(self, rev):
        """What is new for a screen that has seen everything up to rev."""
        if rev == self.rev:
            return {"rev": self.rev, "add": [], "gone": []}
        if not self.log or not isinstance(rev, int) or rev < self.log[0][0] - 1 or rev > self.rev:
            return {"rev": self.rev, "all": list(self.strokes.values())}
        late = [x for x in self.log if x[0] > rev]
        return {"rev": self.rev, "add": [self.strokes[k] for _, new, _ in late for k in new if k in self.strokes],
                "gone": [k for _, _, off in late for k in off if k not in self.strokes]}

    def svg(self):
        if not self.strokes:
            return ""
        low = max(y + s["w"] for s in self.strokes.values() for y in s["p"][1::3])
        high = min(y - s["w"] for s in self.strokes.values() for y in s["p"][1::3])
        top = max(0, math.floor(high) - 30)
        tall = max(120, math.ceil(low) + 30 - top)
        return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 {top} {WIDE} {tall}" width="{WIDE}" height="{tall}" fill="none" stroke-linecap="round" stroke-linejoin="round">'
                + "".join(shown for shown, _ in self.cache.values()) + "<metadata>[" + ",".join(kept for _, kept in self.cache.values()) + "]</metadata></svg>")

    def save(self):
        if not self.strokes and not self.file.exists():
            return
        self.file.parent.mkdir(exist_ok=True)
        new = self.file.with_name(self.file.name + ".saving")
        new.write_text(self.svg(), encoding="utf-8")
        os.replace(new, self.file)  # whole or not at all


class Pens:
    def __init__(self, folder):
        self.folder = folder  # asked each time: you can move your notes
        self.lock = threading.RLock()
        self.pages, self.door = {}, None

    def page(self, name):
        if not re.fullmatch(r"[0-9a-f]{10}", str(name)):
            raise ValueError("not a drawing")
        file = self.folder() / f"{name}.svg"
        if file not in self.pages:
            if len(self.pages) > 30:
                self.pages.clear()
            self.pages[file] = Page(file)
        return self.pages[file]

    def svg(self, name):
        with self.lock:
            return re.sub(r"<metadata>.*?</metadata>", "", self.page(name).svg(), flags=re.S)

    def changed(self, body):
        """When the drawings of a note changed last."""
        files = [self.folder() / f"{x}.svg" for x in MARK.findall(body)]
        return max((f.stat().st_mtime for f in files if f.exists()), default=0)

    def sync(self, name, wanted):
        add, gone = wanted.get("add") or [], wanted.get("gone") or []
        with self.lock:
            page = self.page(name)
            page.change(add if isinstance(add, list) else [], gone if isinstance(gone, list) else [])
            return page.since(wanted.get("rev"))

    def request(self, wanted):
        """From the computer's own window."""
        if wanted.get("new"):
            return {"id": secrets.token_hex(5)}
        name = str(wanted.get("id", ""))
        if wanted.get("image"):
            return {"svg": self.svg(name)}
        if "share" in wanted:
            self.shut()
            if not wanted["share"]:
                return {}
            self.page(name)
            try:
                self.door = Door(self, name)
            except OSError:
                return {"problem": "TopNote could not find your Wi-Fi. Connect this computer to it, then try again."}
            return {"url": self.door.url, "qr": qr.svg(self.door.url)}
        door = self.door
        if door and door.name == name:
            door.seen = time.monotonic()
        return {**self.sync(name, wanted), "guest": bool(door and door.name == name and time.monotonic() - door.guest < 6)}

    def shut(self):
        door, self.door = self.door, None
        if door:
            door.close()

    def tidy(self, kept):
        old = time.time() - 7 * 86400
        self.drop([f.stem for f in self.folder().glob("*.svg") if re.fullmatch(r"[0-9a-f]{10}", f.stem) and f.stat().st_mtime < old], kept)

    def drop(self, names, kept):
        """Their note was deleted: to the Trash, unless another note has them too."""
        files = [f for x in set(names) - set(MARK.findall(kept)) if (f := self.folder() / f"{x}.svg").exists()]
        if not files:
            return
        try:
            trash.put(files)
        except OSError:
            pass  # the note is gone; a picture that stays hurts nobody
        with self.lock:
            self.pages.clear()


def strict(rules, page):
    """Only the scripts that came with TopNote may run: each is named by its fingerprint."""
    prints = [base64.b64encode(hashlib.sha256(x).digest()).decode() for x in re.findall(rb"<script>(.*?)</script>", page.replace(b"\r\n", b"\n"), re.S)]
    return rules.replace("script-src 'unsafe-inline'", "script-src " + " ".join(f"'sha256-{x}'" for x in prints))


def address():
    """This computer on the Wi-Fi. Nothing is sent to find out."""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.connect(("192.0.2.1", 9))
        mine = s.getsockname()[0]
    if mine.startswith("127.") or mine == "0.0.0.0":
        raise OSError("no network")
    return mine


class Door:
    """A way in for your phone or tablet: to one drawing, with a secret code, only while it is open on the computer."""
    def __init__(self, pens, name, host=""):
        self.name, self.code = name, secrets.token_urlsafe(16)
        self.seen, self.guest = time.monotonic(), -100.0
        self.only, self.wrong = "", 0  # the first device with the code is the only one; who guesses finds the door shut
        door, host = self, host or address()

        class Handler(BaseHTTPRequestHandler):
            timeout = 15
            server_version, sys_version = "TopNote", ""

            def answer(self, data, kind, rules="'none'"):
                self.send_response(200)
                for key, value in {"Content-Type": kind, "Content-Length": str(len(data)), "Cache-Control": "no-store", "Content-Security-Policy": strict(RULES + rules, data) if kind.startswith("text/html") else RULES + rules,
                                   "X-Content-Type-Options": "nosniff", "Referrer-Policy": "no-referrer"}.items():
                    self.send_header(key, value)
                self.end_headers()
                self.wfile.write(data)

            def do_GET(self):
                if self.path != "/" or self.headers.get("Host") != door.host or not door.welcome(self.client_address[0]):
                    return self.send_error(404)
                self.answer(PAGE.read_bytes(), "text/html; charset=utf-8")

            def do_POST(self):
                length = self.headers.get("Content-Length", "")
                if not door.welcome(self.client_address[0]):
                    return self.send_error(403)
                if (self.path != "/api" or self.headers.get("Host") != door.host or self.headers.get("Origin", f"http://{door.host}") != f"http://{door.host}"
                        or not hmac.compare_digest(self.headers.get("X-Telenote-Token", "").encode("utf-8"), door.code.encode("utf-8"))
                        or not length.isdigit() or int(length) > 2_000_000):
                    door.wrong += 1
                    return self.send_error(403)
                door.only = door.only or self.client_address[0]
                try:
                    wanted = json.loads(self.rfile.read(int(length)).decode("utf-8"))["pen"]
                    data = pens.sync(door.name, {k: wanted.get(k) for k in ("rev", "add", "gone")})  # this drawing, and nothing else
                except (ValueError, KeyError, TypeError, AttributeError):
                    return self.send_error(400)
                door.guest = time.monotonic()
                self.answer(json.dumps(data).encode("utf-8"), "application/json")

            def log_message(self, *args):
                pass

        class Server(ThreadingHTTPServer):
            daemon_threads = True

            def handle_error(self, request, client):
                pass  # a phone that goes to sleep is no news

        try:
            self.server = Server((host, 8766), Handler)
        except OSError:
            self.server = Server((host, 0), Handler)
        self.host = f"{host}:{self.server.server_port}"
        self.url = f"http://{self.host}/#{self.code}"
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        threading.Thread(target=self.watch, args=(pens,), daemon=True).start()

    def welcome(self, device):
        return self.wrong < 20 and self.only in ("", device)

    def watch(self, pens):
        while pens.door in (None, self) and time.monotonic() - self.seen < IDLE:
            time.sleep(2)
            if pens.door is None and time.monotonic() - self.seen > 4:
                break
        if pens.door is self:
            pens.door = None
        self.close()

    def close(self):
        server, self.server = self.server, None
        if server:
            server.shutdown()
            server.server_close()
