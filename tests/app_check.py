"""Installs and uses the real Windows app, and times how fast it opens. Only for GitHub's test computers.
Run: python tests/app_check.py [folder with the old version, to compare]"""
import base64
import ctypes
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(HERE))
if not os.environ.get("CI") or os.name != "nt":
    sys.exit("This is only for GitHub's Windows computers.")
import cdp
import devtools

user = ctypes.WinDLL("user32")
LOCAL = Path(os.environ["LOCALAPPDATA"])
APP, DATA = LOCAL / "Programs" / "TopNote" / "TopNote.exe", LOCAL / "TopNote" / "Data"
WINDOW = DATA / "window" / "EBWebView"
os.environ["TOPNOTE_TEST"] = "1"  # so this test can look inside
failed = 0


def check(name, ok):
    global failed
    failed += not ok
    print("ok   " if ok else "FAIL ", name, flush=True)


def until(test, seconds=20):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        try:
            if test():
                return True
        except (OSError, ValueError, StopIteration, cdp.CDPError):
            pass
        time.sleep(0.03)
    return False


def shoot(name):
    (HERE / "pictures").mkdir(exist_ok=True)
    subprocess.run(["powershell", "-NoProfile", "-Command", "Add-Type -AssemblyName System.Windows.Forms,System.Drawing; $b=[Windows.Forms.SystemInformation]::VirtualScreen; $i=New-Object Drawing.Bitmap $b.Width,$b.Height; "
                    f"[Drawing.Graphics]::FromImage($i).CopyFromScreen($b.Location,[Drawing.Point]::Empty,$b.Size); $i.Save('{HERE / 'pictures' / name}')"], check=False)


def look(profile):
    """The page inside a window."""
    browser = devtools.Port(profile)
    target = next(t for t in browser.call("Target.getTargets")["targetInfos"] if t["type"] == "page" and "127.0.0.1:8765" in t["url"])
    page = cdp.Page(browser, target["targetId"])
    return page


def start(command, profile, cwd=None):
    """Start it: (program, page, seconds until a window is there, seconds until you can write)."""
    (profile / "DevToolsActivePort").unlink(missing_ok=True)
    t, page = time.monotonic(), []
    app = subprocess.Popen(command, cwd=cwd, stdin=subprocess.DEVNULL)
    seen = []
    watch = threading.Thread(target=lambda: until(lambda: user.FindWindowW(None, "TopNote") and user.IsWindowVisible(user.FindWindowW(None, "TopNote")), 60) and seen.append(time.monotonic() - t))
    watch.start()

    def ready():
        if not page:
            page.append(look(profile))
        return page[0].evaluate("() => typeof S !== 'undefined' && S.parts.length > 0")
    if not until(ready, 40):
        shoot("not-open.png")
        print("still running:", app.poll() is None, "| times before:", times)
        for file in (DATA / "problems.txt", profile / "DevToolsActivePort"):
            print(file.name, "=", file.read_text(encoding="utf-8")[-3000:] if file.exists() else "not there")
        print(sorted(str(x.relative_to(DATA)) for x in DATA.glob("*/*")) if DATA.exists() else "")
        try:
            print(devtools.Port(profile).call("Target.getTargets"))
            print(look(profile).evaluate("() => location.href + ' ' + document.title + ' ' + typeof S + ' ' + document.body.innerText.slice(0, 300)"))
        except Exception as e:
            print("looking inside:", type(e).__name__, e)
        ask = "Get-CimInstance Win32_Process | Where-Object { $_.Name -match 'TopNote|python|webview' } | ForEach-Object { $_.Name + ' ' + $_.CommandLine }"
        print(subprocess.run(["powershell", "-NoProfile", "-Command", ask], capture_output=True, text=True).stdout[:4000])
        sys.exit(f"{command} did not open")
    done = time.monotonic() - t
    watch.join()
    return app, page[0], seen[0] if seen else 99, done


def close():
    user.PostMessageW(user.FindWindowW(None, "TopNote"), 0x10, 0, 0)


times = {}
if len(sys.argv) > 1:  # the version before this one, started as people start it
    old = Path(sys.argv[1]).resolve()
    (old / ".env").write_text("GEMINI_API_KEY=none\n")
    code = (old / "telenote.py").read_text(encoding="utf-8")
    assert code.count('"--no-first-run"') == 1
    (old / "telenote.py").write_text(code.replace('"--no-first-run"', '"--remote-debugging-port=0", "--no-first-run"'), encoding="utf-8")
    for n in range(4):
        app, page, seen, done = start(["cmd", "/c", "start.bat"], old / "window-profile", old)
        times.setdefault("before", []).append((seen, done))
        close()
        app.wait(40)

