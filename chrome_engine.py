"""Organize a note with Google AI Mode in a real Chrome window (no API key)."""
import json
import os
import re
import signal
import subprocess
import sys
import threading
import time
import uuid
from contextlib import contextmanager
from pathlib import Path

import cdp
import gemini
import net
from settings import DATA

PROFILE = DATA / "chrome-profile"


HOME = "https://www.google.com/search?udm=50&hl=en"
BOX = "textarea"
SIGNED_IN = PROFILE / "signed-in"
has_key = False  # with a key of your own, no sign-in is needed
signing = False  # the sign-in window is open and has the profile for itself


class SignIn(net.NetError):
    """Google does not know you yet."""


class Stopped(net.NetError):
    """You pressed Stop."""


def ready():
    return has_key or SIGNED_IN.exists()


def busy():
    return bool(_users)


def close_leftover():
    """Close TopNote's own Chrome if an earlier run left it open. Other Chrome windows are not touched."""
    if os.name == "nt":  # it closes by itself when TopNote ends
        return
    try:
        pid = int(os.readlink(PROFILE / "SingletonLock").rsplit("-", 1)[1])
        command = subprocess.run(["ps", "-p", str(pid), "-o", "command="], capture_output=True, text=True).stdout
        if f"--user-data-dir={PROFILE}" not in command:
            return
        os.kill(pid, signal.SIGTERM)
        for _ in range(50):
            os.kill(pid, 0)  # raises an error once it has closed
            time.sleep(0.1)
    except (OSError, ValueError, IndexError):
        pass


def tidy():
    """The same at the start, without making you wait for it."""
    with _door:
        if _browser is None:
            close_leftover()


def show_window(page):
    """Bring the minimized Chrome window up, for the one thing only a person can do."""
    page.to_front()
    if sys.platform == "darwin":
        pid = int(os.readlink(PROFILE / "SingletonLock").rsplit("-", 1)[1])
        script = ('ObjC.import("AppKit"); $.NSRunningApplication.runningApplicationWithProcessIdentifier(%d)'
                  '.activateWithOptions(3);' % pid)
        subprocess.run(["osascript", "-l", "JavaScript", "-e", script], capture_output=True, timeout=10)
    elif os.name == "nt" and _browser:  # Windows does not let a hidden program take the front, but it may lift its window above the others
        import ctypes
        from ctypes import wintypes
        import login
        user = ctypes.WinDLL("user32")
        user.IsIconic.argtypes = [wintypes.HWND]
        user.SetWindowPos.argtypes = [wintypes.HWND, wintypes.HWND] + [ctypes.c_int] * 4 + [wintypes.UINT]
        for window, _ in login._windows(_browser.proc.pid):
            if not user.IsIconic(window):
                for place in (-1, -2):  # above all, then like the others: it stays in front of them
                    user.SetWindowPos(window, wintypes.HWND(place), 0, 0, 0, 0, 0x43)


_door = threading.Lock()  # opening and closing happen one at a time
_users, _browser, _rest = 0, None, None
WARM = 90  # seconds Chrome stays ready after its last job, so the next one starts at once


def _start():
    chrome = cdp.find_browser()  # asked each time: you may have installed it just now
    if not chrome:
        raise net.NetError("Install Google Chrome first")
    close_leftover()
    (PROFILE / "DevToolsActivePort").unlink(missing_ok=True)  # from TopNote 2.6 and older
    browser = cdp.Browser(chrome, [f"--user-data-dir={PROFILE}", "--no-first-run", "--no-default-browser-check", "--disk-cache-size=30000000",
                                   # keep working at full speed while hidden
                                   "--disable-backgrounding-occluded-windows", "--disable-renderer-backgrounding",
                                   "--disable-background-timer-throttling", "--no-startup-window"])
    try:
        browser.call("Browser.getVersion", timeout=20)
    except cdp.CDPError:
        browser.close(1)
        raise net.NetError("Chrome did not start. Close other TopNote Chrome windows.") from None
    return browser


def chrome_page():
    """A page in TopNote's own Chrome. The AI and YouTube share it."""
    if signing:
        raise SignIn("Finish signing in to Google first")
    if not ready():
        raise SignIn("Sign in to Google first")
    return _page()


@contextmanager
def _page():
    """It closes when nobody needs it for a while."""
    global _users, _browser, _rest
    with _door:
        if _browser is None or _browser.gone or _browser.proc.poll() is not None:
            _browser = None
            _browser = _start()
        page = _browser.new_page(newWindow=True, background=True, windowState="minimized")  # it works without ever being seen
        _users += 1
    try:
        yield page
    finally:  # also after an error, or it would stay open
        with _door:
            _users -= 1
            try:
                page.close()
            except (cdp.CDPError, OSError):  # it was closed by hand
                pass
            if not _users:
                if _rest:
                    _rest.cancel()
                _rest = threading.Timer(WARM, close_if_idle)
                _rest.daemon = True
                _rest.start()


