"""Talks to Chrome (or Edge, Chromium, Brave) directly, with nothing to install. Only what TopNote needs:
open a page, read it, type into it, print a PDF. https://chromedevtools.github.io/devtools-protocol/"""
import base64
import json
import os
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time
from contextlib import contextmanager
from pathlib import Path


class CDPError(Exception):
    pass


class Closed(CDPError):
    pass


def find_browser():
    """The browser on this computer. Every Windows has Edge."""
    if sys.platform == "darwin":
        names = ["Google Chrome", "Microsoft Edge", "Chromium", "Brave Browser"]
        places = [Path(root) / f"{n}.app/Contents/MacOS/{n}" for n in names for root in ("/Applications", Path.home() / "Applications")]
    elif os.name == "nt":
        roots = [os.environ[v] for v in ("ProgramFiles", "ProgramFiles(x86)", "LOCALAPPDATA") if os.environ.get(v)]
        ends = ["Google/Chrome/Application/chrome.exe", "Microsoft/Edge/Application/msedge.exe", "BraveSoftware/Brave-Browser/Application/brave.exe"]
        places = [Path(r) / e for e in ends for r in roots]
    else:
        names = ["google-chrome", "google-chrome-stable", "chromium", "chromium-browser", "microsoft-edge", "microsoft-edge-stable", "brave-browser"]
        places = [Path(d) / n for n in names for d in os.environ.get("PATH", "").split(os.pathsep) + ["/usr/bin", "/snap/bin"] if d]
    return next((str(p) for p in places if p.is_file()), "")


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


class Browser:
    def __init__(self, profile):
        port, path = (Path(profile) / "DevToolsActivePort").read_text().split()[:2]
        self.socket, self.count, self.events = Socket(port, path), 0, []

    def call(self, method, params=None, session=None, timeout=30):
        self.count += 1
        number = self.count
        self.socket.send(json.dumps({"id": number, "method": method, "params": params or {}, **({"sessionId": session} if session else {})}))
        until = time.monotonic() + timeout
        while (left := until - time.monotonic()) > 0:
            text = self.socket.receive(left)
            if text is None:
                break
            said = json.loads(text)
            if said.get("id") == number:
                if "error" in said:
                    raise CDPError(f"{method}: {said['error'].get('message')}")
                return said.get("result", {})
            if "method" in said:
                self.events = self.events[-200:] + [said]
        raise CDPError(f"{method}: no answer in time")

    def wait(self, test, timeout):
        until = time.monotonic() + timeout
        while True:
            for event in self.events:
                if test(event):
                    return event
            left = until - time.monotonic()
            text = self.socket.receive(left) if left > 0 else None
            if text is None:
                raise CDPError("the page did not load in time")
            said = json.loads(text)
            if "method" in said:
                self.events = self.events[-200:] + [said]

    def new_page(self, **how):
        target = self.call("Target.createTarget", {"url": "about:blank", **how})["targetId"]
        return Page(self, target)

    def close(self):
        self.socket.close()


VISIBLE = """s => [...document.querySelectorAll(s)].find(e => { const r = e.getBoundingClientRect();
return r.width && r.height && getComputedStyle(e).visibility !== 'hidden' })"""


