"""Draws every TopNote logo file, and bar/LogoPaths.swift, from the outlines in shapes.json:
python3 brand/make.py
The letters start from Cormorant Garamond (SIL Open Font License) and were redrawn by hand."""
import base64
import json
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
SHAPES = json.loads((HERE / "shapes.json").read_text())
MILK, WHITE, INK = "#f6efdf", "#ffffff", "#1a1d29"
STEM, TIP = "#2f7d32", "#7cbf4a"  # the pencil, from its point to its top


def drawing(kind, ink, key, shadow=0.0, pencil=None):
    s = SHAPES[kind]
    w, h = s["size"]
    soft = "".join(f'<feDropShadow dx="{x}" dy="{y}" stdDeviation="{r}" flood-color="#6b5a33" flood-opacity="{a * shadow:.2f}"/>'
                   for x, y, r, a in ((3, 5, 5, .42), (10, 20, 22, .34)))
    defs = f'<linearGradient id="{key}g" x1="0" y1="1" x2="1" y2="0"><stop stop-color="{STEM}"/><stop offset="1" stop-color="{TIP}"/></linearGradient>'
    defs += f'<filter id="{key}s" x="-10%" y="-20%" width="120%" height="150%">{soft}</filter>' if shadow else ""
    lift = f' filter="url(#{key}s)"' if shadow else ""
    return f'<defs>{defs}</defs><path d="{s["ink"]}" fill="{ink}"{lift}/><path d="{s["pencil"]}" fill="{pencil or f"url(#{key}g)"}"/>', w, h


def svg(kind, ink, shadow=0.0, back=None, pad=60, pencil=None, key="a"):
    body, w, h = drawing(kind, ink, key, shadow, pencil)
    box = (-pad, -pad, w + 2 * pad, h + 2 * pad)
    fill = f'<rect x="{box[0]}" y="{box[1]}" width="{box[2]}" height="{box[3]}" fill="{back}"/>' if back else ""
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{" ".join(f"{v:g}" for v in box)}"><title>TopNote</title>{fill}{body}</svg>'


def icon(small=False):
    """The small one is for 32 pixels and less: thicker strokes, a deeper milk and less empty space."""
    body, w, h = drawing("markSmall" if small else "mark", WHITE, "i", 2.6 if small else 2.1)
    k = (690 if small else 610) / w
    top, low = ("#e8dbb9", "#d2c096") if small else ("#f0e5cb", "#dccca6")
    return ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024"><title>TopNote</title><defs><linearGradient id="m" x1="0" y1="0" x2="0" y2="1">'
            f'<stop stop-color="{top}"/><stop offset="1" stop-color="{low}"/></linearGradient></defs><rect x="100" y="100" width="824" height="824" rx="186" fill="url(#m)"/>'
            f'<g transform="translate({512 - w * k / 2 + 4:.1f} {512 - h * k / 2:.1f}) scale({k:.4f})">{body}</g></svg>')


def swift():
    lines = ["// Made by brand/make.py from brand/shapes.json. Do not edit by hand.", "import Foundation", "", "enum LogoPaths {"]
    for kind in ["markSmall", "nameSmall"]:  # the T, and the name in the small bar
        s = SHAPES[kind]
        lines += [f"    static let {kind}Size = CGSize(width: {s['size'][0]}, height: {s['size'][1]})",
                  f'    static let {kind}Ink = "{s["ink"]}"', f'    static let {kind}Pencil = "{s["pencil"]}"']
    return "\n".join(lines + ["}", ""])


def main():
    import cdp
    (HERE.parent / "bar" / "LogoPaths.swift").write_text(swift(), encoding="utf-8")
    files = {"logo-on-milk": svg("name", WHITE, 1.35, MILK, 260), "logo-on-dark": svg("name", WHITE), "logo-on-white-paper": svg("name", INK),
             "logo-one-colour": svg("name", INK, pencil=INK), "mark-on-dark": svg("mark", WHITE), "mark-on-white-paper": svg("mark", INK), "icon": icon(), "icon-small": icon(True)}
    for name, text in files.items():
        (HERE / f"{name}.svg").write_text(text, encoding="utf-8")
    (HERE.parent / "web" / "icon.svg").write_text(icon(True), encoding="utf-8")
    with cdp.hidden(cdp.find_browser()) as browser, tempfile.TemporaryDirectory(suffix=".iconset") as icons:
        page = browser.new_page()
        page.call("Emulation.setDefaultBackgroundColorOverride", {"color": {"r": 0, "g": 0, "b": 0, "a": 0}})

        def picture(text, width, path):
            w, h = map(float, text.split('viewBox="')[1].split('"')[0].split()[2:])
            size = {"width": width, "height": round(width * h / w)}
            page.call("Emulation.setDeviceMetricsOverride", {**size, "deviceScaleFactor": 1, "mobile": False})
            data = base64.b64encode(text.encode("utf-8")).decode()
            page.goto("data:text/html;base64," + base64.b64encode(f'<body style="margin:0"><img style="display:block;width:{width}px" src="data:image/svg+xml;base64,{data}">'.encode()).decode())
            page.evaluate("() => document.images[0].decode()")
            Path(path).write_bytes(base64.b64decode(page.call("Page.captureScreenshot", {"clip": {"x": 0, "y": 0, "scale": 1, **size}})["data"]))

        for name, text in files.items():
            picture(text, 2000 if "logo" in name else 1024, HERE / f"{name}.png")
        for size in (16, 32, 128, 256):  # 512 is enough; bigger ones only make the file heavy
            picture(icon(size <= 32), size, f"{icons}/icon_{size}x{size}.png")
            picture(icon(size * 2 <= 64), size * 2, f"{icons}/icon_{size}x{size}@2x.png")
        subprocess.run(["iconutil", "-c", "icns", icons, "-o", str(HERE / "icon.icns")], check=True)
    # The icon you see on start.command in Finder.
    script = ('ObjC.import("AppKit"); $.NSWorkspace.sharedWorkspace.setIconForFileOptions('
              '$.NSImage.alloc.initWithContentsOfFile("%s"), "%s", 0)' % (HERE / "icon.icns", HERE.parent / "start.command"))
    done = subprocess.run(["osascript", "-l", "JavaScript", "-e", script], capture_output=True, text=True)
    print("icon on start.command:", (done.stdout or done.stderr).strip())


if __name__ == "__main__":
    main()
