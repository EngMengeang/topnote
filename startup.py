"""Open TopNote when the computer starts. For the Windows app; the Mac app does it itself."""
import os

HOME = r"Software\Microsoft\Windows\CurrentVersion"
APP = os.environ.get("TOPNOTE_APP", "")
can = os.name == "nt" and bool(APP)


def _value(key, name="TopNote"):
    import winreg
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, HOME + key) as k:
            return winreg.QueryValueEx(k, name)[0]
    except OSError:
        return None


def on():
    """None where TopNote cannot do it."""
    if not can:
        return None
    off = _value(r"\Explorer\StartupApproved\Run")  # Task Manager can turn it off too: then the first number is odd
    return _value(r"\Run") is not None and not (off and off[0] & 1)


def put(wanted):
    if not can:
        return
    import winreg
    with winreg.CreateKey(winreg.HKEY_CURRENT_USER, HOME + r"\Run") as k:
        if wanted:
            winreg.SetValueEx(k, "TopNote", 0, winreg.REG_SZ, f'"{APP}" --login')
        elif _value(r"\Run") is not None:
            winreg.DeleteValue(k, "TopNote")
    if _value(r"\Explorer\StartupApproved\Run") is not None:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, HOME + r"\Explorer\StartupApproved\Run", 0, winreg.KEY_SET_VALUE) as k:
            winreg.DeleteValue(k, "TopNote")