def close_if_idle():
    global _browser
    with _door:
        if _users or _browser is None:
            return
        _browser.close()
        _browser = None


def stop():
    """TopNote is closing."""
    browser = _browser
    if browser:
        browser.close(5)
    close_leftover()


def has_google_session():
    with _page() as page:
        found = any(c["name"] in ("SID", "__Secure-1PSID") for c in page.cookies("https://www.google.com"))
    close_if_idle()  # the login window needs this profile for itself
    return found


def find_note(text, nonce):
    """The first JSON object on the page that carries this request's id."""
    decoder = json.JSONDecoder(strict=False)
    for match in re.finditer(r"\{", text):
        try:
            value, _ = decoder.raw_decode(text, match.start())
        except ValueError:
            continue
        if isinstance(value, dict) and value.get("id") == nonce and str(value.get("body", "")).strip():
            return value
    return None


def build_prompt(draft, folders, nonce):
    return (f"{gemini.INSTRUCTION}\n\n"
            "Reply with one code block holding only a JSON object, with these keys: "
            f'"id" (the text {nonce}), "topic", "title", "body" (strings) and '
            '"passwords_needed" (a list of strings).\n\n'
            f"Existing folders: {', '.join(folders) or '(none)'}\n\nDraft:\n{draft}")


def needs_human(page):
    return any("/sorry/" in a or "recaptcha/api2/anchor" in a or "recaptcha/enterprise/anchor" in a for a in page.addresses())


def ask(page, prompt):
    page.goto(HOME)
    if len(page.fill(BOX, prompt)) < len(prompt):
        raise net.NetError("This is too long for AI Mode")
    page.enter()


QUIET = 25  # seconds without any new text before asking again


REFUSED = ("no response available for this search",  # Google says this at once, often only because of the wording
           "here are top web results for exploring this topic")  # or it only searches


def refused_in(text, prompt):
    return any(words in text.lower() and words not in prompt.lower() for words in REFUSED)


def organize(draft, folders, notify, stopped=lambda: False):
    nonce = "tn" + uuid.uuid4().hex[:8]
    prompt = build_prompt(draft, folders, nonce)
    return converse([prompt, prompt], nonce, notify, stopped=stopped)


def answer(prompts, notify=None, limit=120):
    """An answer for the chat: {"body": text, "notes": [numbers of the notes it used]}. The first prompt that works counts;
    one that is a function gets the id and writes its own form.
    Without notify, it gives up instead of asking the user to do something."""
    nonce = "tn" + uuid.uuid4().hex[:8]
    form = ("\n\nReply with one code block holding only a JSON object, with these keys: "
            f'"id" (the text {nonce}), "body" (a string: your whole answer) and '
            '"notes" (a list with the numbers of the notes you used, or an empty list).')
    return converse([p(nonce) if callable(p) else p + form for p in prompts], nonce, notify, limit)


def converse(prompts, nonce, notify, limit=120, stopped=lambda: False):
    """Ask, and wait for the answer that carries this request's id. If Google refuses, try the next wording."""
    prompt, *others = prompts
    try:
        with chrome_page() as page:
            ask(page, prompt)
            deadline, asked = time.monotonic() + limit, False
            seen, changed = "", time.monotonic()
            while time.monotonic() < deadline:
                time.sleep(0.4)
                if stopped():
                    raise Stopped("Stopped")
                text = page.text()
                note = find_note(text, nonce)
                if note:
                    return note
                if text != seen:
                    seen, changed = text, time.monotonic()
                refused = refused_in(text, prompt)
                if refused and not others:
                    raise net.NetError("Google had no answer this time. Try other words")
                if refused or (not asked and not needs_human(page) and time.monotonic() - changed > QUIET):
                    if others:  # when Google stays silent, a second try usually works
                        prompt = others.pop(0)
                    ask(page, prompt)
                    seen, changed = "", time.monotonic()
                if notify is None and needs_human(page):
                    raise net.NetError("Google wants to check that you are human")
                if not asked and needs_human(page):
                    asked, deadline = True, time.monotonic() + 300
                    show_window(page)
                    notify("Google wants to check that you are human. "
                           "Please tick the box in the Chrome window on your computer.")
            raise net.NetError("AI Mode did not give an answer in time")
    except net.NetError:
        raise
    except Exception as e:  # browser errors: keep the draft and report
        raise net.NetError(f"Chrome problem ({type(e).__name__})") from None
