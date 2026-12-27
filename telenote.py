"""E&C Note: a note bar. This starts the local server, and the bar (Mac) or the window (Windows, Linux)."""
import os
import secrets
import subprocess
import sys
from pathlib import Path

import cdp
import chrome_engine
import server
from core import App
from settings import FILE, Settings
from storage import Store

HERE = Path(__file__).resolve().parent
ENV = HERE / ".env"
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
        subprocess.run(["osascript", "-e", "on run a", "-e", 'display alert "E&C Note" message (item 1 of a)', "-e", "end run", text], capture_output=True)
    elif os.name == "nt":
        import ctypes
        ctypes.windll.user32.MessageBoxW(0, text, "E&C Note", 0)


def window(address, token):
    """E&C Note in a window of the browser this computer has, without tabs or an address line."""
    profile = HERE / "window-profile"
    subprocess.run([cdp.find_browser(), f"--app={address}#{token}", f"--user-data-dir={profile}", "--window-size=1060,700", "--no-first-run",
                    "--no-default-browser-check", "--disable-extensions", "--disable-component-update", "--disable-background-networking",
                    "--disable-sync", "--disk-cache-size=20000000"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)


def main():
    for out in (sys.stdout, sys.stderr):  # a Windows terminal may not know Khmer letters
        if out:
            out.reconfigure(errors="replace")
    bar = sys.platform == "darwin" and BAR.exists() and "--window" not in sys.argv
    env = load_env()
    chrome_engine.close_leftover()
    if not cdp.find_browser():
        tell("E&C Note needs Google Chrome. Install it from google.com/chrome, then start E&C Note again.")
        sys.exit("Install Google Chrome first, then start E&C Note again.")
    if not env.get("GEMINI_API_KEY"):
        chrome_engine.sign_in()
    settings = Settings(FILE)
    folder = Path(settings["folder"])
    if FILE.exists() and not folder.is_dir():  # e.g. on a drive that is not connected: never start an empty copy
        text = f"E&C Note can't find your notes folder:\n{folder}\n\nIf it is on another drive, connect it and start E&C Note again."
        tell(text)
        sys.exit(text)
    app = App(Store(folder), env, settings)
    token = secrets.token_urlsafe(32)  # only the bar gets this
    address = server.start_in_background(app, token)
    if not address:
        sys.exit("Close the other E&C Note window first, then start again.")
    print("E&C Note is running. " + ("Click the pill at the top of your screen, or press Option+Space." if bar else "Close its window to stop.")
          + f"\nNotes are in {folder}\nKeep this window open.")
    if not bar:
        window(address, token)
        with app.lock:  # your last words are saved first
            pass
        return chrome_engine.close_leftover()
    icon = str(HERE / "brand" / "icon.icns")
    subprocess.run([str(BAR)], env={**os.environ, "TELENOTE_URL": address, "TELENOTE_TOKEN": token, "TELENOTE_ICON": icon}, check=False)
    chrome_engine.close_leftover()  # if you quit while a note was being organized


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("\nStopped.")