setup = HERE / "build" / "TopNote-Setup.exe"
t = time.monotonic()
subprocess.run([str(setup), "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART"], check=True, timeout=120)
print("installing took", round(time.monotonic() - t), "s")
check("installs without an administrator", APP.exists())
menu = Path(os.environ["APPDATA"]) / "Microsoft/Windows/Start Menu/Programs/TopNote.lnk"
check("is in the Start menu", menu.exists())
print("installed size", round(sum(f.stat().st_size for f in APP.parent.rglob("*") if f.is_file()) / 1e6), "MB")

DATA.mkdir(parents=True, exist_ok=True)
(DATA / ".env").write_text("GEMINI_API_KEY=none\n")
for n in range(4):
    app, page, seen, done = start([str(APP)], WINDOW)
    times.setdefault("app", []).append((seen, done))
    if n < 3:
        close()
        app.wait(40)
for name, runs in times.items():
    print("TIME", name, " | ".join(f"window {a:.1f}s, ready {b:.1f}s" for a, b in runs), flush=True)

print("STEPS (ms)", (DATA / "steps.txt").read_text(), flush=True)
js = lambda code: page.evaluate(f"() => {{ {code} }}")
shoot("app-open.png")
check("no black window", not user.IsWindowVisible(user.FindWindowW("ConsoleWindowClass", None)) or "python" not in subprocess.run(["powershell", "-NoProfile", "-Command", "(Get-Process python -ErrorAction SilentlyContinue | Where-Object MainWindowHandle -ne 0).Name"], capture_output=True, text=True).stdout)
second = subprocess.run([str(APP)], timeout=20)
check("a second start brings up the same window", second.returncode == 0 and app.poll() is None and user.GetForegroundWindow() == user.FindWindowW(None, "TopNote"))

top = user.FindWindowW(None, "TopNote")
flip = lambda name: js(f"[...$('prefs').querySelectorAll('.flip')].find(l => l.textContent.startsWith('{name}')).click(); 0")
other = Path(tempfile.mkdtemp()) / "TopNote"  # a folder window with the same name, in front
other.mkdir()
os.startfile(other)
time.sleep(4)
js("settings(); 0")
check("Settings open", until(lambda: js("return inPrefs()"), 10))
import startup
startup.can, startup.APP = True, str(APP)
flip("Open TopNote when")
check("opens with the computer", until(startup.on, 8) and startup._value(r"\Run") == f'"{APP}" --login')
flip("Open TopNote when")
check("and not any more", until(lambda: not startup.on(), 8))
shoot("app-settings.png")
flip("Keep TopNote on top")
check("keep on top", until(lambda: user.GetWindowLongW(top, -20) & 8, 8))
check("and not the folder with the same name", not user.GetWindowLongW(user.FindWindowW("CabinetWClass", None), -20) & 8)
js("document.documentElement.requestFullscreen().catch(() => 0); 0")
time.sleep(1)
js("document.fullscreenElement && document.exitFullscreen(); 0")
time.sleep(1)
check("still on top after full screen", user.GetWindowLongW(top, -20) & 8)
shoot("app-on-top.png")
flip("Keep TopNote on top")
check("and not", until(lambda: not user.GetWindowLongW(top, -20) & 8, 8))
js("leave(); 0")
user.PostMessageW(user.FindWindowW("CabinetWClass", None), 0x10, 0, 0)  # the folder window

# The pipeline, in the real window, with real typing. This computer has no AI: your words must stay, with the reason.
check("nothing lies over the page", js("return $('box').hidden"))
js("S.parts[0].area.focus(); 0")
page.call("Input.insertText", {"text": "sales\n/"})
check("/ opens the menu", until(lambda: js("return !$('slash').hidden && $('slash').children.length > 5"), 5))
shoot("app-slash.png")
page.call("Input.insertText", {"text": "pipeline how an online order works"})
page.enter()
check("/pipeline with words asks the AI", until(lambda: js("return !!S.open && S.open.want === 'how an online order works'"), 8))
check("without an AI your words stay, with the reason", until(lambda: js("const q = document.querySelector('.ask p'); return !S.open.wait && q.className === 'now' && document.querySelector('.ask input').value === 'how an online order works'"), 40))
shoot("app-pipeline.png")
js("name(S.open, 0); 0")
page.call("Input.insertText", {"text": "Order"})
page.enter()
check("a step gets its name", until(lambda: js("return text().includes('Order')"), 8))
for keyname, code in (("Tab", 9),):
    js("document.activeElement.blur(); S.open.pick = 0; draw(S.open); 0")
    time.sleep(0.3)
    for kind in ("keyDown", "keyUp"):
        page.call("Input.dispatchKeyEvent", {"type": kind, "key": keyname, "code": keyname, "windowsVirtualKeyCode": code})
