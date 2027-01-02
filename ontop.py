"""Keep the window version above other windows. Only Windows lets a program do that to a browser window; the Mac bar does it itself."""
import os

can = os.name == "nt"


def put(on):
    if not can:
        return False
    import ctypes
    from ctypes import wintypes
    user = ctypes.WinDLL("user32")
    user.FindWindowW.restype = wintypes.HWND
    user.SetWindowPos.argtypes = [wintypes.HWND, wintypes.HWND] + [ctypes.c_int] * 4 + [wintypes.UINT]
    if os.environ.get("TOPNOTE_APP"):  # the app started this program; a folder window can have the same name
        import login
        window = next((w for w, title in login._windows(os.getppid()) if title == "TopNote"), None)
    else:
        window = user.FindWindowW("Chrome_WidgetWin_1", "TopNote")
    # -1 is above all, -2 is like other windows; 0x13: do not move, resize or activate it
    return bool(window and user.SetWindowPos(window, wintypes.HWND(-1 if on else -2), 0, 0, 0, 0, 0x13))