class Page:
    def __init__(self, browser, target):
        self.browser, self.target = browser, target
        self.session = browser.call("Target.attachToTarget", {"targetId": target, "flatten": True})["sessionId"]
        self.call("Page.enable")
        self.call("Page.setLifecycleEventsEnabled", {"enabled": True})
        self.call("Emulation.setFocusEmulationEnabled", {"enabled": True})  # the page works as if you were looking at it

    def call(self, method, params=None, timeout=30):
        return self.browser.call(method, params, self.session, timeout)

    def goto(self, url, timeout=30):
        """Open an address and wait until its text is there."""
        self.browser.events = [e for e in self.browser.events if e.get("sessionId") != self.session]
        went = self.call("Page.navigate", {"url": url}, timeout)
        if went.get("errorText"):
            raise CDPError(went["errorText"])
        if went.get("loaderId"):
            self.browser.wait(lambda e: e.get("sessionId") == self.session and e["method"] == "Page.lifecycleEvent"
                              and e["params"].get("name") == "DOMContentLoaded" and e["params"].get("frameId") == went["frameId"], timeout)  # also after it jumped to another address

    def evaluate(self, function, *given, timeout=30):
        words = f"({function})({', '.join(json.dumps(x) for x in given)})"
        said = self.call("Runtime.evaluate", {"expression": words, "awaitPromise": True, "returnByValue": True}, timeout)
        if "exceptionDetails" in said:
            raise CDPError("the page could not do that")
        return said["result"].get("value")

    def text(self):
        for again in (True, True, False):  # a page that is just changing cannot answer
            try:
                return self.evaluate("() => document.body ? document.body.innerText : ''") or ""
            except Closed:
                raise
            except CDPError:
                if not again:
                    raise
                time.sleep(0.5)

    def addresses(self):
        """The address of the page and of the frames in it."""
        return self.evaluate("() => [location.href, ...[...document.querySelectorAll('iframe')].map(f => f.src)]") or []

    def fill(self, selector, text, timeout=30):
        """Type into the first visible box. Returns what is in it then."""
        until = time.monotonic() + timeout
        while not self.evaluate(f"s => {{ const e = ({VISIBLE})(s); if (e) {{ e.focus(); e.select() }} return !!e }}", selector):
            if time.monotonic() > until:
                raise CDPError("the box to type in did not come")
            time.sleep(0.2)
        self.call("Input.insertText", {"text": text})
        return self.evaluate(f"s => ({VISIBLE})(s)?.value || ''", selector)

    def enter(self):
        key = {"key": "Enter", "code": "Enter", "windowsVirtualKeyCode": 13, "nativeVirtualKeyCode": 13}
        self.call("Input.dispatchKeyEvent", {"type": "keyDown", "text": "\r", **key})
        self.call("Input.dispatchKeyEvent", {"type": "keyUp", **key})

    def cookies(self, address):
        return self.call("Network.getCookies", {"urls": [address]})["cookies"]

    def to_front(self):
        window = self.browser.call("Browser.getWindowForTarget", {"targetId": self.target})["windowId"]
        self.browser.call("Browser.setWindowBounds", {"windowId": window, "bounds": {"windowState": "normal"}})
        self.call("Page.bringToFront")

    def close(self):
        self.browser.call("Target.closeTarget", {"targetId": self.target}, timeout=5)


def wait_for_port(profile, proc, timeout=20):
    file, until = Path(profile) / "DevToolsActivePort", time.monotonic() + timeout
    while True:
        try:
            if len(file.read_text().split()) >= 2:
                return True
        except OSError:
            pass
        if proc.poll() is not None or time.monotonic() > until:
            return False
        time.sleep(0.1)


@contextmanager
def hidden(program):
    """A browser nobody sees, without your settings and gone afterwards."""
    profile = tempfile.mkdtemp(prefix="telenote-")
    try:
        proc = subprocess.Popen([program, "--headless=new", "--mute-audio", "--remote-debugging-port=0", f"--user-data-dir={profile}", "--no-first-run",
                                 "--disable-gpu", "--disable-extensions", "--disable-component-update", "--disable-background-networking", "about:blank"],
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        browser = None
        try:
            if not wait_for_port(profile, proc):
                raise CDPError("the browser did not start")
            browser = Browser(profile)
            yield browser
        finally:
            try:
                if browser:
                    browser.call("Browser.close", timeout=3)
            except (CDPError, OSError):
                pass
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
            if browser:
                browser.close()
    finally:
        shutil.rmtree(profile, ignore_errors=True)


def pdf(program, html, footer):
    """HTML as an A4 PDF. Nothing in it can run, and nothing is loaded from the internet."""
    with hidden(program) as browser:
        page = browser.new_page()
        page.call("Network.enable")
        page.call("Network.setBlockedURLs", {"urls": ["*"]})
        page.call("Emulation.setScriptExecutionDisabled", {"value": True})
        frame = page.call("Page.getFrameTree")["frameTree"]["frame"]["id"]
        page.call("Page.setDocumentContent", {"frameId": frame, "html": html})
        inch = 25.4
        said = page.call("Page.printToPDF", {"printBackground": True, "displayHeaderFooter": True, "headerTemplate": "<span></span>", "footerTemplate": footer,
                                             "paperWidth": 210 / inch, "paperHeight": 297 / inch, "marginTop": 14 / inch, "marginBottom": 16 / inch,
                                             "marginLeft": 14 / inch, "marginRight": 14 / inch}, timeout=60)
        return base64.b64decode(said["data"])
