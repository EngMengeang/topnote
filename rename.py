"""New names for notes and folders, and deleting them. If anything fails, every file is put back as it was."""
import os
from pathlib import Path

import notes as library
import secrets_guard
from move import shown
from storage import safe_name


class RenameError(Exception):
    """Says in plain words why the name was not changed."""


def new_name(text):
    name = safe_name(text, "")
    if not name:
        raise RenameError("Write a name first.")
    if secrets_guard.redact(name, lambda: "x")[1] or secrets_guard.redact(str(text), lambda: "x")[1]:
        raise RenameError("That looks like a password, so I did not use it as a name.")
    return name


class _Steps:
    """Changes to files that can all be taken back."""
    def __init__(self):
        self.back = []

    def rename(self, old, new):
        if str(old) == str(new) or not old.exists():
            return
        if new.exists() and not new.samefile(old):  # the same file: only capital letters change
            raise FileExistsError(17, "the name is used already")
        old.rename(new)
        self.back.append(lambda: new.rename(old))

    def write(self, path, data):
        old = path.read_bytes()
        if data == old:
            return
        times = path.stat()

        def undo():
            path.write_bytes(old)
            os.utime(path, ns=(times.st_atime_ns, times.st_mtime_ns))

        self.back.append(undo)
        temporary = path.with_name(path.name + ".saving")
        self.back.append(lambda: temporary.unlink(missing_ok=True))
        temporary.write_bytes(data)
        temporary.replace(path)

    def __enter__(self):
        return self

    def __exit__(self, kind, error, _):
        if kind:
            for undo in reversed(self.back):
                undo()
        if isinstance(error, OSError):
            raise RenameError(f"I could not do that, so everything is as it was. ({error.strerror or kind.__name__})") from None


def _repoint(store, text, old, new, files=()):
    """Notes say where their password file is: "in work_pass.txt (folder .../Passnotes/Work/Plan)"."""
    for root in {store.passnotes, store.passnotes.resolve()}:
        for before, after in files:
            text = text.replace(f"{before} (folder {shown(root)}/{old}", f"{after} (folder {shown(root)}/{new}")
        text = text.replace(f"(folder {shown(root)}/{old}", f"(folder {shown(root)}/{new}")
    return text


def _head(text, change):
    """Change the lines above the divider only."""
    head, divider, body = text.partition(library.DIVIDER)
    return "\n".join(change(head.split("\n"))) + divider + body if divider else text


def _taken(folder, name, own):
    return folder.is_dir() and any(p.name.casefold() == name.casefold() and p.name != own for p in folder.iterdir())


def rename_note(store, note, text):
    """Returns the note's new id."""
    title, path = new_name(text), store.notes / note["id"]
    parts = Path(note["id"]).parts
    if len(parts) != 3 or parts[1] != path.stem:
        raise RenameError("This note was put here by hand, so I can't rename it.")
    topic, old = parts[0], parts[1]
    name, n = title, 2
    while _taken(store.notes / topic, name, old) or _taken(store.passnotes / topic, name, old):
        name, n = f"{title} ({n})", n + 1

    def head(lines):
        first = next((i for i, line in enumerate(lines) if line.strip()), 0)
        return lines[:first] + [title + ("\r" if lines[first].endswith("\r") else "")] + lines[first + 1:]  # Windows ends lines with \r\n

    with _Steps() as steps:
        steps.rename(store.passnotes / topic / old, store.passnotes / topic / name)
        steps.rename(store.notes / topic / old, store.notes / topic / name)
        folder = store.notes / topic / name
        for file in sorted(folder.iterdir()):  # the note and its PDFs
            if file.name == f"{old}.txt" or (file.name.startswith(f"{old} v") and file.suffix == ".pdf"):
                steps.rename(file, folder / (name + file.name[len(old):]))
        file = folder / f"{name}.txt"
        whole = _head(file.read_bytes().decode("utf-8"), head)
        steps.write(file, _repoint(store, whole, f"{topic}/{old})", f"{topic}/{name})").encode("utf-8"))
    return f"{topic}/{name}/{name}.txt"


def rename_folder(store, topic, text):
    """Returns the folder's new name."""
    name = new_name(text)
    if topic not in store.topics():
        raise RenameError("I can't find that folder any more.")
    if topic.casefold() == "private":
        raise RenameError("The Private folder keeps its name. That name keeps its notes away from the AI.")
    if _taken(store.notes, name, topic) or _taken(store.passnotes, name, topic):
        raise RenameError(f"There is already a folder called {name}.")
    before, after = (f"{'_'.join(x.lower().split())}_pass.txt" for x in (topic, name))

    with _Steps() as steps:
        steps.rename(store.passnotes / topic, store.passnotes / name)
        steps.rename(store.notes / topic, store.notes / name)
        moved = set()
        for file in sorted((store.passnotes / name).glob(f"*/{before}")):
            steps.rename(file, file.with_name(after))
            moved.add(file.parent.name)
        for file in sorted((store.notes / name).rglob("*.txt")):
            if file.is_symlink():
                continue
            whole = _head(file.read_bytes().decode("utf-8"), lambda lines: [x.replace(topic, name, 1) if x.rstrip("\r") == f"Topic: {topic}" else x for x in lines])
            steps.write(file, _repoint(store, whole, f"{topic}/", f"{name}/", [(before, after)] if moved else []).encode("utf-8"))
    return name


def delete_folder(store, topic):
    """The whole folder goes into the Deleted folder, with its PDFs and password files. Nothing is erased."""
    if topic not in store.topics():
        raise RenameError("I can't find that folder any more.")
    bin_, name, n = store.root / "Deleted", topic, 2
    while any((bin_ / kind / name).exists() for kind in ("Notes", "Passnotes")):
        name, n = f"{topic} ({n})", n + 1
    with _Steps() as steps:
        for kind in ("Passnotes", "Notes"):
            (bin_ / kind).mkdir(parents=True, exist_ok=True)
            steps.rename(store.root / kind / topic, bin_ / kind / name)


def delete_note(store, note):
    """Into the Deleted folder, with its PDFs and its password file. Nothing is erased: put it back in Notes and it is there again."""
    path = Path(note["id"])
    own = len(path.parts) == 3 and path.parts[1] == path.stem  # else put here by hand: only this file goes
    place = path.parent if own else path
    bin_, n, name = store.root / "Deleted", 2, place.name
    while (bin_ / "Notes" / place.with_name(name)).exists() or (bin_ / "Passnotes" / place.with_name(name)).exists():
        name, n = f"{place.stem if not own else place.name} ({n}){'' if own else place.suffix}", n + 1
    with _Steps() as steps:
        for kind in ("Passnotes", "Notes") if own else ("Notes",):
            if (store.root / kind / place).exists():
                new = bin_ / kind / place.with_name(name)
                new.parent.mkdir(parents=True, exist_ok=True)
                steps.rename(store.root / kind / place, new)
    for kind in (store.passnotes, store.notes):
        folder = kind / path.parts[0]
        try:
            if len(path.parts) > 1 and all(p.name == ".DS_Store" for p in folder.iterdir()):  # the last note of its folder
                (folder / ".DS_Store").unlink(missing_ok=True)
                folder.rmdir()
        except OSError:
            pass
