"""Talks to Chrome (or Edge, Chromium, Brave) directly, with nothing to install. Only what TopNote needs:
open a page, read it, type into it, print a PDF. https://chromedevtools.github.io/devtools-protocol/"""
import base64
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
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


class Browser:
    """One browser that TopNote started. They talk through a private pipe: there is no open port, so no other program can steer it.
    When TopNote ends, the pipe ends, and the browser closes by itself."""
    def __init__(self, program, flags):
        ours, theirs = os.pipe(), os.pipe()  # (read, write): from the browser to us, and from us to the browser
        try:
            self.proc = _launch(program, flags, theirs[0], ours[1])
        except BaseException:
            os.close(ours[0])
            os.close(theirs[1])
            raise
        finally:
            os.close(theirs[0])
            os.close(ours[1])
        self._out, self._writing, self._news = theirs[1], threading.Lock(), threading.Condition()
        self._count, self._answers, self._events, self.gone = 0, {}, {}, False
        threading.Thread(target=self._listen, args=(ours[0],), daemon=True).start()

    def _listen(self, pipe):
        parts = []
        try:
            while data := os.read(pipe, 1 << 18):
                *whole, rest = data.split(b"\0")
                for piece in whole:
                    parts.append(piece)
                    self._heard(json.loads(b"".join(parts)))
                    parts = []
                parts.append(rest)
        except (OSError, ValueError):
            pass
        os.close(pipe)
        with self._news:
            self.gone = True
            self._news.notify_all()

    def _heard(self, said):
        with self._news:
            if said.get("id") in self._answers:
                self._answers[said["id"]] = said
            elif "method" in said:
                mine = self._events.setdefault(said.get("sessionId"), [])
                mine.append(said)
                del mine[:-200]
            self._news.notify_all()

    def send(self, text):
        data = memoryview(text.encode("utf-8") + b"\0")
        with self._writing:
            try:
                while data:
                    if self._out is None:
                        raise Closed("the browser was closed")
                    data = data[os.write(self._out, data):]
            except OSError:
                raise Closed("the browser was closed") from None

    def call(self, method, params=None, session=None, timeout=30):
        with self._news:
            self._count += 1
            number = self._count
            self._answers[number] = None
        try:
            self.send(json.dumps({"id": number, "method": method, "params": params or {}, **({"sessionId": session} if session else {})}))
            with self._news:
                self._news.wait_for(lambda: self._answers[number] or self.gone, timeout)
                said = self._answers[number]
        finally:
            with self._news:
                del self._answers[number]
        if said is None:
            raise Closed("the browser was closed") if self.gone else CDPError(f"{method}: no answer in time")
        if "error" in said:
            raise CDPError(f"{method}: {said['error'].get('message')}")
        return said.get("result", {})

    def wait(self, session, test, timeout):
        with self._news:
            found = self._news.wait_for(lambda: next(filter(test, self._events.get(session, [])), None) or self.gone, timeout)
        if found is True:
            raise Closed("the browser was closed")
        if not found:
            raise CDPError("the page did not load in time")
        return found

    def forget(self, session):
        with self._news:
            self._events.pop(session, None)

    def new_page(self, **how):
        target = self.call("Target.createTarget", {"url": "about:blank", **how})["targetId"]
        return Page(self, target)

    def close(self, patience=10):
        """Ask it to close, so it saves the sign-in first."""
        try:
            self.call("Browser.close", timeout=3)
        except CDPError:
            pass
        with self._writing:
            if self._out is not None:
                os.close(self._out)
                self._out = None
        try:
            self.proc.wait(timeout=patience)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            self.proc.wait(10)


def _launch(program, flags, reads, writes):
    """Start the browser with its two ends of the pipe, and nothing else of ours."""
    command = [program, "--remote-debugging-pipe", *flags]
    quiet = {"stdout": subprocess.DEVNULL, "stderr": subprocess.DEVNULL}
    if os.name == "nt":
        import msvcrt
        ends = [msvcrt.get_osfhandle(reads), msvcrt.get_osfhandle(writes)]
        for end in ends:
            os.set_handle_inheritable(end, True)
        command.insert(2, "--remote-debugging-io-pipes={},{}".format(*ends))
        return subprocess.Popen(command, startupinfo=subprocess.STARTUPINFO(lpAttributeList={"handle_list": ends}), **quiet)
    import fcntl
    ends = [fcntl.fcntl(end, fcntl.F_DUPFD_CLOEXEC, 10) for end in (reads, writes)]  # high numbers, because the browser wants its own as 3 and 4
    nowhere = os.open(os.devnull, os.O_RDWR)
    try:
        return Started(os.posix_spawn(program, command, os.environ, setsigdef=[signal.SIGPIPE], file_actions=[
            (os.POSIX_SPAWN_DUP2, old, new) for old, new in ((nowhere, 0), (nowhere, 1), (nowhere, 2), (ends[0], 3), (ends[1], 4))]))
    finally:
        for end in (*ends, nowhere):
            os.close(end)


class Started:
    """A program started without subprocess, which cannot give a program its own numbers for the pipe."""
    def __init__(self, pid):
        self.pid, self.returncode, self._lock = pid, None, threading.Lock()

    def poll(self):
        with self._lock:
            if self.returncode is None:
                try:
                    pid, how = os.waitpid(self.pid, os.WNOHANG)
                    self.returncode = os.waitstatus_to_exitcode(how) if pid else None
                except ChildProcessError:
                    self.returncode = 0
            return self.returncode

    def wait(self, timeout):
        until = time.monotonic() + timeout
        while self.poll() is None:
            if time.monotonic() > until:
                raise subprocess.TimeoutExpired("the browser", timeout)
            time.sleep(0.03)
        return self.returncode

    def kill(self):
        if self.poll() is None:
            os.kill(self.pid, signal.SIGKILL)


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
        self.browser.forget(self.session)
        went = self.call("Page.navigate", {"url": url}, timeout)
        if went.get("errorText"):
            raise CDPError(went["errorText"])
        if went.get("loaderId"):
            self.browser.wait(self.session, lambda e: e["method"] == "Page.lifecycleEvent"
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
        try:
            self.browser.call("Target.closeTarget", {"targetId": self.target}, timeout=5)
        finally:
            self.browser.forget(self.session)


@contextmanager
def hidden(program):
    """A browser nobody sees, without your settings and gone afterwards."""
    profile = tempfile.mkdtemp(prefix="telenote-")
    try:
        browser = Browser(program, ["--headless=new", "--mute-audio", f"--user-data-dir={profile}", "--no-first-run",
                                    "--disable-gpu", "--disable-extensions", "--disable-component-update", "--disable-background-networking", "about:blank"])
        try:
            yield browser
        finally:
            browser.close(5)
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
