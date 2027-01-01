"""Notes, drafts and passnotes as plain files."""
import json
import os
import re
from datetime import datetime
from pathlib import Path


def safe_name(text, fallback):
    """A file or folder name that cannot escape its folder. Keeps Khmer letters."""
    text = re.sub(r'[\x00-\x1f/\\:*?"<>|]+', " ", str(text or ""))
    text = " ".join(text.split()).strip(" .")
    # Short enough for Windows paths; CON, NUL and similar are not allowed there.
    if re.fullmatch(r"(?i)(con|prn|aux|nul|com\d|lpt\d)(\..*)?", text):
        text = f"_{text}"
    text = text[:70]
    while len(text.encode("utf-8")) > 120:
        text = text[:-1]
    return text.strip(" .") or fallback


def note_date(path):
    """The "Date:" line inside the note; the file's own time if someone removed it."""
    text = path.read_text(encoding="utf-8", errors="replace")
    line = re.search(r"(?m)^Date: (.+?)\s*$", text.partition("-" * 40)[0])
    try:
        return datetime.strptime(line.group(1), "%A, %d %B %Y, %H:%M")
    except (AttributeError, ValueError):
        return datetime.fromtimestamp(path.stat().st_mtime)


class Store:
    def __init__(self, root):
        self.root = Path(root)
        self.notes = self.root / "Notes"
        self.passnotes = self.root / "Passnotes"
        self.draft = self.root / ".draft"
        self.drawings = self.root / ".drawings"  # where the boxes of a pipeline are; numbers only
        self.stars = self.root / ".favorites"  # which notes have a star: their places, one list
        self.removed = self.root / ".removed_drawing"  # the last one you deleted from the rough note
        for folder in (self.notes, self.passnotes):
            folder.mkdir(parents=True, exist_ok=True)
        try:
            os.chmod(self.root, 0o700)  # other accounts on this computer cannot look inside
        except OSError:
            pass  # some shared drives do not allow it

    def topics(self):
        return sorted(p.name for p in self.notes.iterdir() if p.is_dir())

    def topic_folder(self, topic):
        name = safe_name(topic, "General")
        # Reuse "Work" when asked for "work".
        for existing in self.topics():
            if existing.casefold() == name.casefold():
                return existing
        return name

    def read_drawings(self):
        try:
            found = json.loads(self.drawings.read_text(encoding="utf-8"))
            return found if isinstance(found, dict) else {}
        except (OSError, ValueError):
            return {}

    def write_drawing(self, key, layout, old=""):
        found = self.read_drawings()
        for gone in (key, old):
            found.pop(gone, None)
        if layout:
            found[key] = layout
        self._write_drawings(found)

    def read_stars(self):
        try:
            found = json.loads(self.stars.read_text(encoding="utf-8"))
            return [x for x in found if isinstance(x, str)] if isinstance(found, list) else []
        except (OSError, ValueError):
            return []

    def write_stars(self, ids):
        new = self.stars.with_name(".favorites.new")
        new.write_text(json.dumps(list(dict.fromkeys(ids)), ensure_ascii=False), encoding="utf-8")
        os.replace(new, self.stars)

    def move_stars(self, ids):
        """Notes have new names: {old place: new place}."""
        old = self.read_stars()
        new = [ids.get(x, x) for x in old]
        if new != old:
            self.write_stars(new)

    def read_removed(self):
        try:
            found = json.loads(self.removed.read_text(encoding="utf-8"))
            return found if isinstance(found, dict) and isinstance(found.get("text"), str) else {}
        except (OSError, ValueError):
            return {}

    def write_removed(self, text, layout):
        new = self.removed.with_name(".removed_drawing.new")
        new.write_text(json.dumps({"text": text, "layout": layout}, ensure_ascii=False), encoding="utf-8")
        os.replace(new, self.removed)

    def move_drawings(self, keys):
        """Notes have new keys: {old: new}. "" is the rough note; None throws its drawings away."""
        found, new = self.read_drawings(), {}
        for code, layout in found.items():
            names, dash, note = code.partition("-")
            if not dash or note not in keys:
                new.setdefault(code, layout)
            elif keys[note] is not None:
                new[f"{names}-{keys[note]}"] = layout
        if new != found:
            self._write_drawings(new)
        return new != found

    def _write_drawings(self, found):
        new = self.drawings.with_name(".drawings.new")
        new.write_text(json.dumps(found), encoding="utf-8")
        os.replace(new, self.drawings)  # whole or not at all

    # -- draft (already cleaned of passwords) ----------------------------
    def add_to_draft(self, text):
        with open(self.draft, "a", encoding="utf-8") as f:
            f.write(f"[{datetime.now():%Y-%m-%d %H:%M}]\n{text.strip()}\n\n")

    def read_draft(self):
        return self.draft.read_text(encoding="utf-8") if self.draft.exists() else ""

    def write_draft(self, blocks):
        """Replace the draft with [(time stamp, line)]. No lines removes the draft file."""
        if blocks:
            self.draft.write_text("".join(f"{stamp}\n{line}\n\n" for stamp, line in blocks), encoding="utf-8")
        else:
            self.draft.unlink(missing_ok=True)

    def clear_draft(self):
        self.draft.unlink(missing_ok=True)

    # -- notes: every note has its own folder -----------------------------
    def new_folder(self, topic, title):
        """A name no other note uses. Returns (topic, folder name)."""
        topic = self.topic_folder(topic)
        stem = safe_name(title, "Note")
        name, n = stem, 2
        while (self.notes / topic / name).exists() or (self.passnotes / topic / name).exists():
            name, n = f"{stem} ({n})", n + 1
        return topic, name

    def save_note(self, topic, name, title, body, mark=""):
        folder = self.notes / topic / name
        folder.mkdir(parents=True)
        path = folder / f"{name}.txt"
        path.write_text(
            f"{safe_name(title, 'Note')}\nDate: {datetime.now():%A, %d %B %Y, %H:%M}\nTopic: {topic}\n"
            f"{mark}{'-' * 40}\n\n{body.strip()}\n", encoding="utf-8")
        return path

    def find(self, words, limit=10):
        words = words.casefold().split()
        hits = []
        for path in sorted(self.notes.rglob("*.txt"), key=note_date, reverse=True):
            topic = path.relative_to(self.notes).parts[0]
            text = f"{topic}\n{path.read_text(encoding='utf-8', errors='replace')}".casefold()
            if all(w in text for w in words):
                hits.append(path)
        return hits[:limit]

    # -- passnotes: one <topic>_pass.txt inside each note's own folder -----
    def add_account(self, topic, name, label="", details=""):
        """Add an account area to this note's passnote. Returns (path, number)."""
        folder = self.passnotes / topic / name
        folder.mkdir(parents=True, exist_ok=True)
        path = folder / f"{'_'.join(topic.lower().split())}_pass.txt"
        old = path.read_text(encoding="utf-8") if path.exists() else ""
        number = max((int(n) for n in re.findall(r"(?m)^Account (\d+)", old)), default=0) + 1
        heading = f"Account {number}" + (f" - {label}" if label else "")
        content = details.strip() if details else "Email:\nPassword:"
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
        with os.fdopen(fd, "a", encoding="utf-8") as f:
            f.write(f"{heading}\n{content}\n\n")
        return path, number

    # Accounts typed during a draft wait here until /end chooses the topic.
    def pending(self):
        file = self.root / ".pending_accounts"
        return json.loads(file.read_text(encoding="utf-8")) if file.exists() else {}

    def add_pending(self, label, details):
        items = self.pending()
        key = str(max(map(int, items), default=0) + 1)
        items[key] = [label, details]
        self._write_pending(items)
        return key

    def _write_pending(self, items):
        fd = os.open(self.root / ".pending_accounts", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(items, f, ensure_ascii=False)

    def file_pending(self, topic, name, keys=None):
        """Move waiting accounts into a note's passnote. Returns {key: (path, number)}."""
        items = self.pending()
        keys = list(items) if keys is None else keys
        done = {key: self.add_account(topic, name, *items.pop(key)) for key in keys if key in items}
        if items:
            self._write_pending(items)
        else:
            (self.root / ".pending_accounts").unlink(missing_ok=True)
        return done
