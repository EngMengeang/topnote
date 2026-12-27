"""Signing in to Google from inside TopNote: a button opens Google's own page in the browser, and TopNote sees by itself when it is done.
The password is typed into the real browser only. TopNote never sees it."""
import os
import shutil
import sqlite3
import subprocess
import threading
import time

import cdp
import chrome_engine as engine

DONE = "TopNote is connected"  # the last page has this in its title, so TopNote knows you are through
ADDRESS = "https://accounts.google.com/ServiceLogin?hl=en&continue=https://www.google.com/search%3Fhl%3Den%26q%3DTopNote%2Bis%2Bconnected"
_door = threading.Lock()
_wish = threading.Event()  # "I have signed in" or "Cancel" was clicked
_now = {"state": "", "said": "", "cancel": False}


def _windows(pid):
    """The windows of a program, on Windows: [(handle, title)]."""
    import ctypes
    from ctypes import wintypes
    user, found = ctypes.WinDLL("user32"), []
    kind = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)
    user.EnumWindows.argtypes = [kind, wintypes.LPARAM]
    user.GetWindowThreadProcessId.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.DWORD)]
    user.GetWindowTextW.argtypes = [wintypes.HWND, wintypes.LPWSTR, ctypes.c_int]
    user.IsWindowVisible.argtypes = [wintypes.HWND]

    def look(window, _):
        owner, title = wintypes.DWORD(), ctypes.create_unicode_buffer(300)
        user.GetWindowThreadProcessId(window, ctypes.byref(owner))
        if owner.value == pid and user.IsWindowVisible(window):
            user.GetWindowTextW(window, title, 300)
            found.append((window, title.value))
        return True
    user.EnumWindows(kind(look), 0)
    return found


def _through(proc):
    """Has the user finished? Only a hint: it is checked properly afterwards."""
    if os.name == "nt":
        return any(DONE in title for _, title in _windows(proc.pid))
    for place in ("Default/Cookies", "Default/Network/Cookies"):
        file = engine.PROFILE / place
        if file.exists():
            try:
                base = sqlite3.connect(f"{file.as_uri()}?mode=ro&immutable=1", uri=True)
                try:  # the names only; the values are locked by the browser
                    return bool(base.execute("select 1 from cookies where name = 'SID' and host_key = '.google.com'").fetchone())
                finally:
                    base.close()
            except sqlite3.Error:
                pass
    return False


def _close(proc):
    """Close the browser the way a person does, so it saves the sign-in first."""
    if proc.poll() is None and os.name == "nt":
        import ctypes
        from ctypes import wintypes
        post = ctypes.WinDLL("user32").PostMessageW
        post.argtypes = [wintypes.HWND, wintypes.UINT, wintypes.WPARAM, wintypes.LPARAM]
        for window, _ in _windows(proc.pid):
            post(window, 0x10, 0, 0)
    elif proc.poll() is None:
        proc.terminate()  # Chrome closes tidily when asked like this, but not on Windows
    try:
        proc.wait(timeout=10)
    except subprocess.TimeoutExpired:
        proc.kill()
        proc.wait()


def _run(other):
    try:
        engine.close_if_idle()
        if engine.busy():
            _now["said"] = "TopNote is still using Google. Try again in a moment."
            return
        if other:
            engine.SIGNED_IN.unlink(missing_ok=True)
            shutil.rmtree(engine.PROFILE, ignore_errors=True)
        engine.PROFILE.mkdir(parents=True, exist_ok=True)
        engine.tidy()
        proc = subprocess.Popen([cdp.find_browser(), f"--user-data-dir={engine.PROFILE}", "--no-first-run", "--no-default-browser-check",
                                 "--disable-background-mode", "--window-size=980,800", "--new-window", ADDRESS],
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        while proc.poll() is None and not _wish.wait(0.7) and not _through(proc):
            pass
        if not _now["cancel"]:
            _now["state"] = "checking"
        _close(proc)
        if _now["cancel"]:
            return
        if engine.has_google_session():
            engine.SIGNED_IN.touch()
            _now["said"] = "You are signed in."
        else:
            _now["said"] = "TopNote could not see a sign-in yet. Please try again."
    except Exception as e:
        print(f"Signing in did not work: {type(e).__name__}: {e}")
        _now["said"] = "The sign-in window did not open. Please try again."
    finally:
        engine.signing = False
        _now["state"] = ""


def request(wanted):
    """What the window asks: "state", "start", "other" (another account), "done" or "cancel"."""
    if wanted in ("start", "other"):
        with _door:
            if not _now["state"]:
                if not cdp.find_browser():
                    return {"login": "out", "said": "Install Google Chrome first, from google.com/chrome."}
                engine.signing = True  # the profile belongs to the sign-in window now
                _wish.clear()
                _now.update(state="open", said="", cancel=False)
                threading.Thread(target=_run, args=(wanted == "other",), daemon=True).start()
    elif wanted in ("done", "cancel") and _now["state"] == "open":
        _now["cancel"] = wanted == "cancel"
        _wish.set()
    return {"login": _now["state"] or ("in" if engine.ready() else "out"), "said": _now["said"]}


def stop():
    """TopNote is closing: its sign-in window closes too."""
    if _now["state"] == "open":
        request("cancel")
        end = time.monotonic() + 6
        while _now["state"] and time.monotonic() < end:
            time.sleep(0.05)
