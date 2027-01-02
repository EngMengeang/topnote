"""The hidden browser for the AI, for real: it works, nobody else can reach it, and it goes away. Run: python3 tests/browser_check.py"""
import http.server
import os
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import cdp
import chrome_engine as engine

good = bad = 0


def check(what, ok):
    global good, bad
    good, bad = good + bool(ok), bad + (not ok)
    print("ok   " if ok else "FAIL ", what, flush=True)


class Web(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Set-Cookie", "mark=kept; Max-Age=9999; SameSite=Lax")
        self.end_headers()
        self.wfile.write(f"<body>page {self.path} ខ្មែរ <textarea></textarea></body>".encode())

    def log_message(self, *args):
        pass


def family(pid):
    """This browser and everything it started."""
    if os.name == "nt":
        ask = "Get-CimInstance Win32_Process | ForEach-Object { \"$($_.ProcessId) $($_.ParentProcessId)\" }"
        rows = subprocess.run(["powershell", "-NoProfile", "-Command", ask], capture_output=True, text=True).stdout
    else:
        rows = subprocess.run(["ps", "-axo", "pid=,ppid="], capture_output=True, text=True).stdout
    pairs, mine = [tuple(map(int, x.split())) for x in rows.splitlines() if len(x.split()) == 2], {pid}
    for _ in range(6):
        mine |= {p for p, parent in pairs if parent in mine}
    return mine


def doors(pids):
    """Ports these programs listen on."""
    if os.name == "nt":
        rows = subprocess.run(["netstat", "-ano", "-p", "TCP"], capture_output=True, text=True).stdout.splitlines()
        return [x for x in rows if "LISTENING" in x and int(x.split()[-1]) in pids]
    return subprocess.run(["lsof", "-nP", "-a", "-p", ",".join(map(str, pids)), "-iTCP", "-sTCP:LISTEN"], capture_output=True, text=True).stdout.splitlines()


web = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Web)
threading.Thread(target=web.serve_forever, daemon=True).start()
at = f"http://127.0.0.1:{web.server_port}"
with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as folder:
    engine.PROFILE = Path(folder).resolve() / "profile"
    engine.PROFILE.mkdir()
    with engine._page() as page:
        page.goto(at + "/one")
        check("it opens a page", "page /one ខ្មែរ" in page.text())
        check("it types", page.fill("textarea", "សួស្តី hello") == "សួស្តី hello")
        mine = engine._browser.proc.pid
        check("no open door for other programs", not doors(family(mine)) and not (engine.PROFILE / "DevToolsActivePort").exists())
        said = []

        def other(n):
            with engine._page() as more:
                more.goto(f"{at}/{n}")
                said.append(f"page /{n}" in more.text())
        many = [threading.Thread(target=other, args=(n,)) for n in range(4)]
        [x.start() for x in many]
        [x.join(40) for x in many]
        check("the AI and YouTube can use it together", said == [True] * 4 and "page /one" in page.text())
        check("one browser for all", engine._browser.proc.pid == mine)
    engine.close_if_idle()
    check("it closes", engine._browser is None)
    with engine._page() as page:
        check("the sign-in is kept", any(c["name"] == "mark" for c in page.cookies(at)))
        left = engine._browser.proc
        os.close(engine._browser._out)  # as if TopNote crashed
        engine._browser._out = None
        try:
            left.wait(15)
        except subprocess.TimeoutExpired:
            pass
        check("it also goes away if TopNote crashes", left.poll() is not None)
        try:
            page.text()
            check("a closed browser is noticed", False)
        except cdp.CDPError:
            check("a closed browser is noticed", True)
    with engine._page() as page:
        page.goto(at + "/again")
        check("and a new one starts", "page /again" in page.text())
    engine.stop()
    time.sleep(0.5)
print(f"{good} passed, {bad} failed")
sys.exit(bool(bad))
