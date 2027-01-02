"""Find passwords and keys on this Mac, before any text is saved or sent to Gemini."""
import re

# After ":" or "=" the whole rest of the line is removed, so multi-word passwords cannot leak.
_LABELLED = re.compile(
    r"(?i)((?<![a-z])(?:password|passwd|passcode|passphrase|pass|pwd|pin|pin[ _-]?code|otp|2fa|cvv|cvc|secret|secret[ _-]?key|private[ _-]?key|access[ _-]?key|recovery[ _-]?(?:code|key|phrase)s?|seed[ _-]?phrase|token|api[ _-]?key)(?![a-z])"
    r"|ពាក្យសម្ងាត់|លេខសម្ងាត់|លេខកូដសម្ងាត់)"
    r"([ \t]*[:=：][ \t]*\n?[ \t]*)([^\n]+)"
)
# "password is Abc123" / "password Abc@123": only a value with a digit or symbol counts.
_SPOKEN = re.compile(
    r"(?i)((?<![a-z])(?:password|passwd|passcode|pwd|pin|otp)(?![a-z])|ពាក្យសម្ងាត់|លេខសម្ងាត់)"
    r"([ \t]+(?:is[ \t]+|គឺ[ \t]*)?)((?=\S*[0-9@#$%^&*!_])\S{3,})"
)
_KEYS = re.compile(
    r"\b(?:sk-[A-Za-z0-9_-]{16,}|AIza[A-Za-z0-9_-]{30,}|AQ\.[A-Za-z0-9_-]{30,}"
    r"|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|AKIA[A-Z0-9]{16}"
    r"|xox[abeprs]-[A-Za-z0-9-]{10,}|(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{16,}|glpat-[A-Za-z0-9_-]{20,}|npm_[A-Za-z0-9]{30,}|hf_[A-Za-z0-9]{30,}|GOCSPX-[A-Za-z0-9_-]{20,}"
    r"|eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}|\d{8,10}:[A-Za-z0-9_-]{35})"
)
_BLOCK = re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY[A-Z ]*-----.*?(?:-----END [A-Z ]*PRIVATE KEY[A-Z ]*-----|\Z)", re.S)
_URL_LOGIN = re.compile(r"(?<=://)[^/\s:@]+:[^/\s@]+(?=@)")
_CARD = re.compile(r"\b\d(?:[ -]?\d){12,18}\b")


def _is_card(digits):
    total = 0
    for i, ch in enumerate(reversed(digits)):
        n = int(ch) * (2 if i % 2 else 1)
        total += n - 9 if n > 9 else n
    return total % 10 == 0


def redact(text, mark):
    """Replace every secret with mark(). Returns (clean_text, how_many)."""
    count = 0

    def hide():
        nonlocal count
        count += 1
        return mark()

    def card(match):
        digits = re.sub(r"\D", "", match.group())
        return hide() if _is_card(digits) else match.group()

    text = _BLOCK.sub(lambda m: hide(), text)
    text = _LABELLED.sub(lambda m: m.group(1) + m.group(2) + hide(), text)
    text = _SPOKEN.sub(lambda m: m.group(1) + m.group(2) + hide(), text)
    text = _KEYS.sub(lambda m: hide(), text)
    text = _URL_LOGIN.sub(lambda m: hide(), text)
    text = _CARD.sub(card, text)
    return text, count
