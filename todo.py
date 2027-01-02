"""To-do lists in ordinary text: "[ ] buy ink" is open, "[x] buy ink" is done. Also "# " headings, "1. " lists and "---" lines."""
import re
from difflib import SequenceMatcher

LINE = re.compile(r"(\s*(?:[-•*]\s+)?\[)([ xX])(\](?:\s+(.*)|\s*))")
HEADING = re.compile(r"(#{1,3})\s+(\S.*)")
NUMBER = re.compile(r"(\d{1,3})[.)]\s+(.*)")
RULE = re.compile(r"-{3,}")


def read(text):
    """[(words, done)], in order."""
    found = [LINE.fullmatch(line) for line in text.split("\n")]
    return [((m.group(4) or "").strip(), m.group(2) != " ") for m in found if m]


def waiting(text):
    return [words for words, done in read(text) if words and not done]


def tick(text, words):
    """The first open one with these words is done. None if it is not there any more."""
    lines = text.split("\n")
    for i, line in enumerate(lines):
        m = LINE.fullmatch(line)
        if m and m.group(2) == " " and (m.group(4) or "").strip() == words:
            lines[i] = f"{m.group(1)}x{m.group(3)}"
            return "\n".join(lines)
    return None


def settle(body, draft):
    """The AI wrote the note: every to-do of the draft must still be there, done or not as you left it."""
    wanted = [x for x in read(draft) if x[0]]
    if not wanted:
        return body
    lines, used, lost = body.split("\n"), set(), []
    places = []  # where a to-do can be: a line with a box, or a bullet the AI made of it
    for i, line in enumerate(lines):
        m = LINE.fullmatch(line) or re.fullmatch(r"(\s*[-•*]\s+)()()(.*)", line)
        if m:
            places.append((i, (m.group(4) or "").strip()))
    boxes = [i for i, _ in places if LINE.fullmatch(lines[i])]
    same_order = len(boxes) == len(wanted)  # nothing added or lost: another language or spelling does not matter
    for n, (words, done) in enumerate(wanted):
        likely = sorted(((SequenceMatcher(None, words.casefold(), text.casefold()).ratio(), -i) for i, text in places if i not in used), reverse=True)
        if likely and likely[0][0] >= 0.6:
            at = -likely[0][1]
        elif same_order and boxes[n] not in used:
            at = boxes[n]
        else:
            lost.append(f"[{'x' if done else ' '}] {words}")
            continue
        used.add(at)
        text = dict(places)[at]
        lines[at] = f"[{'x' if done else ' '}] {text}"
    return "\n".join(lines).rstrip() + ("\n\nTo-do\n" + "\n".join(lost) if lost else "")
