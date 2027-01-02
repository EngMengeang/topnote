"""Pipelines in a note, drawn for the PDF. "Extract -> Clean -> Load" is a chain; a name used again is the same box.
bar/Pipeline.swift draws the same thing on the page, with the same rules."""
import hashlib
import re
import unicodedata
from math import atan2, ceil, cos, degrees, hypot, isfinite, pi, sin

import pen

ARROW = re.compile(r"\s*(?:->|→|=>)\s*")
SPACED = re.compile(r"\s(?:->|→|=>)(?:\s|$)")
ENDS = re.compile(r"(?:->|→|=>)\s*$")
DASH = re.compile(r"^\s*(?:[-•*]\s+)?(?:\[[ xX]\]\s+)|^\s*[-•*]\s+")


def steps(line):
    return [s.strip() for s in ARROW.split(DASH.sub("", line)) if s.strip()]


def is_drawing(lines, about_flow):
    """Lines with arrows that follow each other: a drawing, or sentences that happen to have an arrow?"""
    return (any(len(steps(x)) > 2 or ENDS.search(x) for x in lines)
            or (len(lines) > 1 and not any(DASH.match(x) for x in lines)) or about_flow)


def read(lines):
    names, links = [], []
    for line in lines:
        last = None
        for name in steps(line):
            if name not in names:
                names.append(name)
            at = names.index(name)
            if last is not None and last != at and (last, at) not in links:
                links.append((last, at))
            last = at
    return names, links


def from_ai(text):
    """The arrows in an answer from the AI as lines of a note, or "" if there is no drawing in it."""
    links = []
    for line in str(text).replace("--&gt;", "->").replace("-&gt;", "->").replace("-->", "->").splitlines():
        line = re.sub(r"^\s*(?:\d+[.)]\s+|[-•*]\s+)", "", line.replace("`", "").replace("**", ""))
        if not ARROW.search(line):
            continue
        way = [re.sub(r"\s+", " ", re.sub(r"^[\s/•*\-]+", "", name)).strip(" \"“”;,")[:60].strip() for name in ARROW.split(line)]
        way = [name for name in way if name]
        links += [x for x in zip(way, way[1:]) if x[0] != x[1] and x not in links]
    names = {name for link in links for name in link}
    if not links or len(names) > 40:
        return ""
    lines = [f"{a} -> {b}" for a, b in links]
    return lines[0] + " ->" if len(lines) == 1 else "\n".join(lines)


def _width(text):
    """About how wide a text is in the PDF. Signs above and below a letter take no room."""
    return sum(0 if unicodedata.category(c) in ("Mn", "Cf") else 9.5 if ord(c) > 0x2ff else 7.6 for c in text)


def _hash(text):
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def key(names, note=""):
    """The code a drawing of a note is saved under. It holds no words of the note. No note: the rough one."""
    return _hash("\n".join(sorted(names))) + "-" + note


def clean_layout(code, layout):
    """What the bar sent, if it is a layout and nothing else. No boxes: you chose neat rows."""
    if not re.fullmatch(r"[0-9a-f]{64}-[0-9a-f]*", str(code)) or not isinstance(layout, dict):
        return None
    number = lambda n: isinstance(n, (int, float)) and not isinstance(n, bool) and isfinite(n) and abs(n) < 100000
    boxes, bends, names = layout.get("boxes"), layout.get("bends"), layout.get("names", [])
    if not all(isinstance(x, list) for x in (boxes, bends, names)) or len(boxes) > 300 or len(bends) > 3000 or len(names) not in (0, len(boxes)):
        return None
    if not all(isinstance(b, list) and len(b) == 2 and all(map(number, b)) for b in boxes):
        return None
    if not all(isinstance(b, list) and len(b) == 4 and all(map(number, b)) for b in bends):
        return None
    if not all(isinstance(n, str) and re.fullmatch(r"[0-9a-f]{8}", n) for n in names):
        return None
    loose = layout.get("loose", [])  # arrows with one free end: box, 1 if it leaves the box, and where that end is
    if not isinstance(loose, list) or len(loose) > 300 or not all(isinstance(l, list) and len(l) == 4 and all(map(number, l)) and 0 <= l[0] < len(boxes) for l in loose):
        return None
    return {"boxes": boxes, "bends": bends, "names": names, **({"loose": loose} if loose else {})}


