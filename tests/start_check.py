"""Starts the real TopNote the way a person does, looks if it answers, and closes its window. Only for GitHub's test computers:
it writes a .env file, so that no Google login is needed."""
import os
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parents[1]
if not os.environ.get("CI"):
    sys.exit("This is only for GitHub's test computers.")
(HERE / ".env").write_text("GEMINI_API_KEY=none\n")
start = {"win32": ["cmd", "/c", "start.bat"], "darwin": [sys.executable, "telenote.py", "--window"]}.get(sys.platform, ["sh", "start.sh"])


def windows():
    """The ids of the browser windows this TopNote opened."""
    if os.name == "nt":
        ask = "Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*window-profile*' -and $_.CommandLine -like '*--app=*' -and $_.Name -ne 'powershell.exe' } | ForEach-Object { $_.ProcessId }"
        found = subprocess.run(["powershell", "-NoProfile", "-Command", ask], capture_output=True, text=True).stdout
    else:
        found = subprocess.run(["pgrep", "-f", "--", "--app=http://127.0.0.1"], capture_output=True, text=True).stdout
    return [int(x) for x in found.split()]


def picture(name):
    (HERE / "pictures").mkdir(exist_ok=True)
    shot = ("Add-Type -AssemblyName System.Windows.Forms,System.Drawing; $b=[Windows.Forms.SystemInformation]::VirtualScreen; $i=New-Object Drawing.Bitmap $b.Width,$b.Height; "
            f"[Drawing.Graphics]::FromImage($i).CopyFromScreen($b.Location,[Drawing.Point]::Empty,$b.Size); $i.Save('{HERE / 'pictures' / name}')")
    subprocess.run(["powershell", "-NoProfile", "-Command", shot], check=False)


def folder_window():
    """The real Windows window for choosing a folder: is it there, on top, and does it give the folder back?"""
    import ctypes
    import threading
    sys.path.insert(0, str(HERE))
    import picker
    user, home, said = ctypes.windll.user32, Path.home() / "Documents" / "Khmer ខ្មែរ", {}
    home.mkdir(parents=True, exist_ok=True)
    from ctypes import wintypes
    room, place, top = wintypes.RECT(), wintypes.RECT(), user.FindWindowW(None, "TopNote")
    user.SystemParametersInfoW(48, 0, ctypes.byref(room), 0)
    user.GetWindowRect(top, ctypes.byref(place))
    import ontop
    for on in (True, False):
        assert ontop.put(on) and bool(user.GetWindowLongW(top, -20) & 8) == on, "Keep on top does not work"
    print("screen", room.right, room.bottom, "window", place.left, place.top, place.right, place.bottom)
    assert top and place.right <= room.right + 12 and place.bottom <= room.bottom + 12, "the window does not fit on the screen"
    picture("real-window.png")
    for button, wanted in ((1, home), (2, None)):  # 1 is Select Folder, 2 is Cancel
        thread = threading.Thread(target=lambda: said.update(picker.choose(home)))
        thread.start()
        for _ in range(60):
            found = user.FindWindowW("#32770", picker.TITLE)
            if found and user.IsWindowVisible(found):
                break
            time.sleep(0.5)
        assert found, "the folder window did not open"
        time.sleep(3)
        assert user.GetWindowLongW(user.GetWindow(found, 4), -20) & 8 or user.GetWindowLongW(found, -20) & 8, "the folder window can be behind TopNote"
        picture(f"real-folder-{button}.png")
        user.PostMessageW(found, 0x111, button, 0)
        thread.join(30)
        assert not thread.is_alive() and "problem" not in said, said
        assert (Path(said["chosen"]).samefile(wanted) if wanted else said["chosen"] == ""), said
    print("the folder window opens on top, and Select and Cancel work")


app = subprocess.Popen(start, cwd=HERE, stdin=subprocess.DEVNULL)
page = ""
for _ in range(60):
    try:
        page = urllib.request.urlopen("http://127.0.0.1:8765/", timeout=2).read().decode("utf-8")
        break
    except OSError:
        time.sleep(0.5)
assert "TopNote" in page, "it did not start"
print("it started")
for _ in range(40):
    if windows():
        break
    time.sleep(0.5)
time.sleep(3)
assert windows() and app.poll() is None, "its window did not stay open"
print("its window is open")
if os.name == "nt":
    folder_window()
second = subprocess.run([sys.executable, "telenote.py", "--window"], cwd=HERE, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=40)
assert second.returncode == 1 and "Close the other" in second.stderr, f"a second copy started: {second}"
print("a second copy does not start")
for pid in windows():
    try:
        os.kill(pid, 15)
    except OSError:
        pass
app.wait(timeout=30)
print("closing the window stops it")
