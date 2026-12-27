"""TopNote: a note bar. This starts the local server, and the bar (Mac) or the window (Windows, Linux)."""
import os
import secrets
import subprocess
import sys
import threading
from pathlib import Path

import cdp
import chrome_engine
import login
import server
from core import App
from settings import DATA, FILE, Settings
from storage import Store

HERE = Path(__file__).resolve().parent
ENV = DATA / ".env"
BAR = HERE / "bar" / "telenote-bar"


def load_env():
    values = {}
    if ENV.exists():
        for line in ENV.read_text(encoding="utf-8").splitlines():
            if "=" in line and not line.startswith("#"):
                key, value = line.split("=", 1)
                values[key.strip()] = value.strip()
    return values


def tell(text):
    """Say it where the user sees it, even without a terminal."""
    if sys.platform == "darwin":
        subprocess.run(["osascript", "-e", "on run a", "-e", 'display alert "TopNote" message (item 1 of a)', "-e", "end run", text], capture_output=True)
    elif os.name == "nt":
        import ctypes
        ctypes.windll.user32.MessageBoxW(0, text, "TopNote", 0)


def window(address, token):
    """TopNote in a window of the browser this computer has, without tabs or an address line."""
    profile = DATA / "window-profile"
    subprocess.run([cdp.find_browser(), f"--app={address}#{token}", f"--user-data-dir={profile}", "--window-size=1140,740", "--no-first-run",
                    "--no-default-browser-check", "--disable-extensions", "--disable-component-update", "--disable-background-networking",
                    "--disable-sync", "--disk-cache-size=20000000"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)


def problem(text, app):
    """Why TopNote can't start. The Windows app shows it itself."""
    if app:
        print("problem " + text.replace("\n", "\\n"), flush=True)
        sys.exit(1)
    tell(text)
    sys.exit(text)


def closing(app):
    login.stop()
    with app.lock:  # your last words are saved first
        pass
    chrome_engine.close_leftover()  # if you quit while a note was being organized


def main():
    for out in (sys.stdout, sys.stderr):  # a Windows terminal may not know Khmer letters
        if out:
            out.reconfigure(errors="replace")
    inside = "--engine" in sys.argv  # started by the Windows app, which has the window
    bar = not inside and sys.platform == "darwin" and BAR.exists() and "--window" not in sys.argv
    env = load_env()
    chrome_engine.has_key = bool(env.get("GEMINI_API_KEY"))
    if not cdp.find_browser():
        problem("TopNote needs Google Chrome. Install it from google.com/chrome, then start TopNote again.", inside)
    if bar:
        chrome_engine.close_leftover()
        if not chrome_engine.has_key:
            chrome_engine.sign_in()
    else:  # the window asks for the sign-in itself, and does not wait for old things to close
        threading.Thread(target=chrome_engine.tidy, daemon=True).start()
    settings = Settings(FILE)
    folder = Path(settings["folder"])
    if FILE.exists() and not folder.is_dir():  # e.g. on a drive that is not connected: never start an empty copy
        problem(f"TopNote can't find your notes folder:\n{folder}\n\nIf it is on another drive, connect it and start TopNote again.", inside)
    app = App(Store(folder), env, settings)
    token = os.environ.pop("TELENOTE_TOKEN", "") if inside else ""  # the Windows app chose it
    token = token or secrets.token_urlsafe(32)  # only the bar gets this
    address = server.start_in_background(app, token)
    if inside:
        if not address:
            problem("TopNote is already open. Close the other TopNote window first, then start again.", True)
        print("ready " + address, flush=True)
        sys.stdin.read()  # ends when the window closes
        return closing(app)
    if not address:
        sys.exit("Close the other TopNote window first, then start again.")
    print("TopNote is running. " + ("Click the pill at the top of your screen, or press Option+Space." if bar else "Close its window to stop.")
          + f"\nNotes are in {folder}\nKeep this window open.")
    if not bar:
        window(address, token)
        return closing(app)
    icon = str(HERE / "brand" / "icon.icns")
    subprocess.run([str(BAR)], env={**os.environ, "TELENOTE_URL": address, "TELENOTE_TOKEN": token, "TELENOTE_ICON": icon}, check=False)
    closing(app)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("\nStopped.")