def places(names, links, layouts, note):
    """(spots, bends, loose arrows) where you put these boxes, or None. bar/Sketch.swift has the same rules."""
    code = key(names, note)
    order = sorted(range(len(names)), key=lambda i: names[i])
    found = layouts.get(code) or layouts.get(code[:64])
    if found:
        if len(found["boxes"]) != len(names):
            return None
        pairs = [(i, at) for at, i in enumerate(order)]
    else:  # almost these boxes: you or the AI may have renamed one
        codes, best = [_hash(n)[:8] for n in names], None
        for other, one in sorted(layouts.items()):
            had = one.get("names") or []
            if other[64:] != "-" + note or not had:
                continue
            some = [(i, had.index(c)) for i, c in enumerate(codes) if c in had]
            if len(some) * 2 >= max(len(names), len(had)) and len({at for _, at in some}) == len(some) and (not best or len(some) > len(best[1])):
                best = one, some
        if not best:
            return None
        found, pairs = best
    w, h = _box(names)
    known = {i: tuple(found["boxes"][at]) for i, at in pairs}
    for i in range(len(names)):
        if i in known:
            continue
        before = next((known[a] for a, b in links if b == i and a in known), None)
        after = next((known[b] for a, b in links if a == i and b in known), None)
        near = ((before[0] + w + 42, before[1]) if before else (after[0] - w - 42, after[1]) if after
                else (min(x for x, _ in known.values()), max(y for _, y in known.values()) + h + 32))
        known[i] = _free(near, list(known.values()), w, h)
    now = {at: i for i, at in pairs}
    spots, wider = [known[i] for i in range(len(names))], 1
    for _ in range(60):
        if not any(abs(a[0] - b[0]) * wider < w and abs(a[1] - b[1]) * wider < h for i, a in enumerate(spots) for b in spots[:i]):
            break
        wider *= 1.06
    else:
        return None
    return ([(x * wider, y * wider) for x, y in spots],
            {(now[a], now[b]): (x * wider, y * wider) for a, b, x, y in found["bends"] if a in now and b in now},
            [(now[a], out == 1, (x * wider, y * wider)) for a, out, x, y in found.get("loose", []) if a in now])


def _free(near, others, w, h):
    """The nearest place that covers no other box."""
    is_open = lambda p: not any(abs(x - p[0]) < w + 10 and abs(y - p[1]) < h + 10 for x, y in others)
    if is_open(near):
        return near
    for ring in range(1, 400):
        for turn in range(24):
            a = turn * pi / 12 + pi / 2
            p = near[0] + cos(a) * ring * 10, near[1] + sin(a) * ring * 10
            if is_open(p):
                return p
    return near


def used(body, layouts, note):
    """Where the boxes of all drawings in this text are, if you moved any."""
    found, block = [], []
    for line in body.split("\n") + [""]:
        if SPACED.search(line):
            block.append(line)
        elif block:
            names, links = read(block)
            found.append(places(names, links, layouts, note) if names else None)
            block = []
    return [x if x[2] else x[:2] for x in found if x]


def _box(names):
    """All boxes have the size of the longest name."""
    return (max(44, min(max(map(_width, names)), 140)) + 28,
            max(ceil(_width(n) / 125) if _width(n) > 140 else 1 for n in names) * 19 + 18)


