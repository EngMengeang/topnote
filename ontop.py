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
    app = os.environ.get("TOPNOTE_WINDOW")  # the Windows app says which window is its own
    window = int(app) if app else user.FindWindowW("Chrome_WidgetWin_1", "TopNote")
    # -1 is above all, -2 is like other windows; 0x13: do not move, resize or activate it
    return bool(window and user.SetWindowPos(window, wintypes.HWND(-1 if on else -2), 0, 0, 0, 0, 0x13))
