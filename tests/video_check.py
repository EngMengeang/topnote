"""Do real YouTube videos play in the window? Muted, in a hidden browser, without any login. Needs the internet. Run: python tests/video_check.py"""
import base64
import os
import sys
import tempfile
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import cdp
import server
from core import App
from storage import Store

# Official music videos: their owners block pages from 127.0.0.1
VIDEOS = sys.argv[1:] or ["kJQP7kiw5Fk", "JGwWNGJdvx8", "fJ9rUzIMcZQ", "hT_nvWreIhg", "9bZkp7q19f0", "gdZLi9oWNZg", "uidhN3Z-NEA", "4I_DvnxLupc"]
with tempfile.TemporaryDirectory() as folder, cdp.hidden(cdp.find_browser()) as browser:
    web = server.make_server(App(Store(folder), {}), "secret", port=0)
    threading.Thread(target=web.serve_forever, daemon=True).start()
    page = browser.new_page()
    page.goto(f"http://127.0.0.1:{web.server_port}/#secret")
    page.evaluate("() => { tab('tube', true); addEventListener('message', e => { if (e.data?.video) (window.said ??= {})[e.data.video + e.data.what + e.data.number] = 1 }) }")
    played = 0
    for video in VIDEOS:
        for kind in ("mousePressed", "mouseReleased"):  # a click lets a page play with sound
            page.call("Input.dispatchMouseEvent", {"type": kind, "x": 300, "y": 300, "button": "left", "clickCount": 1})
        page.evaluate(f"() => play({{id: '{video}', title: 'Video'}})")
        end, said = time.monotonic() + 12, ""
        while time.monotonic() < end and not said:
            time.sleep(0.1)
            said = page.evaluate(f"() => Object.keys(window.said || {{}}).find(k => k === '{video}state1' || k.startsWith('{video}error')) || ''")
        played += said.endswith("state1")
        print(video, "plays" if said.endswith("state1") else said or "no answer: " + str(page.evaluate("() => Object.keys(window.said || {})")))
    if os.environ.get("CI"):
        folder = Path(__file__).resolve().parents[1] / "pictures"
        folder.mkdir(exist_ok=True)
        (folder / "real-video.png").write_bytes(base64.b64decode(page.call("Page.captureScreenshot")["data"]))
        page.goto(f"http://127.0.0.1:{web.server_port}/player#{VIDEOS[0]}")  # and from the address that was refused
        time.sleep(5)
        (folder / "real-video-old-address.png").write_bytes(base64.b64decode(page.call("Page.captureScreenshot")["data"]))
    web.shutdown()
print(f"{played} of {len(VIDEOS)} play")
sys.exit(played < len(VIDEOS))
