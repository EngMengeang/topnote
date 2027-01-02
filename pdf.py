"""Turn a note into a designed A4 PDF with Chrome (no window, no scripts, no network)."""
import html
import re
import threading

import cdp
import pen
import pipeline
import todo

REFERENCE = re.compile(r"(?:see )?(Account \d+) in ([^\s()]+_pass\.txt) \(folder ([^()]*(?:\([^()]*\))?[^()]*)\)")
KINDS = [
    ("summary", r"summary|overview|សង្ខេប", "✦"),
    ("actions", r"action|to.?do|next steps|tasks|ត្រូវធ្វើ|សកម្មភាព|ភារកិច្ច", "☐"),
    ("decisions", r"decision|agreed|ការសម្រេច|សេចក្តីសម្រេច", "✓"),
    ("passwords", r"password|ពាក្យសម្ងាត់", "🔒"),
    ("flow", r"flow|pipeline|process|steps|លំហូរ|ដំណើរការ", "➜"),
]
HEADING_WORDS = (r"(update|summary|overview|details|decisions|action items|passwords|flow|next steps|schedule|notes"
                 r"|សង្ខេប|ព័ត៌មាន|ការសម្រេច|ការងារត្រូវធ្វើ|សកម្មភាព)")
_LOCK = threading.Lock()


def esc(text):
    return html.escape(str(text), quote=True)


def sections(body):
    """Split a plain-text note into [heading, lines]."""
    result = [["", []]]
    lines = body.split("\n")
    for i, raw in enumerate(lines):
        line = raw.strip()
        if not line:
            continue
        chosen = todo.HEADING.fullmatch(line)
        if chosen:
            result.append([chosen.group(2), []])
            continue
        starts_block = i == 0 or not lines[i - 1].strip()
        short = len(line) <= 45 and not pen.LINE.fullmatch(line) and not re.match(r"[-•*]\s|\d{1,3}[.)]\s", line) and not todo.LINE.fullmatch(line) and not todo.RULE.fullmatch(line) and not re.search(r"[.!?។,]$", line)
        if short and not pipeline.ARROW.search(line) and (
                line.endswith(":") or re.match(HEADING_WORDS, line, re.I)
                or (starts_block and ":" not in line and i + 1 < len(lines) and lines[i + 1].strip())):
            result.append([line.rstrip(":"), []])
        else:
            result[-1][1].append(line)
    return [s for s in result if s[0] or s[1]]


def inline(text, folders):
    """Escape a line and show passnote references as small locked labels."""
    out, last = "", 0
    for m in REFERENCE.finditer(text):
        folders[m.group(2) + "|" + m.group(3)] = (m.group(2), m.group(3))
        out += esc(text[last:m.start()]) + f'<span class="lock">🔒 {esc(m.group(1))} · {esc(m.group(2))}</span>'
        last = m.end()
    return out + esc(text[last:])


def logins_html(logins):
    """Each login from the note's passnote, ready to use."""
    cards = ""
    for name, text in logins:
        lines = [x.strip() for x in text.split("\n") if x.strip()]
        if all(x.endswith((":", "：")) for x in lines):
            shown = '<p class="blank">Not filled in yet</p>'
        else:
            shown = "".join(f"<p>{esc(x)}</p>" for x in lines)
        cards += f'<div class="login"><b>{esc(name)}</b>{shown}</div>'
    return f'<section class="where"><h2><i>🔒</i>Logins</h2>{cards}</section>'


