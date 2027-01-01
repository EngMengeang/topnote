"""A QR code for a short web address, as a picture. One size is enough here: version 4, level M, up to 62 letters."""
SIZE = 33

_EXP, _LOG = [0] * 512, [0] * 256
_x = 1
for _i in range(255):
    _EXP[_i], _LOG[_x] = _x, _i
    _x = _x << 1 ^ (0x11D if _x & 128 else 0)
for _i in range(255, 512):
    _EXP[_i] = _EXP[_i - 255]


def _times(a, b):
    return _EXP[_LOG[a] + _LOG[b]] if a and b else 0


def _check(data, count=18):
    """The extra bytes that let a camera read a code with a few spots on it."""
    rule = [1]
    for i in range(count):
        new = rule + [0]
        for j, c in enumerate(rule):
            new[j + 1] ^= _times(c, _EXP[i])
        rule = new
    rest = list(data) + [0] * count
    for i in range(len(data)):
        lead = rest[i]
        for j, c in enumerate(rule):
            rest[i + j] ^= _times(c, lead)
    return rest[-count:]


def _words(text):
    data = text.encode("utf-8")
    if len(data) > 62:
        raise ValueError("too long for this code")
    bits = "0100" + f"{len(data):08b}" + "".join(f"{b:08b}" for b in data) + "0000"
    bits += "0" * (-len(bits) % 8)
    words = [int(bits[i:i + 8], 2) for i in range(0, len(bits), 8)][:64]
    words += [(0xEC, 0x11)[i % 2] for i in range(64 - len(words))]
    blocks = [words[:32], words[32:]]
    checks = [_check(b) for b in blocks]
    return [b[i] for i in range(32) for b in blocks] + [c[i] for i in range(18) for c in checks]


_MASKS = [lambda r, c: (r + c) % 2 == 0, lambda r, c: r % 2 == 0, lambda r, c: c % 3 == 0, lambda r, c: (r + c) % 3 == 0,
          lambda r, c: (r // 2 + c // 3) % 2 == 0, lambda r, c: r * c % 2 + r * c % 3 == 0,
          lambda r, c: (r * c % 2 + r * c % 3) % 2 == 0, lambda r, c: ((r + c) % 2 + r * c % 3) % 2 == 0]


def _ugly(grid):
    """Long runs and big blocks are hard for a camera."""
    bad = 0
    for lines in (grid, list(zip(*grid))):
        for line in lines:
            text = "".join("1" if x else "0" for x in line)
            run = 1
            for a, b in zip(text, text[1:] + "x"):
                if a == b:
                    run += 1
                else:
                    bad += run - 2 if run >= 5 else 0
                    run = 1
            bad += 40 * (text.count("10111010000") + text.count("00001011101"))
    bad += 3 * sum(grid[r][c] == grid[r][c + 1] == grid[r + 1][c] == grid[r + 1][c + 1] for r in range(SIZE - 1) for c in range(SIZE - 1))
    return bad + 10 * int(abs(sum(map(sum, grid)) * 100 / SIZE ** 2 - 50) // 5)


def grid(text):
    """Rows of True (dark) and False."""
    fixed = [[None] * SIZE for _ in range(SIZE)]
    for top, left in ((0, 0), (0, SIZE - 7), (SIZE - 7, 0)):  # the three eyes
        for r in range(-1, 8):
            for c in range(-1, 8):
                if 0 <= top + r < SIZE and 0 <= left + c < SIZE:
                    fixed[top + r][left + c] = 0 <= r <= 6 and 0 <= c <= 6 and (r in (0, 6) or c in (0, 6) or (2 <= r <= 4 and 2 <= c <= 4))
    for r in range(-2, 3):
        for c in range(-2, 3):
            fixed[26 + r][26 + c] = max(abs(r), abs(c)) != 1
    for i in range(8, SIZE - 8):
        fixed[6][i] = fixed[i][6] = i % 2 == 0
    marks = ([(8, i) for i in (0, 1, 2, 3, 4, 5, 7, 8)] + [(i, 8) for i in (7, 5, 4, 3, 2, 1, 0)],
             [(SIZE - 1 - i, 8) for i in range(7)] + [(8, SIZE - 8 + i) for i in range(8)])
    for place in marks:
        for r, c in place:
            fixed[r][c] = False
    fixed[SIZE - 8][8] = True
    bits = "".join(f"{w:08b}" for w in _words(text))
    way, up, right = [], True, SIZE - 1
    while right > 0:
        if right == 6:
            right -= 1
        for r in (range(SIZE - 1, -1, -1) if up else range(SIZE)):
            way += [(r, c) for c in (right, right - 1) if fixed[r][c] is None]
        up, right = not up, right - 2
    best = None
    for number, mask in enumerate(_MASKS):
        out = [row[:] for row in fixed]
        for i, (r, c) in enumerate(way):
            out[r][c] = (i < len(bits) and bits[i] == "1") != mask(r, c)
        code = number << 10  # level M is 00
        for i in range(14, 9, -1):
            code ^= 0x537 << i - 10 if code >> i & 1 else 0
        code = (number << 10 | code) ^ 0x5412
        for place in marks:
            for i, (r, c) in enumerate(place):
                out[r][c] = bool(code >> 14 - i & 1)
        worse = _ugly(out)
        if best is None or worse < best[0]:
            best = worse, out
    return best[1]


def svg(text):
    path = "".join(f"M{c + 4} {r + 4}h1v1h-1z" for r, row in enumerate(grid(text)) for c, dark in enumerate(row) if dark)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {SIZE + 8} {SIZE + 8}" shape-rendering="crispEdges">'
            f'<path fill="#fff" d="M0 0h{SIZE + 8}v{SIZE + 8}H0z"/><path fill="#000" d="{path}"/></svg>')
