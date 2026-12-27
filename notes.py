"""Reading your saved notes. Only the Notes folder is read, never Passnotes."""
from pathlib import Path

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


def load_notes(root):
    """Newest first."""
    base = Path(root) / "Notes"
    notes = []
    for path in base.rglob("*.txt"):
        if path.is_symlink():
            continue
        rel = path.relative_to(base)
        head, body = split(path.read_text(encoding="utf-8", errors="replace"))
        title = head.strip().split("\n")[0] if head.strip() else path.stem
        notes.append({"id": rel.as_posix(), "topic": rel.parts[0], "title": title,
                      "when": note_date(path), "body": body.strip(),
                      "private": PRIVATE in head.split("\n") or rel.parts[0].casefold() == "private"})
    return sorted(notes, key=lambda n: n["when"], reverse=True)
