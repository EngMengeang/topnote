"""Moves files to the computer's own Trash (the Recycle Bin on Windows), so nothing deleted stays with your notes."""
import os
import shutil
import sys
from datetime import datetime
from pathlib import Path
from urllib.parse import quote

def put(paths):
    """All of them, or an OSError."""
    paths = [Path(p).absolute() for p in paths if Path(p).exists()]
    if not paths:
        return
    (_mac if sys.platform == "darwin" else _windows if os.name == "nt" else _linux)(paths)
    if any(p.exists() for p in paths):
        raise OSError(5, "the Recycle Bin did not take it" if os.name == "nt" else "the Trash did not take it")


def _mac(paths):
    """The Mac's own way (NSFileManager), so Finder can put it back."""
    from ctypes import CDLL, POINTER, byref, c_bool, c_char_p, c_void_p, cast, CFUNCTYPE
    CDLL("/System/Library/Frameworks/Foundation.framework/Foundation")
    objc = CDLL("/usr/lib/libobjc.A.dylib")
    objc.objc_getClass.restype = objc.sel_registerName.restype = objc.objc_autoreleasePoolPush.restype = c_void_p
    objc.objc_getClass.argtypes = objc.sel_registerName.argtypes = [c_char_p]
    objc.objc_autoreleasePoolPop.argtypes = [c_void_p]
    address = cast(objc.objc_msgSend, c_void_p).value

    def tell(what, name, *given, answer=c_void_p, kinds=()):
        return CFUNCTYPE(answer, c_void_p, c_void_p, *(kinds or [c_void_p] * len(given)))(address)(what, objc.sel_registerName(name), *given)

    def url(path):
        text = tell(objc.objc_getClass(b"NSString"), b"stringWithUTF8String:", os.fsencode(path), kinds=[c_char_p])
        return tell(objc.objc_getClass(b"NSURL"), b"fileURLWithPath:", text)

    pool, done, out = objc.objc_autoreleasePoolPush(), [], POINTER(c_void_p)
    try:
        files = tell(objc.objc_getClass(b"NSFileManager"), b"defaultManager")
        for path in paths:
            now, why = c_void_p(), c_void_p()
            if not tell(files, b"trashItemAtURL:resultingItemURL:error:", url(path), byref(now), byref(why), answer=c_bool, kinds=[c_void_p, out, out]):
                for old, new in reversed(done):  # all or nothing
                    tell(files, b"moveItemAtURL:toURL:error:", new, url(old), byref(why), answer=c_bool, kinds=[c_void_p, c_void_p, out])
                raise OSError(5, "the Trash did not take it")
            done.append((path, now.value))
    finally:
        objc.objc_autoreleasePoolPop(pool)


def _windows(paths):
    import ctypes
    from ctypes import wintypes

    class Job(ctypes.Structure):
        if ctypes.sizeof(ctypes.c_void_p) == 4:
            _pack_ = 1
        _fields_ = [("window", wintypes.HWND), ("what", wintypes.UINT), ("files", ctypes.c_void_p), ("to", ctypes.c_void_p), ("how", wintypes.WORD),
                    ("stopped", wintypes.BOOL), ("names", ctypes.c_void_p), ("title", ctypes.c_void_p)]

    names = ctypes.create_unicode_buffer("\0".join(map(str, paths)) + "\0")
    # delete (3), into the bin, quietly; but Windows asks first if this drive has no bin and it would be gone for ever
    job = Job(None, 3, ctypes.addressof(names), None, 0x40 | 0x10 | 0x4 | 0x400 | 0x4000, False, None, None)
    if ctypes.windll.shell32.SHFileOperationW(ctypes.byref(job)) or job.stopped:
        raise OSError(5, "the Recycle Bin did not take it")


def _linux(paths):
    """The Trash every Linux desktop shows (freedesktop.org)."""
    home = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local" / "share") / "Trash"
    for kind in ("files", "info"):
        (home / kind).mkdir(parents=True, exist_ok=True, mode=0o700)
    done = []
    try:
        for path in paths:
            name, n = path.name, 2
            while True:
                try:
                    info = open(home / "info" / f"{name}.trashinfo", "x", encoding="utf-8")
                    break
                except FileExistsError:
                    name, n = f"{path.stem} ({n}){path.suffix}", n + 1
            with info:
                info.write(f"[Trash Info]\nPath={quote(str(path))}\nDeletionDate={datetime.now():%Y-%m-%dT%H:%M:%S}\n")
            done.append((path, home / "files" / name, Path(info.name)))
            shutil.move(str(path), str(home / "files" / name))
    except OSError:
        for old, new, info in reversed(done):
            if new.exists() and not old.exists():
                shutil.move(str(new), str(old))
            info.unlink(missing_ok=True)
        raise
