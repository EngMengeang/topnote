"""Choices that the program itself needs: where notes are saved, and what goes in a PDF.
How the bar looks is kept by the bar."""
import json
import os
import sys
from pathlib import Path

VERSION = "2.7.1"  # shown in Settings; the Mac app takes it from here; windows/setup.iss and windows/TopNote.cs say the same
if sys.platform == "darwin":
    PLACE = Path.home() / "Library" / "Application Support"
elif os.name == "nt":
    PLACE = Path(os.environ.get("APPDATA") or Path.home())
else:
    PLACE = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
DATA = Path(os.environ.get("TOPNOTE_DATA") or Path(__file__).resolve().parent)  # the login and the .env file; the Windows app keeps them apart from the program
FILE = PLACE / "telenote" / "settings.json"
DOCUMENTS = Path.home() / "Documents"
OLD = [DOCUMENTS / "telenotepersonal_bot", DOCUMENTS / "EC Note"]  # from before the app was called TopNote
DEFAULTS = {"folder": str(next((p for p in OLD if p.is_dir()), DOCUMENTS / "TopNote")), "pdf_logins": True, "on_top": False}


class Settings:
    def __init__(self, file=None):
        """Without a file, nothing is kept (used by the tests)."""
        self.file = Path(file) if file else None
        self.values = dict(DEFAULTS)
        try:
            saved = json.loads(self.file.read_text(encoding="utf-8")) if self.file else {}
            self.values.update({k: v for k, v in saved.items() if k in DEFAULTS and type(v) is type(DEFAULTS[k])})
        except (OSError, ValueError, AttributeError):
            pass  # never saved yet, or not readable: use the defaults

    def __getitem__(self, name):
        return self.values[name]

    def set(self, name, value):
        values = {**self.values, name: value}
        if self.file:
            self.file.parent.mkdir(parents=True, exist_ok=True)
            temporary = self.file.with_name(self.file.name + ".saving")
            temporary.write_text(json.dumps(values, ensure_ascii=False, indent=1), encoding="utf-8")
            os.replace(temporary, self.file)  # never left half written
        self.values = values