def blocks_html(body, logins=(), layouts=None, note="", ink=None):
    """The styled sections of a note, used by the PDF."""
    folders, blocks = {}, ""
    for heading, lines in sections(body):
        kind, icon = next(((k, i) for k, pattern, i in KINDS if re.search(pattern, heading, re.I)), ("plain", "●"))
        inner, open_list = "", ""
        close = lambda: f"</{open_list[:2]}>" if open_list else ""
        at = 0
        while at < len(lines):
            line, end = lines[at], at
            while end < len(lines) and pipeline.SPACED.search(lines[end]):
                end += 1
            block, at = lines[at:end], at + 1
            task, number = todo.LINE.fullmatch(line), todo.NUMBER.fullmatch(line)
            bullet = re.match(r"[-•*]\s+(.*)", line)
            hand = pen.LINE.fullmatch(line)
            if task:
                inner += ("" if open_list == "ul todo" else close() + '<ul class="todo">') + f'<li class="{"done" if task.group(2) != " " else "open"}">{inline(task.group(4) or "", folders)}</li>'
                open_list = "ul todo"
            elif todo.RULE.fullmatch(line):
                inner += close() + "<hr>"
                open_list = ""
            elif hand:
                inner += close() + f'<div class="hand">{ink(hand.group(1)) if ink else ""}</div>'
                open_list = ""
            elif (block and pipeline.is_drawing(block, kind == "flow")) or len(pipeline.steps(line)) > 2:
                inner += close() + pipeline.drawing(block or [line], lambda name: inline(name, folders), layouts, note)
                open_list, at = "", max(at, end)
            elif bullet:
                inner += ("" if open_list == "ul" else close() + "<ul>") + f"<li>{inline(bullet.group(1), folders)}</li>"
                open_list = "ul"
            elif number:
                inner += ("" if open_list == "ol" else close() + "<ol>") + f'<li value="{number.group(1)}">{inline(number.group(2), folders)}</li>'
                open_list = "ol"
            else:
                inner += close() + f"<p>{inline(line, folders)}</p>"
                open_list = ""
        inner += close()
        title = f"<h2><i>{icon}</i>{esc(heading)}</h2>" if heading else ""
        blocks += f'<section class="{kind}">{title}{inner}</section>'
    where = "".join(f"<p><b>{esc(f)}</b><br>{esc(d)}</p>" for f, d in folders.values())
    if logins:
        blocks += logins_html(logins)
    elif where:
        blocks += f'<section class="where"><h2><i>🔒</i>Where the logins are kept</h2>{where}</section>'
    return blocks


def build_html(note, accent, logins=(), layouts=None, key="", ink=None):
    blocks = blocks_html(note["body"], logins, layouts, key, ink)
    when = note["when"]
    return f"""<!doctype html><meta charset="utf-8"><title>{esc(note['title'])}</title><style>
:root{{--c:{accent}}}*{{box-sizing:border-box;-webkit-print-color-adjust:exact;print-color-adjust:exact}}
body{{margin:0;color:#1f2430;font:11.5pt/1.7 -apple-system,"Helvetica Neue","Khmer Sangam MN","Khmer UI","Leelawadee UI","Noto Sans Khmer",sans-serif}}
header{{background:linear-gradient(120deg,var(--c),color-mix(in srgb,var(--c) 55%,#111827));color:#fff;
border-radius:16px;padding:26px 28px;margin-bottom:20px;position:relative;overflow:hidden}}
header::after{{content:"";position:absolute;right:-45px;top:-60px;width:190px;height:190px;border-radius:50%;background:#ffffff22}}
.kicker{{font-size:8.5pt;letter-spacing:2.5px;opacity:.8}}h1{{margin:6px 0 12px;font-size:23pt;line-height:1.35}}
.tag{{display:inline-block;background:#ffffff2e;border-radius:99px;padding:2px 12px;font-size:9.5pt;margin-right:6px}}
section{{margin:0 0 14px;padding:2px 4px}}
h2{{font-size:13pt;color:var(--c);margin:0 0 8px;break-after:avoid;border-bottom:2px solid color-mix(in srgb,var(--c) 22%,#fff);padding-bottom:4px}}
h2 i{{font-style:normal;margin-right:8px}}p{{margin:5px 0}}ul{{margin:4px 0;padding-left:20px}}li{{margin:4px 0;break-inside:avoid}}
li::marker{{color:var(--c)}}ol{{margin:4px 0;padding-left:24px}}hr{{border:0;border-top:1px solid #d9dce5;margin:12px 0}}
.summary{{background:color-mix(in srgb,var(--c) 9%,#fff);border-left:5px solid var(--c);border-radius:10px;padding:14px 18px}}
.summary h2{{border:0;padding:0}}
.actions ul,.decisions ul{{list-style:none;padding:0}}
.actions li,.decisions li{{border:1px solid #e5e7ef;border-radius:9px;padding:7px 12px 7px 38px;position:relative}}
.actions li::before{{content:"";position:absolute;left:13px;top:12px;width:12px;height:12px;border:1.8px solid var(--c);border-radius:3px}}
.decisions li::before{{content:"✓";position:absolute;left:14px;color:var(--c);font-weight:700}}
.todo.todo{{list-style:none;padding:0}}.todo.todo li{{border:0;padding:0 0 0 26px;position:relative}}
.todo.todo li::before{{content:"";position:absolute;left:3px;top:4.5px;width:13px;height:13px;border:1.8px solid var(--c);border-radius:3.5px;box-sizing:border-box}}
.todo.todo .done{{color:#7b8296;text-decoration:line-through}}.todo.todo .done::before{{background:var(--c)}}
.todo.todo .done::after{{content:"";position:absolute;left:7.3px;top:6.3px;width:4.5px;height:7.5px;border:solid #fff;border-width:0 1.8px 1.8px 0;transform:rotate(42deg)}}
.lock{{display:inline-block;background:#fff7e6;border:1px solid #f4c56a;color:#8a5800;border-radius:6px;padding:0 8px;margin:1px 3px;font-size:9.5pt}}
.where{{background:#fff7e6;border:1px dashed #e0a63a;border-radius:10px;padding:12px 18px;break-inside:avoid;font-size:9.5pt;overflow-wrap:anywhere}}
.where h2{{color:#8a5800;border:0}}
.login{{background:#fff;border:1px solid #f4c56a;border-radius:9px;padding:8px 14px;margin:8px 0;break-inside:avoid}}
.login p{{margin:2px 0;font:11pt/1.6 Menlo,"Khmer Sangam MN",monospace}}.login .blank{{color:#8a8f9e;font-family:inherit}}
.hand{{margin:10px 0}}.hand svg{{display:block;width:100%;height:auto}}
.drawing{{position:relative;margin:12px auto;break-inside:avoid}}.drawing svg{{position:absolute;left:0;top:0;overflow:visible}}
.drawing path{{fill:none;stroke:#6b7285;stroke-width:1.7}}.drawing .tip{{fill:#6b7285;stroke:none}}
.step{{position:absolute;display:flex;align-items:center;justify-content:center;text-align:center;font-size:13.5px;line-height:19px;font-weight:500;
border:1.8px solid var(--c);background:color-mix(in srgb,var(--c) 8%,#fff);border-radius:10px;padding:0 8px;overflow-wrap:anywhere}}
</style><header><div class="kicker">MEETING NOTE</div><h1>{esc(note['title'])}</h1>
<span class="tag">{esc(note['topic'])}</span><span class="tag">{when:%A, %d %B %Y}</span><span class="tag">{when:%H:%M}</span></header>{blocks}"""


