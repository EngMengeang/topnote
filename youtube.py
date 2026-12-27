"""Finds YouTube videos for the YouTube tab, with the Google login TopNote already has. The bar plays them itself."""
import json
import re
import time
from concurrent.futures import ThreadPoolExecutor
from itertools import zip_longest
from urllib.parse import quote_plus

import chrome_engine

HOME = "https://www.youtube.com"
LOGIN = "https://accounts.google.com/ServiceLogin?service=youtube&hl=en&continue=https%3A%2F%2Fwww.youtube.com%2Fsignin%3Faction_handle_signin%3Dtrue%26next%3D%252F"


def text_of(value):
    if not isinstance(value, dict):
        return ""
    return value.get("simpleText") or value.get("content") or "".join(r.get("text", "") for r in value.get("runs") or [])


def read_list(html):
    """The videos and playlists on a YouTube page: [{"id", "title", "by", "length", "list"}]."""
    match = re.search(r"ytInitialData\s*=\s*(?=\{)", html)
    if not match:
        return []
    found, seen = [], set()

    def add(key, title, by="", length="", is_list=False):
        if key and title and key not in seen and not (is_list and key.startswith("RD")):  # RD: an endless mix, it has no page
            seen.add(key)
            found.append({"id": key, "title": title, "by": by, "length": length, "list": is_list})

    def walk(node):
        if isinstance(node, list):
            for item in node:
                walk(item)
        elif isinstance(node, dict):
            for name, item in node.items():
                if name in ("videoRenderer", "playlistVideoRenderer", "playlistPanelVideoRenderer") and isinstance(item, dict):
                    length = text_of(item.get("lengthText"))
                    if length:  # without it, it is a live stream or was removed
                        add(item.get("videoId"), text_of(item.get("title")), text_of(item.get("shortBylineText") or item.get("ownerText")), length)
                elif name == "lockupViewModel" and isinstance(item, dict):
                    kind, about = item.get("contentType", ""), (item.get("metadata") or {}).get("lockupMetadataViewModel") or {}
                    if kind.endswith(("_VIDEO", "_PLAYLIST", "_ALBUM")):
                        length = re.search(r'"text": "(\d+(?::\d\d)+)"', json.dumps(item.get("contentImage")))
                        rows = re.search(r'"metadataParts": \[\{"text": \{"content": "((?:[^"\\]|\\.)*)"', json.dumps(about, ensure_ascii=False))
                        is_list = not kind.endswith("_VIDEO")
                        add(item.get("contentId"), text_of(about.get("title")), json.loads(f'"{rows.group(1)}"') if rows and not is_list else "",
                            length.group(1) if length else "", is_list)
                else:
                    walk(item)

    walk(json.JSONDecoder().raw_decode(html, match.end())[0])
    return found


FRESH = 300  # seconds a list is remembered
_known = {}


def account():
    return chrome_engine.SIGNED_IN.exists()


def fetch(path, own=False, secret=False):
    """What is on a YouTube page. own: it is about you, so it needs the login.
    secret: asked without the login, so it is not in your YouTube history."""
    if path in _known and time.monotonic() - _known[path][0] < FRESH:
        return _known[path][1]
    load = f"path => fetch(path, {{credentials: '{'omit' if secret else 'include'}'}}).then(r => r.text())"
    with chrome_engine.chrome_page() as page:
        page.goto(HOME + "/robots.txt")  # a light page on YouTube, to ask from
        html = page.evaluate(load, path)
        if own and not re.search(r'"LOGGED_IN":\s*true', html):  # Google knows you, YouTube not yet
            page.goto(LOGIN)
            page.goto(HOME + "/robots.txt")
            html = page.evaluate(load, path)
    items = read_list(html)[:100]
    if items:
        if len(_known) > 30:
            _known.clear()
        _known[path] = (time.monotonic(), items)
    return items


def is_song(item):
    """A song, not a podcast or an hour of anything."""
    parts = [int(x) for x in item["length"].split(":") if x.isdigit()]
    return not item["list"] and len(parts) == 2 and 60 <= parts[0] * 60 + parts[1] <= 720


def songs():
    """The mix of songs YouTube makes for you. Without a login, songs many people like."""
    mix = [x for x in fetch("/watch?list=RDMM", own=True) if is_song(x)] if account() else []
    return mix or [x for x in fetch("/results?search_query=popular+songs+official+music+video") if is_song(x)]


def for_words(searches):
    """The best videos of a few searches, in turns."""
    with ThreadPoolExecutor(3) as pool:
        lists = list(pool.map(lambda words: [x for x in fetch("/results?search_query=" + quote_plus(words), secret=True) if not x["list"]][:8], searches[:3]))
    turns = [x for row in zip_longest(*lists) for x in row if x]
    return list({x["id"]: x for x in turns}.values())[:18]


def request(wanted):
    """One request from the bar: songs, search, liked, lists or list. Without one, only whether you are logged in."""
    do, items = wanted.get("do"), []
    try:
        if do == "songs":
            items = songs()
        elif do == "search":
            items = fetch("/results?search_query=" + quote_plus(str(wanted.get("words", ""))[:200]))
        elif do == "liked":
            items = [x for x in fetch("/playlist?list=LL", own=True) if not x["list"]]
        elif do == "lists":
            items = [x for x in fetch("/feed/playlists", own=True) if x["list"]]
        elif do == "list":
            items = [x for x in fetch("/playlist?list=" + re.sub(r"[^\w-]", "", str(wanted.get("id", ""))), own=account()) if not x["list"]]
    except chrome_engine.SignIn as e:
        return {"account": False, "items": [], "problem": f"{e}.", "login": True}
    except Exception as e:
        print(f"YouTube: {type(e).__name__}")
        return {"account": account(), "items": [], "problem": "YouTube did not answer. Try again."}
    return {"account": account(), "items": items}
