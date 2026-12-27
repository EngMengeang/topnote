"""Starts the real E&C Note the way a person does, looks if it answers, and closes its window. Only for GitHub's test computers:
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
    """The ids of the browser windows this E&C Note opened."""
    if os.name == "nt":
        ask = "Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*window-profile*' -and $_.CommandLine -like '*--app=*' -and $_.Name -ne 'powershell.exe' } | ForEach-Object { $_.ProcessId }"
        found = subprocess.run(["powershell", "-NoProfile", "-Command", ask], capture_output=True, text=True).stdout
    else:
        found = subprocess.run(["pgrep", "-f", "--", "--app=http://127.0.0.1"], capture_output=True, text=True).stdout
    return [int(x) for x in found.split()]


app = subprocess.Popen(start, cwd=HERE, stdin=subprocess.DEVNULL)
page = ""
for _ in range(60):
    try:
        page = urllib.request.urlopen("http://127.0.0.1:8765/", timeout=2).read().decode("utf-8")
        break
    except OSError:
        time.sleep(0.5)
assert "E&amp;C Note" in page, "it did not start"
print("it started")
for _ in range(40):
    if windows():
        break
    time.sleep(0.5)
time.sleep(3)
assert windows() and app.poll() is None, "its window did not stay open"
print("its window is open")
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