def _wire(a, b, w, h, bend, tail=None, head=None):
    """One arrow between two boxes, wherever they are: (svg path, tip x, tip y, turn) and all its points."""
    half = (a[0] + b[0]) / 2, (a[1] + b[1]) / 2
    through = (half[0] + bend[0], half[1] + bend[1]) if bend else None

    tail, head = tail or (w, h), head or (w, h)

    def side(c, other, size):
        dx, dy = (through or other)[0] - c[0], (through or other)[1] - c[1]
        return (-1 if dx < 0 else 1, 0) if abs(dx) / size[0] >= abs(dy) / size[1] else (0, -1 if dy < 0 else 1)

    edge = lambda c, n, size, far=0: (c[0] + n[0] * (size[0] / 2 + far), c[1] + n[1] * (size[1] / 2 + far))
    n, m = side(a, b, tail), side(b, a, head)
    start, end, e = edge(a, n, tail), edge(b, m, head), edge(b, m, head, 8)
    k, l = (max(12, abs((e[0] - start[0]) * v[0] + (e[1] - start[1]) * v[1]) / 2) for v in (n, m))
    c1, c2 = (start[0] + n[0] * k, start[1] + n[1] * k), (e[0] + m[0] * l, e[1] + m[1] * l)
    if through:
        x, y = ((through[i] - (start[i] + 3 * c1[i] + 3 * c2[i] + e[i]) / 8) * 4 / 3 for i in (0, 1))
        c1, c2 = (c1[0] + x, c1[1] + y), (c2[0] + x, c2[1] + y)
    far = max(.01, hypot(end[0] - c2[0], end[1] - c2[1]))
    d = (end[0] - c2[0]) / far, (end[1] - c2[1]) / far
    base = end[0] - d[0] * 8, end[1] - d[1] * 8
    curve = [tuple((1 - t) ** 3 * start[i] + 3 * (1 - t) ** 2 * t * c1[i] + 3 * (1 - t) * t * t * c2[i] + t ** 3 * base[i] for i in (0, 1)) for t in (j / 24 for j in range(25))]
    return (start, c1, c2, base), end, degrees(atan2(d[1], d[0])), curve


def placed(names, links, spots, bends, loose=()):
    """Like plan, but with the boxes where you put them."""
    w, h = _box(names)
    wires = []
    for a, b in links:
        bend, p, q = bends.get((a, b)), spots[a], spots[b]
        if not bend and a > b and (b, a) in links and (b, a) not in bends:  # the arrow that goes back runs around the other
            long = max(1, hypot(q[0] - p[0], q[1] - p[1]))
            x, y = -(q[1] - p[1]) / long, (q[0] - p[0]) / long
            far = abs(x) * w / 2 + abs(y) * h / 2 + 24
            bend = x * far, y * far
        wires.append(_wire(p, q, w, h, bend))
    for box, out, end in loose:
        wires.append(_wire(spots[box], end, w, h, None, head=(.1, .1)) if out else _wire(end, spots[box], w, h, None, tail=(.1, .1)))
    xs = [x + s for x, _ in spots for s in (-w / 2, w / 2)] + [p[0] for wire in wires for p in wire[3]]
    ys = [y + s for _, y in spots for s in (-h / 2, h / 2)] + [p[1] for wire in wires for p in wire[3]]
    left, top = min(xs) - 5, min(ys) - 5
    put = lambda *points: " ".join(f"{x - left:.1f},{y - top:.1f}" for x, y in points)
    return ([(x - w / 2 - left, y - h / 2 - top) for x, y in spots], (w, h),
            [(f"M{put(c[0])} C{put(*c[1:])}", end[0] - left, end[1] - top, round(turn, 1)) for c, end, turn, _ in wires],
            (max(xs) + 5 - left, max(ys) + 5 - top))


