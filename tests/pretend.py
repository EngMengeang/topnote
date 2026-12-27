"""A pretend Trash inside the notes folder, so no test fills the real one."""
from pathlib import Path


def trash(root):
    root = Path(root).resolve()

    def put(paths):
        for path in paths:
            if path.exists():
                new, n = root / "Trashed" / path.resolve().relative_to(root), 2
                first = new
                while new.exists():
                    new, n = first.with_name(f"{first.stem} ({n}){first.suffix}"), n + 1
                new.parent.mkdir(parents=True, exist_ok=True)
                path.rename(new)
    return put