check("Tab adds the next one", until(lambda: js("return S.open.d.names.length === 2 && document.activeElement.matches('.name')"), 8))
page.call("Input.insertText", {"text": "Pay"})
page.enter()
check("and it is saved as text", until(lambda: js("return /Order *-> *Pay/.test(text())"), 8))
shoot("app-pipeline-drawn.png")
js("close(); 0")
js("startInk(); 0")
paper = "S.ink?.frame.contentDocument"
check("the pen button opens a paper", until(lambda: js(f"return {paper}?.getElementById('tools')?.children.length === 3"), 10))
time.sleep(1)
js(f"const d = {paper}, l = d.getElementById('live'), e = (t, x) => l.dispatchEvent(new PointerEvent(t, {{pointerId: 1, pointerType: 'pen', pressure: .2 + x / 500, clientX: x, clientY: 250 + x / 5, buttons: 1, bubbles: true}})); e('pointerdown', 80); for (let x = 90; x < 380; x += 10) e('pointermove', x); e('pointerup', 380); 0")
check("a pen writes", until(lambda: js("return S.ink?.count === 1"), 8))
shoot("app-pen.png")
js(f"{paper}.getElementById('done').click(); 0")
check("and it is in the note", until(lambda: js("return !S.ink && document.querySelector('.hand img')?.naturalWidth > 0"), 10))
shoot("app-pen-note.png")


def hotkey():
    for up in (0, 2):
        for k in ((0x11, 0x10, 0x20) if not up else (0x20, 0x10, 0x11)):
            user.keybd_event(k, 0, up, 0)
        time.sleep(0.05)


hotkey()
check("Ctrl+Shift+Space hides it", until(lambda: not user.IsWindowVisible(top), 6) and app.poll() is None)
hotkey()
check("and brings it back in front", until(lambda: user.IsWindowVisible(top) and user.GetForegroundWindow() == top, 6))
js("chrome.webview.postMessage('hide'); 0")
check("Hide works from the menu too", until(lambda: not user.IsWindowVisible(top), 6))
subprocess.run([str(APP)], timeout=20)
check("starting it again shows the hidden window", until(lambda: user.IsWindowVisible(top), 6))

js("window.got = null; api({choose: 'folder'}).then(r => window.got = r); 0")
title = "Where should TopNote keep your notes?"
check("the folder window opens", until(lambda: user.FindWindowW("#32770", title), 20))
time.sleep(1.5)
shoot("app-folder.png")
user.PostMessageW(user.FindWindowW("#32770", title), 0x111, 1, 0)
check("and gives the folder", until(lambda: js("return window.got"), 15) and Path(js("return window.got").get("chosen") or "x").is_dir())
print("   ", js("return window.got"))

js("window.got = null; api({pen: {share: true, id: '0123456789'}}).then(r => window.got = r); 0")
until(lambda: js("return window.got"), 10)
door = js("return window.got") or {}
try:
    with urllib.request.urlopen(door["url"].split("#")[0], timeout=10) as r:
        check("the address for the phone answers", b"Paper to write on" in r.read())
except (OSError, KeyError) as e:
    check(f"the address for the phone answers ({type(e).__name__} {door.get('problem')})", False)
