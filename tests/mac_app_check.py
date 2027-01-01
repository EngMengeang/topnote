"""Installs TopNote.dmg on a Mac, opens the app as a person does, and looks if it works. Only for GitHub's test computers.
Run: python tests/mac_app_check.py [folder for pictures]"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parents[1]
if not os.environ.get("CI"):
    sys.exit("This is only for GitHub's test computers.")
pictures = Path(sys.argv[1] if len(sys.argv) > 1 else HERE / "pictures")
pictures.mkdir(parents=True, exist_ok=True)
APP, failed = Path("/Applications/TopNote.app"), 0
notes = Path(tempfile.mkdtemp()) / "My notes ខ្មែរ"
notes.mkdir()
settings = Path.home() / "Library/Application Support/telenote/settings.json"
settings.parent.mkdir(parents=True, exist_ok=True)
settings.write_text(json.dumps({"folder": str(notes)}), encoding="utf-8")


def run(*command):
    return subprocess.run(command, capture_output=True, text=True)


def check(name, ok):
    global failed
    failed += not ok
    print("ok   " if ok else "FAIL ", name, flush=True)


def until(test, seconds=20):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if test():
            return True
        time.sleep(0.2)
    return False


def pids(what):
    return [int(x) for x in run("pgrep", "-f", what).stdout.split()]


def page():
    try:
        return "TopNote" in urllib.request.urlopen("http://127.0.0.1:8765/", timeout=2).read().decode("utf-8")
    except OSError:
        return False


def shoot(name):
    run("screencapture", "-x", str(pictures / name))


ENGINE, BAR = "TopNote.app/Contents/Resources/app/telenote.py", "TopNote.app/Contents/MacOS/TopNote"
where = Path(tempfile.mkdtemp())
run("hdiutil", "attach", "-nobrowse", "-mountpoint", str(where), str(HERE / "build/TopNote.dmg"))
check("the installer window has the app and Applications", (where / "TopNote.app").is_dir() and (where / "Applications").is_symlink())
shutil.copytree(where / "TopNote.app", APP, symlinks=True)
run("hdiutil", "detach", str(where))
sys.path.insert(0, str(HERE))
from settings import VERSION
check("it has the right version", run("defaults", "read", str(APP / "Contents/Info"), "CFBundleShortVersionString").stdout.strip() == VERSION)
check("both kinds of Mac", all({"arm64", "x86_64"} <= set(run("lipo", "-archs", str(APP / x)).stdout.split()) for x in ("Contents/MacOS/TopNote", "Contents/Resources/python/bin/python3.12")))

began = time.monotonic()
run("open", str(APP))
check("one double-click starts it", until(page, 40))
print(f"      after {time.monotonic() - began:.1f} s")
time.sleep(4)
shoot("mac-app-welcome.png")
check("one bar and one program", len(pids(BAR)) == 1 and len(pids(ENGINE)) == 1)
check("no text window", not pids("Terminal.app/Contents/MacOS/Terminal"))
run("open", str(APP))
time.sleep(1)
check("opening it again does not start a second one", len(pids(BAR)) == 1 and len(pids(ENGINE)) == 1)
time.sleep(3)
old = pids(ENGINE)
os.kill(old[0], 9)
check("if the program stops, it starts again by itself", until(lambda: pids(ENGINE) not in ([], old) and page(), 15))
check("your own things are not inside the app", run("codesign", "--verify", "--strict", "--deep", str(APP)).returncode == 0)
check("they are in your Library", (Path.home() / "Library/Application Support/TopNote").is_dir())
bar = pids(BAR)[0]
run("osascript", "-l", "JavaScript", "-e", f'ObjC.import("AppKit"); $.NSRunningApplication.runningApplicationWithProcessIdentifier({bar}).terminate')
check("Quit closes everything", until(lambda: not pids(BAR) and not pids(ENGINE), 15))
run("open", str(APP))
check("and it opens again", until(page, 20))
for pid in pids(BAR):
    os.kill(pid, 9)
check("even if the app is stopped hard, nothing is left behind", until(lambda: not pids(ENGINE), 15))
sys.exit(1 if failed else 0)
