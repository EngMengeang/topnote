"""Turn a note into a designed A4 PDF with Chrome (no window, no scripts, no network)."""
import html
import re
import threading

import cdp
import pipeline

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
        starts_block = i == 0 or not lines[i - 1].strip()
        short = len(line) <= 45 and not re.match(r"[-•*]\s", line) and not re.search(r"[.!?។,]$", line)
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


def blocks_html(body, logins=(), layouts=None, note=""):
    """The styled sections of a note, used by the PDF."""
    folders, blocks = {}, ""
    for heading, lines in sections(body):
        kind, icon = next(((k, i) for k, pattern, i in KINDS if re.search(pattern, heading, re.I)), ("plain", "●"))
        inner, open_list = "", False
        at = 0
        while at < len(lines):
            line, end = lines[at], at
            while end < len(lines) and pipeline.SPACED.search(lines[end]):
                end += 1
            block, at = lines[at:end], at + 1
            bullet = re.match(r"[-•*]\s+(.*)", line)
            if (block and pipeline.is_drawing(block, kind == "flow")) or len(pipeline.steps(line)) > 2:
                inner += ("</ul>" if open_list else "") + pipeline.drawing(block or [line], lambda name: inline(name, folders), layouts, note)
                open_list, at = False, max(at, end)
            elif bullet:
                inner += ("" if open_list else "<ul>") + f"<li>{inline(bullet.group(1), folders)}</li>"
                open_list = True
            else:
                inner += ("</ul>" if open_list else "") + f"<p>{inline(line, folders)}</p>"
                open_list = False
        inner += "</ul>" if open_list else ""
        title = f"<h2><i>{icon}</i>{esc(heading)}</h2>" if heading else ""
        blocks += f'<section class="{kind}">{title}{inner}</section>'
    where = "".join(f"<p><b>{esc(f)}</b><br>{esc(d)}</p>" for f, d in folders.values())
    if logins:
        blocks += logins_html(logins)
    elif where:
        blocks += f'<section class="where"><h2><i>🔒</i>Where the logins are kept</h2>{where}</section>'
    return blocks


