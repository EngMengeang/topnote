"""Move everything TopNote saved to another folder. Old files go only after every copy is checked."""
import filecmp
import os
import shutil
from pathlib import Path

from settings import DATA

ITEMS = ("Notes", "Passnotes", "Pen", "Deleted", ".draft", ".pending_accounts", ".drawings", ".removed_drawing", ".favorites")  # anything else in the folder is not ours
CODE = Path(__file__).resolve().parent


class MoveError(Exception):
    """Says in plain words why the notes were not moved."""


def shown(path):
    """A path the way notes write it: short when it is inside your home folder."""
    path = Path(path)
    return (path.relative_to(Path.home()) if path.is_relative_to(Path.home()) else path).as_posix()  # / on Windows too


def online(path):
    """Is this folder copied to the internet by another program?"""
    return any(part.lower().startswith(("onedrive", "dropbox", "google drive", "googledrive", "my drive", "iclouddrive", "icloud drive", "cloudstorage", "mobile documents")) for part in Path(path).parts)


def _things(folder):
    return [p for p in folder.iterdir() if p.name not in (".DS_Store", ".localized")]


def plan(old, chosen):
    """The folder that will be used. A folder with other things in it gets its own "TopNote" folder inside."""
    old, chosen = Path(old).resolve(), Path(chosen)
    if not chosen.is_absolute() or not chosen.is_dir():
        raise MoveError("I can't find that folder. Choose another one.")
    chosen = chosen.resolve()
    try:
        if chosen == old:
            raise MoveError("Your notes are already in that folder.")
        shared = chosen == Path.home() or os.path.ismount(chosen) or _things(chosen)
        target = chosen / "TopNote" if shared else chosen
        if target == old:
            raise MoveError("Your notes are already in that folder.")
        if target.is_relative_to(old):
            raise MoveError("That folder is inside the one you use now. Choose one outside it.")
        if target.is_relative_to(CODE) or target.is_relative_to(DATA):
            raise MoveError("That is where the TopNote program lives. Choose another folder, "
                            "so your notes are never shared with the program.")
        if "(" in str(target) or ")" in str(target):
            raise MoveError("Choose a folder without ( or ) in its name or path. The links to your logins need that.")
        if target.exists() and (not target.is_dir() or _things(target)):
            raise MoveError(f"There is already something in {shown(target)}. Choose an empty folder.")
        if not os.access(chosen, os.W_OK):
            raise MoveError("I'm not allowed to save in that folder. Choose another one.")
    except OSError:
        raise MoveError("I'm not allowed to look in that folder. Choose another one.") from None
    return target


def _files(folder):
    """Every file below, links included but not followed."""
    for place, folders, names in os.walk(folder):
        for name in names + [f for f in folders if os.path.islink(os.path.join(place, f))]:
            yield Path(place) / name


def _same(a, b):
    if a.is_symlink():
        return b.is_symlink() and os.readlink(a) == os.readlink(b)
    return filecmp.cmp(a, b, shallow=False)


def move(old, target, switch):
    """Copy, check, call switch(), and only then remove the old files.
    Returns False when some old files had to stay. If anything fails, the old folder is still complete and in use."""
    names = {Path(old), Path(old).resolve()}  # one folder can have two names, through a link
    old, target = Path(old).resolve(), Path(target)
    items = [old / name for name in ITEMS if (old / name).exists()]
    made = not target.exists()
    checked = {}
    try:
        files = [f for item in items for f in (_files(item) if item.is_dir() else [item])]
        need = sum(f.lstat().st_size for f in files)
        if shutil.disk_usage(target.parent).free < need * 2 + 10_000_000:
            raise MoveError("There is not enough free space there. Nothing was moved.")
        target.mkdir(exist_ok=True)
        for f in files:
            checked[f] = f.lstat()
        for item in items:
            if item.is_dir():
                shutil.copytree(item, target / item.name, symlinks=True)
            else:
                shutil.copy2(item, target / item.name)
        for f in files:
            if not _same(f, target / f.relative_to(old)):
                raise MoveError("A copied file was not the same as the original, so nothing was moved. Please try again.")
        _repoint(names, target)
        switch()
    except BaseException as e:
        for name in ITEMS:  # the target was empty, so these are only our copies
            path = target / name
            shutil.rmtree(path, ignore_errors=True) if path.is_dir() else path.unlink(missing_ok=True)
        if made:
            shutil.rmtree(target, ignore_errors=True) if target.is_dir() and not _things(target) else None
        if isinstance(e, OSError):
            raise MoveError(f"I could not copy your notes there, so nothing was moved. ({e.strerror or type(e).__name__})") from None
        raise
    return _remove(old, items, checked)


def _repoint(names, target):
    """Notes say which folder their password file is in. Point them to the new one; keep each file's time."""
    before = [f"(folder {shown(old / 'Passnotes')}/".encode("utf-8") for old in names]
    after = f"(folder {shown(target / 'Passnotes')}/".encode("utf-8")
    for path in (target / "Notes").rglob("*.txt"):
        if path.is_symlink():
            continue
        data = new = path.read_bytes()
        for text in before:
            new = new.replace(text, after)
        if new != data:
            times = path.stat()
            path.write_bytes(new)
            os.utime(path, ns=(times.st_atime_ns, times.st_mtime_ns))


def _remove(old, items, checked):
    try:
        for f, was in checked.items():
            now = f.lstat()
            if (now.st_mtime_ns, now.st_size) == (was.st_mtime_ns, was.st_size):  # not changed since it was copied
                f.unlink()
        for item in items:
            if item.is_dir():
                for place, _, _ in os.walk(item, topdown=False):
                    if not os.listdir(place):
                        os.rmdir(place)
        left = any(item.exists() for item in items)
        if not left and not _things(old):
            for name in (".DS_Store", ".localized"):
                (old / name).unlink(missing_ok=True)
            old.rmdir()
        return not left
    except OSError:
        return False