def plan(names, links, down):
    """[(x, y)] of the boxes, the box size, arrows as (svg path, tip x, tip y, turn), and the whole size."""
    w, h = _box(names)
    count = len(names)
    seen, back = [0] * count, set()

    def visit(i):
        seen[i] = 1
        for link in links:
            if link[0] == i:
                if seen[link[1]] == 1:
                    back.add(link)
                elif not seen[link[1]]:
                    visit(link[1])
        seen[i] = 2

    for i in [i for i in range(count) if not any(b == i for _, b in links)] + list(range(count)):
        if not seen[i]:
            visit(i)
    forward = [x for x in links if x not in back]
    rank = [0] * count
    for _ in range(count):
        for a, b in forward:
            rank[b] = max(rank[b], rank[a] + 1)
    columns, ways, pairs, extra = [[i for i in range(count) if rank[i] == r] for r in range(max(rank) + 1)], {}, [], count
    for a, b in forward:
        way = [a]
        for r in range(rank[a] + 1, rank[b]):  # a long arrow gets a free place in the columns it passes
            columns[r].append(extra)
            way.append(extra)
            extra += 1
        way.append(b)
        pairs += zip(way, way[1:])
        ways[a, b] = way
    for turn in range(6):
        ahead = turn % 2 == 0
        for r in range(len(columns)) if ahead else reversed(range(len(columns))):
            place = {item: i - (len(c) - 1) / 2 for c in columns for i, item in enumerate(c)}

            def pull(item):
                near = [place[a] for a, b in pairs if b == item] if ahead else [place[b] for a, b in pairs if a == item]
                return sum(near) / len(near) if near else place[item]

            columns[r].sort(key=pull)
    long, wide = (h, w) if down else (w, h)
    step, gap, edge = long + (30 if down else 42), 16, 3
    room = lambda item: wide if item < count else 10
    widths = [sum(map(room, c)) + gap * (len(c) - 1) for c in columns]
    widest, middle, column = max(widths), {}, {}
    for r, items in enumerate(columns):
        at = (widest - widths[r]) / 2
        for item in items:
            middle[item], column[item] = at + room(item) / 2, r
            at += room(item) + gap
    point = lambda along, side: (side + edge, along + edge) if down else (along + edge, side + edge)
    put = lambda *p: " ".join(f"{x:.1f},{y:.1f}" for x, y in p)
    boxes = [point(rank[i] * step, middle[i] - wide / 2) for i in range(count)]
    arrows, loops = [], 0
    for a, b in links:
        if (a, b) in ways:
            start, side = rank[a] * step + long, middle[a]
            path = "M" + put(point(start, side))
            for item in ways[a, b][1:]:
                end, new = column[item] * step - (6 if item < count else 0), middle[item]
                half = (start + end) / 2
                path += " C" + put(point(half, side), point(half, new), point(end, new))
                start, side = end, new
                if item >= count:
                    start += long
                    path += " L" + put(point(start, side))
            arrows.append((path, *point(rank[b] * step, side), 90 if down else 0))
        else:  # back to an earlier box, around the outside
            loops += 1
            one, two, out = rank[a] * step + long * .6, rank[b] * step + long * .4, widest + 16 * loops
            path = "M" + put(point(one, middle[a] + wide / 2)) + " L" + put(point(one, out), point(two, out), point(two, middle[b] + wide / 2 + 6))
            arrows.append((path, *point(two, middle[b] + wide / 2), 180 if down else -90))
    along, side = (len(columns) - 1) * step + long + 2 * edge, widest + (loops * 16 + 4 if loops else 0) + 2 * edge
    return boxes, (w, h), arrows, (side, along) if down else (along, side)


ABOUT = re.compile(r"(?i)^(?!.*next steps).*(flow|pipeline|process|steps|លំហូរ|ដំណើរការ)")


def write(names, links):
    """The lines of a drawing: as few as possible, each one a way through the boxes."""
    left, lines = list(links), []
    for start in [i for i in range(len(names)) if not any(b == i for _, b in links)] + list(range(len(names))):
        while first := next((x for x in left if x[0] == start), None):
            way = [start]
            while first:
                left.remove(first)
                way.append(first[1])
                first = next((x for x in left if x[0] == way[-1]), None)
            lines.append(" -> ".join(names[i] for i in way))
    lines += [f"{n} ->" for i, n in enumerate(names) if not any(i in x for x in links)]
    return lines[0] + " ->" if len(lines) == 1 and not ENDS.search(lines[0]) else "\n".join(lines)


