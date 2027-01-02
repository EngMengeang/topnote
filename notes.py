"""Reading your saved notes. Only the Notes folder is read, never Passnotes."""
import os
from pathlib import Path

import todo
from storage import note_date

COLORS = ["#4f46e5", "#0d9488", "#d97706", "#db2777", "#2563eb", "#65a30d", "#9333ea", "#dc2626"]
DIVIDER = "-" * 40
PRIVATE = "Private: never sent to the AI"  # a line above the divider


def color(topic):
    return COLORS[sum(topic.encode("utf-8")) % len(COLORS)]


def split(text):
    """(header, body) of a note file. A file edited by hand may have no header."""
    head, divider, body = text.partition(DIVIDER)
    return (head, body) if divider else ("", text)


_known = {}  # file: (its time and size, the note). Reading every note for every word you save was slow


def _files(folder):
    with os.scandir(folder) as found:
        for one in sorted(found, key=lambda x: x.name):
            if one.is_dir(follow_symlinks=False):
                yield from _files(one.path)
            elif one.name.endswith((".txt", ".pdf")) and not one.is_symlink():
                yield one


def load_notes(root):
    """Newest first. Also which PDFs each note has, and its open to-dos."""
    base = Path(root) / "Notes"
    notes, seen, pdfs = [], set(), {}
    for one in _files(base) if base.is_dir() else ():
        path, folder = one.path, os.path.dirname(one.path)
        if path.endswith(".pdf"):
            pdfs.setdefault(folder, []).append(Path(path))
            continue
        now = one.stat()
        stamp = (now.st_mtime_ns, now.st_size, now.st_ino)
        seen.add(path)
        if _known.get(path, (None,))[0] == stamp:
            notes.append((path, _known[path][1]))
            continue
        file = path
        path = Path(path)
        rel = path.relative_to(base)
        head, body = split(path.read_text(encoding="utf-8", errors="replace"))
        title = head.strip().split("\n")[0] if head.strip() else path.stem
        note = ({"id": rel.as_posix(), "topic": rel.parts[0], "title": title,
                      "when": note_date(path), "body": body.strip(),
                      "private": PRIVATE in head.split("\n") or rel.parts[0].casefold() == "private"})
        note["todos"] = todo.waiting(note["body"])
        _known[file] = stamp, note
        notes.append((file, note))
    for gone in _known.keys() - seen:
        del _known[gone]
    notes = [{**note, "pdfs": pdfs.get(os.path.dirname(path), [])} for path, note in notes]
    return sorted(notes, key=lambda n: n["when"], reverse=True)
