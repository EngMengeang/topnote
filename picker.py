"""The computer's own window for choosing a folder, for the window version. The Mac bar has its own."""
import atexit
import os
import shutil
import subprocess
import sys
import threading

TITLE = "Where should TopNote keep your notes?"
_open = threading.Lock()
_running = []

# In a program of its own: such a window wants to be the main thing a program does.
TK = """import sys
if sys.platform == "win32":
    import ctypes
    try:
        ctypes.windll.shcore.SetProcessDpiAwareness(1)
    except Exception:
        pass
import tkinter
from tkinter import filedialog
root = tkinter.Tk()
root.title("TopNote")
root.attributes("-alpha", 0)
root.geometry("1x1+%d+%d" % (root.winfo_screenwidth() // 2, root.winfo_screenheight() // 3))
root.attributes("-topmost", True)
root.update()
root.lift()
root.focus_force()
path = filedialog.askdirectory(parent=root, initialdir=sys.argv[1], title=sys.argv[2], mustexist=True)
sys.stdout.buffer.write(str(path or "").encode("utf-8"))
"""
POWERSHELL = """[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
Add-Type -AssemblyName System.Windows.Forms
$d = New-Object System.Windows.Forms.FolderBrowserDialog
$d.Description = $env:TOPNOTE_TITLE; $d.SelectedPath = $env:TOPNOTE_START
$top = New-Object System.Windows.Forms.Form -Property @{TopMost = $true}
if ($d.ShowDialog($top) -eq 'OK') { [Console]::Out.Write($d.SelectedPath) }"""
MAC = ('on run a', 'activate', 'return POSIX path of (choose folder with prompt (item 2 of a) default location (POSIX file (item 1 of a)))', 'end run')


def _ways(start):
    """What this computer may have, the best first: (command, codes that mean "cancelled")."""
    tk = ([sys.executable, "-c", TK, start, TITLE], ())
    if sys.platform == "darwin":
        return [(["osascript", *(x for line in MAC for x in ("-e", line)), start, TITLE], (1,))]
    if os.name == "nt":
        app = os.environ.get("TOPNOTE_APP")  # the Windows app has the window built in
        return [([app, "--pick-folder", start, TITLE], ())] if app else [tk, (["powershell", "-NoProfile", "-STA", "-Command", POWERSHELL], ())]
    return [(["zenity", "--file-selection", "--directory", f"--title={TITLE}", f"--filename={start}/"], (1,)),
            (["kdialog", "--getexistingdirectory", start, "--title", TITLE], (1,)), tk]


def choose(start):
    """{"chosen": folder}, {"chosen": ""} when nothing was chosen, or {"problem": why}."""
    if not _open.acquire(blocking=False):
        return {"chosen": "", "message": "The folder window is open already. Look behind the other windows."}
    try:
        for command, cancelled in _ways(str(start)):
            if not shutil.which(command[0]):
                continue
            proc = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL,
                                    env={**os.environ, "TOPNOTE_START": str(start), "TOPNOTE_TITLE": TITLE},
                                    creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
            _running.append(proc)
            said = proc.communicate()[0].decode("utf-8", "replace").strip("\r\n")
            _running.remove(proc)
            if proc.returncode == 0 or proc.returncode in cancelled:
                return {"chosen": said if proc.returncode == 0 else ""}
        return {"problem": "This computer has no window for choosing a folder. Type the folder here."}
    finally:
        _open.release()


@atexit.register
def stop():
    """TopNote is closing: its folder window closes too."""
    for proc in list(_running):
        proc.kill()