js("api({pen: {share: false}}); 0")
js("S.parts.filter(p => p.d).forEach(remove); 0")
time.sleep(1)
js("const a = S.parts[0].area; a.value = 'last words ខ្មែរ'; a.oninput(); send({settings: {on_top: true}}); use(READY.find(r => r.name === 'Blueprint')); localStorage.size = 18; 0")
close()
time.sleep(0.2)
again = subprocess.Popen([str(APP), "--login"])  # started again at once, while it is still closing
app.wait(40)
check("opens again right after closing", until(lambda: look(WINDOW).evaluate("() => S.parts.length > 0"), 40))
page = look(WINDOW)
check("with the computer it waits in the taskbar", until(lambda: user.IsIconic(user.FindWindowW(None, "TopNote")), 8))
subprocess.run([str(APP)], timeout=20)
check("and a click opens it", until(lambda: not user.IsIconic(user.FindWindowW(None, "TopNote")), 8))
check("and it is on top again", until(lambda: user.GetWindowLongW(user.FindWindowW(None, "TopNote"), -20) & 8, 8))
js("send({settings: {on_top: false}}).then(above); 0")
check("your look is kept", js("return now().name + getComputedStyle(S.parts[0].area).fontSize") == "Blueprint18px")
js("use(READY[0]); delete localStorage.size; look(); 0")
check("your last words are saved", js("return text().includes('last words ខ្មែរ')"))
js("S.dirty = false; send({text: '/cancel'}); 0")
time.sleep(0.5)
close()
again.wait(40)
check("nothing is left running", until(lambda: "TopNote" not in subprocess.run(["powershell", "-NoProfile", "-Command", "Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*Programs*TopNote*' -and $_.Name -ne 'powershell.exe' } | ForEach-Object { $_.CommandLine }"], capture_output=True, text=True).stdout, 15))

(DATA / ".env").unlink()  # now as a new user: nobody is signed in
app, page, _, _ = start([str(APP)], WINDOW)
check("asks a new user to sign in", until(lambda: js("return helloOpen() && $('hello').textContent.includes('Sign in with Google')"), 10))
time.sleep(0.5)
shoot("app-sign-in.png")
js("send({settings: {on_top: true}}); 0")
js("$('hello').querySelector('.main').click()")
check("the browser opens for it", until(lambda: js("return $('hello').dataset.at === 'open'"), 15))
import login
pids = lambda: [int(x) for x in subprocess.run(["powershell", "-NoProfile", "-Command", "Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*chrome-profile*' -and $_.CommandLine -notlike '*--type=*' -and $_.Name -ne 'powershell.exe' } | ForEach-Object { $_.ProcessId }"], capture_output=True, text=True).stdout.split()]
check("with Google's page in it", until(lambda: any("Google" in t for p in pids() for _, t in login._windows(p)), 25))
shoot("app-sign-in-browser.png")
google = lambda: [w for p in pids() for w, t in login._windows(p) if t]
check("Google's page is above TopNote", until(lambda: google() and user.GetWindowLongW(google()[0], -20) & 8, 8))
js("send({settings: {on_top: false}}); 0")
user.ShowWindow(google()[0], 6)
js("api({login: 'show'}); 0")
check("Show the Google window brings it back", until(lambda: google() and not user.IsIconic(google()[0]), 8))
shoot("app-sign-in-back.png")
js("$('hello').querySelectorAll('button')[2].click()")
check("Cancel closes it", until(lambda: not pids(), 15) and until(lambda: js("return $('hello').dataset.at === 'out'"), 10))
js("$('hello').querySelectorAll('button')[1].click()")
check("Later: you can write", js("return !helloOpen()"))
js("$('hello').hidden = true; signIn('start'); 0")
until(pids, 15)
close()
app.wait(40)
check("closing TopNote closes the sign-in window", until(lambda: not pids(), 10))

# When you are through: a page with the last title stands in for Google
import chrome_engine
import http.server
from unittest import mock


class Page(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.end_headers()
        self.wfile.write(b"<title>Sign in</title><script>setTimeout(() => document.title = 'https://www.google.com/search?hl=en&q=TopNote+is+connected', 3000)</script>")

    def log_message(self, *a):
        pass


web = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=web.serve_forever, daemon=True).start()
shutil.rmtree(chrome_engine.PROFILE, ignore_errors=True)
with mock.patch.object(login, "ADDRESS", f"http://127.0.0.1:{web.server_port}/"), mock.patch.object(chrome_engine, "has_google_session", lambda: True):
    check("starts", login.request("start")["login"] == "open")
    check("sees by itself that you are signed in", until(lambda: login.request("state")["login"] == "in", 30))
    check("and remembers it", chrome_engine.SIGNED_IN.exists() and not pids())
shutil.rmtree(chrome_engine.PROFILE, ignore_errors=True)

problems = DATA / "problems.txt"
print("problems.txt:", problems.read_text(encoding="utf-8")[-1500:] if problems.exists() else "none")
subprocess.run([str(APP.parent / "unins000.exe"), "/VERYSILENT", "/SUPPRESSMSGBOXES"], check=True, timeout=60)
check("uninstalls, and leaves your notes", until(lambda: not APP.exists(), 20) and (Path.home() / "Documents").exists())
sys.exit(bool(failed))