def make_pdf(note, accent, logins=(), layouts=None, key="", ink=None):
    """Returns the PDF as bytes."""
    footer = ('<div style="width:100%;font:8px Helvetica Neue,Arial,sans-serif;color:#9aa1b4;text-align:center;-webkit-print-color-adjust:exact">'
              '<svg width="13" height="11" viewBox="0 0 818.0 713.0" style="vertical-align:-1.5px;margin-right:4px">'
              '<path fill="#1a1d29" d="M390 713Q356 713 347 688Q338 663 346 615L438 115Q438.1 114.5 438.2 114C276.5 115.5 138.2 137.8 0 206C110 108 270 62 480 64C620 65 720 50 818 0C754.4 89 651.2 112 520.4 114L431 615Q425 643 430 652.5Q435 662 443 662Q454 662 467 652Q480 642 496 627Q500 623 504 627Q508 631 504 635Q473 672 446 692.5Q419 713 390 713Z"/>'
              '<path fill="#3f9440" d="M584.7 631.4C594.5 593 608.1 554.6 626 514C668 418 720 328 792 242C756 354 712 456 662 548C656.2 559.2 650.3 570.6 644.3 582.1L654 564C694 514 740 476 806 448C766 504 716.1 553.9 640.1 589.9C631.5 606.3 622.7 622.7 613.5 638.9L584.7 631.4ZM570 710C572.8 687 576.8 664.5 582.1 642.1L607.9 648.8C595.8 669.9 583.2 690.6 570 710Z"/></svg>'
              'TopNote · page '
              '<span class="pageNumber"></span> of <span class="totalPages"></span></div>')
    with _LOCK:
        return cdp.pdf(cdp.find_browser(), build_html(note, accent, logins, layouts, key, ink), footer)