def shape(lines, layouts, note, neat=False):
    """A drawing for the window: its boxes (by their middle), arrows and saved places."""
    names, links = read(lines)
    mine = None if neat else places(names, links, layouts, note)
    if mine:
        (w, h), (spots, bends, loose) = _box(names), mine
    else:
        boxes, (w, h), _, size = plan(names, links, False)
        if size[0] > 840:
            boxes, (w, h), _, size = plan(names, links, True)
        spots, bends, loose = [(x + w / 2, y + h / 2) for x, y in boxes], {}, []
    return {"names": names, "links": links, "spots": spots, "box": (w, h), "bends": [[*k, *v] for k, v in bends.items()],
            "loose": [[a, int(out), *end] for a, out, end in loose], "key": key(names, note), "text": "\n".join(lines)}


def parts(text, layouts, note):
    """A note as pieces: {"text"} or {"drawing"}, in turn."""
    found, words, block, heading = [], [], [], ""
    for line in text.split("\n") + [None]:
        if line is not None and SPACED.search(line):
            block.append(line)
            continue
        if block and is_drawing(block, bool(ABOUT.search(heading))) and read(block)[0]:
            found += [{"text": "\n".join(words)}, {"drawing": shape(block, layouts, note)}]
            words = []
        else:
            words += block
        block = []
        mine = pen.LINE.fullmatch(line or "")  # written by hand
        if mine:
            found += [{"text": "\n".join(words)}, {"pen": mine.group(1)}]
            words = []
        elif line is not None:
            words.append(line)
            heading = line if line.strip() else heading
    return found + [{"text": "\n".join(words)}]


def changed(wanted, note):
    """A drawing changed in the window: (its text, its code, where everything is)."""
    names = [" ".join(ARROW.sub(" ", str(n)).split())[:200] or "Step" for n in wanted["names"]][:300]
    for i, n in enumerate(names):  # the same name would be the same box
        more = 2
        while names[i] in names[:i]:
            names[i], more = f"{n} {more}", more + 1
    count = range(len(names))
    links = [(int(a), int(b)) for a, b in wanted["links"] if int(a) in count and int(b) in count and a != b]
    text = write(names, links)
    order = sorted(count, key=lambda i: names[i])
    at = {i: n for n, i in enumerate(order)}
    layout = {"boxes": [list(wanted["spots"][i]) for i in order], "names": [_hash(names[i])[:8] for i in order],
              "bends": [[at[a], at[b], x, y] for a, b, x, y in wanted.get("bends", []) if (a, b) in links],
              "loose": [[at[a], out, x, y] for a, out, x, y in wanted.get("loose", []) if a in at]}
    code = key(names, note)
    return text, code, clean_layout(code, layout)


def drawing(lines, inline, layouts=None, note="", width=670, height=860):
    """The drawing as HTML. inline turns a name into safe HTML."""
    names, links = read(lines)
    if not names:
        return ""
    mine = places(names, links, layouts or {}, note)
    if mine:
        boxes, (w, h), arrows, size = placed(names, links, *mine)
    else:
        boxes, (w, h), arrows, size = plan(names, links, False)
        if size[0] > width / .8:
            boxes, (w, h), arrows, size = plan(names, links, True)
    zoom = min(1, width / size[0], height / size[1])
    lines_svg = "".join(f'<path d="{path}"/><path class="tip" d="M0,0 L-8,-5 L-8,5 Z" transform="translate({x:.1f},{y:.1f}) rotate({turn})"/>'
                        for path, x, y, turn in arrows)
    cards = "".join(f'<div class="step" style="left:{x:.1f}px;top:{y:.1f}px;width:{w:.1f}px;height:{h:.1f}px"><span>{inline(n)}</span></div>'
                    for (x, y), n in zip(boxes, names))
    return (f'<div class="drawing" style="width:{size[0]:.0f}px;height:{size[1]:.0f}px;zoom:{zoom:.3f}">'
            f'<svg width="{size[0]:.0f}" height="{size[1]:.0f}">{lines_svg}</svg>{cards}</div>')