def build_html(note, accent, logins=(), layouts=None, key=""):
    blocks = blocks_html(note["body"], logins, layouts, key)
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
li::marker{{color:var(--c)}}
.summary{{background:color-mix(in srgb,var(--c) 9%,#fff);border-left:5px solid var(--c);border-radius:10px;padding:14px 18px}}
.summary h2{{border:0;padding:0}}
.actions ul,.decisions ul{{list-style:none;padding:0}}
.actions li,.decisions li{{border:1px solid #e5e7ef;border-radius:9px;padding:7px 12px 7px 38px;position:relative}}
.actions li::before{{content:"";position:absolute;left:13px;top:12px;width:12px;height:12px;border:1.8px solid var(--c);border-radius:3px}}
.decisions li::before{{content:"✓";position:absolute;left:14px;color:var(--c);font-weight:700}}
.lock{{display:inline-block;background:#fff7e6;border:1px solid #f4c56a;color:#8a5800;border-radius:6px;padding:0 8px;margin:1px 3px;font-size:9.5pt}}
.where{{background:#fff7e6;border:1px dashed #e0a63a;border-radius:10px;padding:12px 18px;break-inside:avoid;font-size:9.5pt;overflow-wrap:anywhere}}
.where h2{{color:#8a5800;border:0}}
.login{{background:#fff;border:1px solid #f4c56a;border-radius:9px;padding:8px 14px;margin:8px 0;break-inside:avoid}}
.login p{{margin:2px 0;font:11pt/1.6 Menlo,"Khmer Sangam MN",monospace}}.login .blank{{color:#8a8f9e;font-family:inherit}}
.drawing{{position:relative;margin:12px auto;break-inside:avoid}}.drawing svg{{position:absolute;left:0;top:0;overflow:visible}}
.drawing path{{fill:none;stroke:#6b7285;stroke-width:1.7}}.drawing .tip{{fill:#6b7285;stroke:none}}
.step{{position:absolute;display:flex;align-items:center;justify-content:center;text-align:center;font-size:13.5px;line-height:19px;font-weight:500;
border:1.8px solid var(--c);background:color-mix(in srgb,var(--c) 8%,#fff);border-radius:10px;padding:0 8px;overflow-wrap:anywhere}}
</style><header><div class="kicker">MEETING NOTE</div><h1>{esc(note['title'])}</h1>
<span class="tag">{esc(note['topic'])}</span><span class="tag">{when:%A, %d %B %Y}</span><span class="tag">{when:%H:%M}</span></header>{blocks}"""


def make_pdf(note, accent, logins=(), layouts=None, key=""):
    """Returns the PDF as bytes."""
    footer = ('<div style="width:100%;font:8px Helvetica Neue,Arial,sans-serif;color:#9aa1b4;text-align:center;-webkit-print-color-adjust:exact">'
              '<svg width="29" height="10" viewBox="0 0 1960.7 650.0" style="vertical-align:-1.5px;margin-right:4px">'
              '<path fill="#1a1d29" d="M534 506Q542 464 568 432Q595 400 633 372Q664 350 697 328Q685 304 677 280Q669 253 666 228Q663 202 667 176Q675 131 702 95Q729 59 770 37Q812 16 863 16Q892 16 918 25Q944 34 957 55Q970 76 964 111Q957 151 931 181Q905 212 867 237Q830 263 789 286Q781 291 773 296Q781 313 790 329Q820 381 860 428Q897 470 938 507Q947 493 954 478Q974 438 982 393Q989 355 979 334Q969 312 926 312Q925 312 924 312Q923 311 923 307Q924 301 928 301L1137 300Q1138 300 1138 300Q1140 301 1139 306Q1138 312 1135 312Q1103 312 1086 318Q1070 324 1060 338Q1050 352 1041 373Q1026 405 1006 442Q986 479 957 515Q955 517 953 520Q1004 564 1050 589Q1098 617 1130 624Q1131 625 1132 626Q1133 627 1132 631Q1131 636 1128 636H1007Q995 636 977 628Q960 621 932 601Q917 590 899 574Q895 578 891 581Q853 611 804 629Q756 648 696 648Q631 648 594 627Q556 606 542 574Q528 541 534 506ZM3 636Q0 636 0 630Q0 624 3 624Q30 624 44 619Q58 614 65 599Q72 584 77 555L158 92Q166 49 156 36Q147 23 109 23Q107 23 107 17Q107 11 109 11H502Q506 11 507 13Q509 15 508 20Q505 39 501 65Q497 91 494 115Q490 139 487 154Q487 155 486 156Q484 158 480 156Q475 155 475 153Q471 97 436 64Q401 32 346 32H328Q300 32 286 36Q273 41 268 54Q262 67 257 93L221 297H334Q379 297 404 280Q429 262 438 221Q439 216 445 216Q448 217 450 219Q450 220 450 222Q445 254 441 272Q437 291 433 311Q429 336 426 360Q422 385 417 414Q416 418 410 418Q406 417 405 415Q405 414 405 413Q413 369 392 347Q370 325 327 325H216L176 551Q169 591 178 603Q187 615 224 615H250Q309 615 364 578Q420 540 457 477Q459 474 464 476Q468 477 468 478Q469 478 468 479Q459 508 450 548Q441 587 434 621Q431 636 418 636ZM1435 648Q1346 648 1290 618Q1234 589 1206 541Q1178 493 1172 436Q1165 379 1175 323Q1189 246 1226 186Q1262 126 1314 84Q1366 43 1427 22Q1488 0 1551 0Q1592 0 1635 8Q1677 17 1700 29Q1707 33 1708 37Q1709 41 1708 52L1692 186Q1692 189 1687 189Q1682 189 1681 186Q1664 112 1620 70Q1575 27 1510 27Q1453 27 1407 58Q1360 90 1330 148Q1299 207 1287 290Q1277 358 1283 419Q1289 480 1309 527Q1329 574 1363 601Q1396 628 1441 628Q1491 628 1543 591Q1595 554 1653 476Q1656 472 1661 474Q1665 477 1664 479L1637 594Q1634 606 1631 610Q1628 615 1619 617Q1569 634 1522 641Q1474 648 1435 648ZM704 341Q671 365 648 393Q622 425 614 466Q607 505 622 539Q637 573 671 593Q705 613 754 613Q798 613 836 596Q864 583 887 564Q877 554 866 544Q827 507 789 464Q751 420 722 372Q712 357 704 341ZM767 283Q779 274 791 265Q828 237 856 204Q882 170 890 128Q898 85 880 61Q862 38 826 38Q792 38 772 59Q751 79 743 122Q734 173 747 226Q755 254 767 283Z"/>'
              '<path fill="#3f9440" d="M1739 571C1749 533 1763 494 1781 454C1823 358 1875 268 1947 182C1911 294 1867 396 1817 488C1811 499 1805 511 1799 522L1809 504C1849 454 1895 416 1961 388C1921 444 1871 494 1795 530C1786 546 1777 563 1768 579L1739 571ZM1725 650C1728 627 1732 604 1737 582L1763 589C1750 610 1738 630 1725 650Z"/></svg>'
              'E&amp;C Note · page '
              '<span class="pageNumber"></span> of <span class="totalPages"></span></div>')
    with _LOCK:
        return cdp.pdf(cdp.find_browser(), build_html(note, accent, logins, layouts, key), footer)
