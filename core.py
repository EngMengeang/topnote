"""What happens to each line typed in the bar."""
import hashlib
import os
import re
import subprocess
import sys
import threading
from datetime import datetime
from pathlib import Path

import chat
import chrome_engine
import youtube
import gemini
import login
import move
import net
import ontop
import notes as library
import pdf
import pen
import picker
import pipeline
import rename
import secrets_guard
import startup
import todo
from settings import Settings, VERSION
from storage import Store, safe_name

MARKER = re.compile(r"\[PASSNOTE:(\d+)\]")
ACCOUNT_MARKER = re.compile(r"\[ACCOUNT:(\d+)\]")
# Everything after /account, up to the next one, is secret.
ACCOUNT = re.compile(r"(?<!\S)/account(?![\w])", re.I)

HELP = """Type your notes as they come, in Khmer or English. Messy is fine.

/end - organize everything into one note
/show - see your draft
/cancel - throw the draft away
/account Name: email password - a login; the AI never sees it
/private Folder: text - save exactly as typed, without AI
/pdf words - make a PDF
/find words - search your notes
/folders - list your folders
/pipeline what to draw - a drawing, made by the AI if you say what
/draw - write or draw by hand, also from your phone or iPad"""


class Reply:
    def __init__(self):
        self.lines, self.choices = [], []

    def say(self, text):
        self.lines.append(text)

    def data(self, **more):
        return {"message": "\n\n".join(self.lines), "choices": self.choices, **more}


class App:
    def __init__(self, store, env, settings=None):
        self.store, self.env = store, env
        self.settings = settings or Settings()
        self.lock = threading.Lock()  # one command at a time
        self.into = self.title = ""
        self.redrawn = False  # the drawings belong to other notes now
        self.pens = pen.Pens(lambda: self.store.root / "Pen")
        self.searches = {}  # note text: what to search for
        self.ai = threading.Lock()  # one question to the AI at a time
        self.stopping = threading.Event()  # you pressed Stop
        self.notice = ""  # shown by the bar while it waits, e.g. for the robot check
        self.chat_notice = ""

    # -- entry points ----------------------------------------------------
    def request(self, data):
        """One request from the bar: {"text": ...}, {"action": ...} or {"poll": true}."""
        if data.get("poll"):
            return {"notice": self.notice or self.chat_notice}
        if data.get("stop"):  # while a note is being organized
            self.stopping.set()
            return {}
        if "login" in data:
            return login.request(data["login"])
        if "youtube" in data:
            if data["youtube"].get("do") == "note":
                return self.suggest(str(data["youtube"].get("note", "")))
            return youtube.request(data["youtube"])
        if "pen" in data:  # a line written by hand; not under the lock, so writing never waits
            return self.pens.request(data["pen"])
        if "parts" in data:  # the window asks what is text and what is a drawing
            return {"parts": pipeline.parts(str(data["parts"])[:400_000], {} if data.get("neat") else self.store.read_drawings(), str(data.get("open") or ""))}
        if data.get("choose") == "folder":  # not under the lock: it waits for you
            return picker.choose(self.store.root)
        if data.get("show") == "folder":
            self.launch(self.store.root)
            return {}
        if "file" in data:
            return {"opened": self.open_file(str(data["file"]))}
        if "ask" in data:  # not under the lock: you can keep writing and saving while it thinks
            return self.chat(data["ask"])
        if "visualize" in data:
            return self.visualize(data["visualize"])
        with self.lock:
            self.notice = ""
            self.into = str(data.get("into") or "")  # the folder you picked for this note, or none
            self.title = str(data.get("title") or "")  # the name you gave it, or none
            reply = Reply()
            opened = {}  # a saved note to show in the editor
            if "note" in data:
                opened = self.edit(reply, str(data["note"]), str(data.get("body", "")), bool(data.get("done")))
            elif "page" in data:
                self.set_page(reply, str(data["page"]))
            elif "search" in data:
                opened = {"found": [self.note_key(n["id"]) for n in self.matching(str(data["search"]))]}
            elif "rename" in data:
                opened = self.rename(reply, data["rename"])
            elif "delete_folder" in data:
                opened = self.delete_folder(reply, str(data["delete_folder"]))
            elif "delete" in data:
                opened = self.delete(reply, str(data["delete"]))
            elif "star" in data:
                note, stars = self.find_note(str(data["star"])), self.store.read_stars()
                if note:
                    rest = [x for x in stars if x != note["id"]]
                    self.store.write_stars(rest + [note["id"]] if data.get("on") else rest)
            elif "tick" in data:
                opened = self.tick(reply, str(data["tick"].get("key") or ""), str(data["tick"].get("text", "")))
            elif "keep" in data:
                self.keep(reply, data["keep"])
            elif "drawing" in data:
                layout = pipeline.clean_layout(data["drawing"], data.get("layout"))
                if layout or data.get("layout") is None:
                    self.store.write_drawing(str(data["drawing"]), layout, str(data.get("old") or ""))
            elif "sketch" in data:  # the same, from the window
                text, code, layout = pipeline.changed(data["sketch"], str(data.get("open") or ""))
                self.store.write_drawing(code, layout, str(data.get("old") or ""))
                opened = {"sketch": pipeline.shape(text.split("\n"), self.store.read_drawings(), str(data.get("open") or ""))}
            elif "removed" in data:  # a drawing you deleted, so you can bring it back
                text = secrets_guard.redact(str(data["removed"].get("text", ""))[:20000], lambda: "[password hidden]")[0]
                if text.strip():
                    names = pipeline.read(text.split("\n"))[0]
                    self.store.write_removed(text, pipeline.clean_layout(pipeline.key(names), data["removed"].get("layout")))
            elif "settings" in data:
                opened = self.change_settings(data["settings"])
            elif "folder" in data:
                opened = self.change_folder(reply, str(data["folder"]), bool(data.get("move")))
            elif data.get("action"):
                opened = self.action(reply, str(data["action"])) or {}
            elif str(data.get("text", "")).strip():
                self.handle(reply, str(data["text"]).strip())
            if data.get("drawings") or self.redrawn:
                self.redrawn = False
                opened = {**opened, "drawings": self.store.read_drawings(), "removed": self.store.read_removed()}
            stamp = r"(?m)^\[\d{4}-\d\d-\d\d \d\d:\d\d\]\n"
            text = self.store.read_draft()
            stars = set(self.store.read_stars())
            saved = library.load_notes(self.store.root)
            todos = [{"key": key, "text": words[:300], "note": name} for key, name, body in
                     [("", "Rough note", todo.waiting(self.shown(text))), *((self.note_key(n["id"]), n["title"], n["todos"]) for n in saved)] for words in body]
            listed = [{"key": self.note_key(n["id"]), "title": n["title"], "topic": n["topic"],
                       "date": f"{n['when']:%d %b}", "when": f"{n['when']:%Y-%m-%dT%H:%M:%S}",
                       "color": library.color(n["topic"]), "star": "yes" if n["id"] in stars else "",
                       "pdf": "yes" if n["pdfs"] and self.pdf_versions(self.store.notes / n["id"], n["pdfs"]) else ""} for n in saved]
            return reply.data(todos=todos[:300], draft=len(re.findall(stamp, text)), page=self.page(text, stamp), notes=listed, **opened)

    # -- chat ------------------------------------------------------------
    def chat(self, wanted):
        """Answer a question, with the notes that fit it. Passwords and private notes are never sent."""
        question = chat.safe(str(wanted.get("question", "")))[:2000]
        if not question:
            return {"failed": "Write a question first."}
        if not self.ai.acquire(blocking=False):
            return {"question": question, "failed": "The AI is still busy. Ask again in a moment."}
        try:
            history = [(str(q), str(a)) for q, a in wanted.get("history") or []]
            chosen, titles, open_id = [], [], ""
            if wanted.get("notes", True):
                with self.lock:
                    notes = library.load_notes(self.store.root)
                open_id = next((n["id"] for n in notes if self.note_key(n["id"]) == wanted.get("open")), "")
                chosen = chat.pick(" ".join([q for q, _ in history[-1:]] + [question]), notes, open_id)
                titles = [f"{chat.safe(n['title'])} ({n['when']:%d %b %Y})" for n in notes if not n["private"]][:40]
            prompt = chat.build(question, chosen, titles, history, open_id)
            if self.env.get("GEMINI_API_KEY"):
                said = gemini.answer(prompt, self.env["GEMINI_API_KEY"], self.env.get("GEMINI_MODEL") or "gemini-3.8-flash")
            else:
                said = chrome_engine.answer([prompt, chat.build(question, chosen, [], [], open_id), prompt], lambda text: setattr(self, "chat_notice", text))
        except net.NetError as e:
            return {"question": question, "failed": f"The AI did not answer. {e}."}
        finally:
            self.chat_notice = ""
            self.ai.release()
        numbers = {int(n) for n in said.get("notes") or [] if str(n).isdigit()}
        return {"question": question, "answer": chat.tidy(said["body"]),
                "sources": [{"key": self.note_key(n["id"]), "title": n["title"]} for i, (n, _) in enumerate(chosen, 1) if i in numbers]}

    def visualize(self, wanted):
        """A drawing from your words, or a better version of the one you have. Only these two are sent, without passwords."""
        want, now = chat.safe(str(wanted.get("want", "")))[:2000], str(wanted.get("now", ""))[:6000].strip()
        if not want and not now:
            return {"failed": "Write what to draw first."}
        if chat.safe(now) != now:
            return {"failed": "There is a login in this drawing, so I don't send it to the AI."}
        key = str(wanted.get("open", ""))
        if key:
            with self.lock:
                private = any(n["private"] and self.note_key(n["id"]) == key for n in library.load_notes(self.store.root))
            if private:
                return {"failed": "This note is private, so I don't send it to the AI."}
        if not self.ai.acquire(blocking=False):
            return {"failed": "The AI is still busy. Try again in a moment."}
        try:
            prompt = chat.draw_prompt(want, now)
            if self.env.get("GEMINI_API_KEY"):
                said = gemini.answer(prompt, self.env["GEMINI_API_KEY"], self.env.get("GEMINI_MODEL") or "gemini-3.8-flash")
            else:
                first, second = chat.draw_prompts(want, now)
                # for a new drawing, also as a note to organize, which Google answers best
                note = [lambda nonce: chrome_engine.build_prompt(f"A process, with all its steps in the Flow section: {want}", [], nonce)] if not now else []
                said = chrome_engine.answer([first, *note, second], lambda text: setattr(self, "chat_notice", text))
        except net.NetError as e:
            return {"failed": f"The AI did not answer. {e}."}
        finally:
            self.chat_notice = ""
            self.ai.release()
        text = pipeline.from_ai(said["body"])
        return {"text": text} if text else {"failed": "The AI gave no drawing. Try other words."}

    def suggest(self, key):
        """Videos about one note, or about the rough one. Passwords and private notes are never sent."""
        def sorry(text):
            return {"account": youtube.account(), "items": [], "problem": text}

        with self.lock:
            if key:
                note = next((n for n in library.load_notes(self.store.root) if self.note_key(n["id"]) == key), None)
            else:
                lines = [x for x in self.store.read_draft().splitlines() if x.strip() and not re.match(r"\[\d{4}-\d\d-\d\d", x)]
                note = {"title": "", "body": "\n".join(lines), "private": False}
        if not note:
            return sorry("I can't find that note.")
        if note["private"]:
            return sorry("This note is private, so I don't send it to Google.")
        title, body = (re.sub(r"\[(?:hidden|login kept on this Mac|password hidden|account saved)\]", "", chat.safe(x)).strip() for x in (note["title"], note["body"]))
        if len(title + body) < 12:
            return sorry("Write a little more first.")
        text = f"{title}\n{body[:2500]}".strip()
        if text not in self.searches:
            if len(self.searches) > 50:
                self.searches.clear()
            found = self.search_words(text)
            if not found:
                return sorry("The AI is busy. Try again in a moment.")
            self.searches[text] = found
        try:
            return {"account": youtube.account(), "items": youtube.for_words(self.searches[text])}
        except Exception as e:
            print(f"YouTube: {type(e).__name__}")
            return sorry("YouTube did not answer. Try again.")

    def search_words(self, text):
        if not self.ai.acquire(blocking=False):
            return []
        try:
            prompt = f"{chat.SEARCHES}\n\nNote:\n{text}"
            if self.env.get("GEMINI_API_KEY"):
                said = gemini.answer(prompt, self.env["GEMINI_API_KEY"], self.env.get("GEMINI_MODEL") or "gemini-3.8-flash")
            else:
                said = chrome_engine.answer([prompt, prompt], limit=30)
            return chat.searches(said["body"])
        except net.NetError:
            return []
        finally:
            self.ai.release()

    def keep(self, reply, wanted):
        """Save an answer from the chat as a note, next to the note it came from."""
        source = self.find_note(str(wanted.get("source", "")))
        hide = lambda text: secrets_guard.redact(text, lambda: "[password hidden]")[0]
        title = hide(" ".join(str(wanted.get("question", "")).split()[:9]))
        body = hide(ACCOUNT_MARKER.sub("", MARKER.sub("", str(wanted.get("answer", "")))))
        topic, name = self.store.new_folder(source["topic"] if source else "Chat", title)
        self.saved(reply, self.store.save_note(topic, name, title, body), [])

    def open_file(self, path):
        """Open a PDF or password file in its own program. Only files TopNote made."""
        file = Path(path).resolve()
        if not file.is_relative_to(self.store.root.resolve()) or not file.is_file() or not (file.suffix == ".pdf" or file.name.endswith("_pass.txt")):
            return False
        self.launch(file)
        return True

    def launch(self, file):
        if os.name == "nt":
            os.startfile(file)
        else:
            subprocess.Popen(["open" if sys.platform == "darwin" else "xdg-open", str(file)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    # -- settings --------------------------------------------------------
    def change_settings(self, wanted):
        if isinstance(wanted.get("pdf_logins"), bool):
            self.settings.set("pdf_logins", wanted["pdf_logins"])
        if isinstance(wanted.get("on_top"), bool):
            self.settings.set("on_top", wanted["on_top"])
        if "on_top" in wanted or (wanted.get("start") and self.settings["on_top"]):
            ontop.put(self.settings["on_top"])
        login.over = ontop.can and self.settings["on_top"]
        if isinstance(wanted.get("startup"), bool):
            startup.put(wanted["startup"])
        return {"settings": {"version": VERSION, "folder": str(self.store.root), "pdf_logins": self.settings["pdf_logins"], "on_top": self.settings["on_top"] if ontop.can else None, "startup": startup.on()}}

    def change_folder(self, reply, chosen, sure):
        """First say where the notes would go; move them when the user is sure."""
        try:
            target = move.plan(self.store.root, chosen)
            if not sure:
                return {"target": str(target), "online": move.online(target)}
            clean = move.move(self.store.root, target, lambda: self.settings.set("folder", str(target)))
        except move.MoveError as e:
            reply.say(str(e))
            return {}
        old, self.store = self.store.root, Store(target)
        reply.say("" if clean else f"Everything was copied, but some old files are still in {move.shown(old)}.")
        return {"moved": str(target), **self.change_settings({})}

    def shown(self, text):
        return ACCOUNT_MARKER.sub("[account saved]", MARKER.sub("[password hidden]", text))

    def page(self, draft, stamp):
        """The draft as the bar shows it: your lines only, secrets masked."""
        return "\n".join(part.strip() for part in re.split(stamp, self.shown(draft)) if part.strip())

    def set_page(self, reply, text):
        """The bar's page is the draft: lines can be written, changed and removed."""
        draft = self.store.read_draft()
        parts = re.split(r"(?m)^(\[\d{4}-\d\d-\d\d \d\d:\d\d\])\n", draft)
        known = {}  # a line as shown -> [(time stamp, line as stored)]
        for stamp, block in zip(parts[1::2], parts[2::2]):
            for line in filter(None, map(str.strip, block.split("\n"))):
                known.setdefault(self.shown(line), []).append((stamp, line))
        counter = iter(range(max(map(int, MARKER.findall(draft)), default=0) + 1, 10 ** 6))
        now = f"[{datetime.now():%Y-%m-%d %H:%M}]"
        blocks = []
        for line in filter(None, map(str.strip, text.split("\n"))):
            if known.get(line):  # not changed: keep its time and its password markers
                blocks.append(known[line].pop(0))
                continue
            found = ACCOUNT.search(line)
            if found:
                before = line[:found.start()].strip()
                markers = self.pend(reply, line[found.end():])
                line = f"{self.clean(reply, before, counter)} {markers}".strip()
            elif line.startswith("/"):
                continue  # commands are not part of a note
            else:
                line = self.clean(reply, line, counter)
            blocks.append((now, line))
        self.store.write_draft(blocks)

    def handle(self, reply, text):
        found = ACCOUNT.search(text)
        if found:
            self.account(reply, text[:found.start()].strip(), text[found.end():])
            return
        parts = text.split(maxsplit=1)
        command, rest = parts[0].lower(), parts[1] if len(parts) > 1 else ""
        if command == "/help":
            reply.say(HELP)
        elif command == "/end":
            self.finish(reply)
        elif command == "/show":
            shown = ACCOUNT_MARKER.sub("[account saved]", MARKER.sub("[password hidden]", self.store.read_draft()))
            reply.say(shown or "Your draft is empty.")
        elif command == "/cancel":
            written = pen.MARK.findall(self.store.read_draft())
            kept = self.store.pending() and self.store.file_pending(*self.store.new_folder("Unsorted", "cancelled"))
            self.store.clear_draft()
            self.store.move_drawings({"": None})
            self.store.removed.unlink(missing_ok=True)
            self.redrawn = True
            self.pens.drop(written, self.all_text())
            reply.say("Draft deleted." + (" Your accounts are kept in unsorted_pass." if kept else ""))
        elif command == "/private":
            self.private(reply, rest)
        elif command == "/pdf":
            notes = self.matching(rest)
            if notes:
                self.make_pdf(reply, notes[0])
            else:
                reply.say("No note found.")
        elif command == "/folders":
            reply.say("\n".join(self.store.topics()) or "No folders yet.")
        elif command == "/find":
            if rest.strip():
                self.choose(reply, rest, "open", "Found:")
            else:
                reply.say("Write it like this: /find budget")
        elif text.startswith("/"):
            reply.say("I don't know that command.\n\n" + HELP)
        else:
            self.store.add_to_draft(self.clean(reply, text))
            reply.say("Noted. Type /end when you're finished.")

    def rename(self, reply, wanted):
        """A new name for a note or a folder. "keys" says which notes have a new key because of it."""
        try:
            if "folder" in wanted:
                old = str(wanted["folder"])
                ids = [n["id"] for n in library.load_notes(self.store.root) if n["topic"] == old]
                name = rename.rename_folder(self.store, old, wanted.get("name"))
                keys = {self.note_key(x): self.note_key(name + x[len(old):]) for x in ids}
                self.redrawn = self.store.move_drawings(keys)
                self.store.move_stars({x: name + x[len(old):] for x in ids})
                return {"name": name, "keys": keys}
            note = self.find_note(str(wanted.get("note", "")))
            if not note:
                raise rename.RenameError("I can't find that note any more.")
            new = rename.rename_note(self.store, note, wanted.get("name"))
            keys = {self.note_key(note["id"]): self.note_key(new)}
            self.redrawn = self.store.move_drawings(keys)
            self.store.move_stars({note["id"]: new})
            return {"name": new.split("/")[1], "keys": keys}
        except rename.RenameError as e:
            reply.say(str(e))
            return {}

    def tick(self, reply, key, words):
        """A to-do in the list at the side is done. An empty key is the rough note."""
        note = self.find_note(key) if key else None
        path = self.store.notes / note["id"] if note else self.store.draft
        old = path.read_text(encoding="utf-8") if (note or not key) and path.exists() else ""
        head, body = library.split(old) if note else ("", old)  # never the title
        new = next((x for x in (todo.tick(body, w) for w in dict.fromkeys(w for w in todo.waiting(body) if self.shown(w)[:300] == words)) if x), None)
        if new is None:
            reply.say("That to-do is not there any more.")
            return {}
        temporary = path.with_name(path.name + ".saving")
        temporary.write_text(f"{head}{library.DIVIDER}{new}" if head else new, encoding="utf-8")
        temporary.replace(path)
        return {"ticked": words}

    def delete(self, reply, key):
        """The bar has asked twice before this."""
        note = self.find_note(key)
        if not note:
            reply.say("I can't find that note any more.")
            return {}
        try:
            rename.delete_note(self.store, note)
        except rename.RenameError as e:
            reply.say(str(e))
            return {}
        self.pens.drop(pen.MARK.findall(note["body"]), self.all_text())
        return {"deleted": key}

    def delete_folder(self, reply, topic):
        """The bar has asked twice before this."""
        inside = [n for n in library.load_notes(self.store.root) if n["topic"] == topic]
        keys = [self.note_key(n["id"]) for n in inside]
        try:
            rename.delete_folder(self.store, topic)
        except rename.RenameError as e:
            reply.say(str(e))
            return {}
        self.pens.drop([x for n in inside for x in pen.MARK.findall(n["body"])], self.all_text())
        return {"deleted": keys}

    def tidy(self):
        """Handwriting you took out of your notes more than a week ago goes to the Trash."""
        body = self.all_text()
        if body.strip():
            self.pens.tidy(body)

    def all_text(self):
        return "\n".join([self.store.read_draft(), *(n["body"] for n in library.load_notes(self.store.root))])

    def find_note(self, key):
        return next((n for n in library.load_notes(self.store.root) if self.note_key(n["id"]) == key), None)

    def action(self, reply, action):
        """A click in the bar. Returns the note to show in the editor, if any."""
        kind, _, key = action.partition(":")
        note = self.find_note(key)
        if not note:
            reply.say("I can't find that note any more.")
        elif kind == "pdf":
            self.make_pdf(reply, note)
        elif kind == "open":
            self.note_buttons(reply, note)
            return {"note": {"key": key, "title": note["title"], "body": note["body"]}}

    def note_buttons(self, reply, note):
        reply.choices.append({"label": "Make PDF", "action": f"pdf:{self.note_key(note['id'])}"})
        for file in self.pass_files(note):
            reply.choices.append({"label": f"🔒 Fill in {file.name}", "path": str(file)})

    def edit(self, reply, key, text, done):
        """Save what was typed into a saved note. Passwords never stay in the note."""
        note = self.find_note(key)
        if not note:
            reply.say("I can't find that note any more, so nothing was saved. Copy your text somewhere safe.")
            return {}
        path = self.store.notes / note["id"]
        if not text.strip():
            reply.say("An empty note is not saved. The old text is kept.")
            return {"body": text}
        topic, name = note["topic"], path.stem
        old = {line.strip() for line in note["body"].split("\n")}
        counter = iter(range(1, 10 ** 6))
        lines = []
        for line in text.split("\n"):
            if line.strip() and line.strip() not in old:  # only new or changed lines are checked
                found = ACCOUNT.search(line)
                if found:
                    references = [self.reference(*self.store.add_account(topic, name, label, content))
                                  for label, content in self.account_parts(line[found.end():])]
                    before = self.clean(reply, line[:found.start()].strip(), counter)
                    line = f"{before} {'; '.join(references)}".strip()
                    reply.say("Account saved in this note's password file.")
                else:
                    line = self.clean(reply, line, counter)
                line = MARKER.sub(lambda m: self.reference(*self.store.add_account(topic, name)), line)
            lines.append(line)
        body = "\n".join(lines)
        if body.strip() != note["body"]:
            head, _ = library.split(path.read_text(encoding="utf-8"))
            whole = f"{head}{library.DIVIDER}\n\n{body.strip()}\n" if head else f"{body.strip()}\n"
            temporary = path.with_name(path.name + ".saving")
            temporary.write_text(whole, encoding="utf-8")
            temporary.replace(path)  # the note is never left half written
            reply.say("Saved.")
        versions = self.pdf_versions(path)
        if done and versions and self.outdated(versions[max(versions)], note):
            self.make_pdf(reply, self.find_note(key))  # it had a PDF, so make the next version
        else:
            self.note_buttons(reply, note)
        return {"body": body}

    # -- notes -----------------------------------------------------------
    def note_key(self, note_id):
        return hashlib.sha1(note_id.encode("utf-8")).hexdigest()[:16]

    def matching(self, words):
        words = words.casefold().split()
        return [n for n in library.load_notes(self.store.root)
                if all(w in f"{n['topic']} {n['title']} {n['body']}".casefold() for w in words)]

    def choose(self, reply, words, kind, question):
        notes = self.matching(words)[:6]
        reply.say(question if notes else "No note found.")
        reply.choices += [{"label": f"{n['title'][:40]} · {n['when']:%d %b}",
                           "action": f"{kind}:{self.note_key(n['id'])}"} for n in notes]

    def pdf_versions(self, path, files=None):
        """{number: file} for "Title v1.pdf", "Title v2.pdf", ..."""
        pattern = re.compile(re.escape(path.stem) + r" v(\d+)\.pdf")
        return {int(m.group(1)): f for f in (path.parent.iterdir() if files is None else files) if (m := pattern.fullmatch(f.name))}

    def pass_files(self, note):
        path = self.store.notes / note["id"]
        return sorted((self.store.passnotes / note["topic"] / path.stem).glob("*_pass.txt"))

    def logins(self, note):
        """[(name, text)] from this note's own passnote. For its PDF only, never for the AI."""
        found = []
        if not self.settings["pdf_logins"]:
            return found
        for file in self.pass_files(note):
            parts = re.split(r"(?m)^(Account \d+.*)$", file.read_text(encoding="utf-8", errors="replace"))
            found += [(name.strip(), text.strip()) for name, text in zip(parts[1::2], parts[2::2])]
        return found

    def pdf_mark(self, note):
        """A last line nobody sees in the PDF: whether it shows logins, or which folder it says they are in."""
        if not self.pass_files(note):
            return b""
        where = hashlib.sha1(str(self.store.passnotes).encode("utf-8")).hexdigest()[:12]
        return f"\n%telenote {'logins' if self.settings['pdf_logins'] else 'no-logins ' + where}\n".encode("ascii")

    def drawing_mark(self, note):
        """The same for where the boxes of its pipelines are. Nothing if you never moved one."""
        mine = pipeline.used(note["body"], self.store.read_drawings(), self.note_key(note["id"]))
        return b"\n%telenote-drawing " + hashlib.sha1(repr(mine).encode()).hexdigest()[:12].encode() + b"\n" if mine else b""

    def outdated(self, made, note):
        """The note, its logins or the login setting changed after this PDF was made."""
        changed = max(f.stat().st_mtime for f in [self.store.notes / note["id"], *self.pass_files(note)])
        changed = max(changed, self.pens.changed(note["body"]))
        data, drawn = made.read_bytes(), self.drawing_mark(note)
        if (drawn not in data[-300:]) if drawn else b"%telenote-drawing" in data[-300:]:
            return True
        return made.stat().st_mtime < changed or not data.endswith(self.pdf_mark(note))

    def make_pdf(self, reply, note):
        """A new version each time the note has changed. An old PDF is never overwritten."""
        source = self.store.notes / note["id"]
        versions = self.pdf_versions(source)
        number = max(versions, default=0)
        logins = self.logins(note)
        inside = " (with your logins)" if logins else ""
        if number and not self.outdated(versions[number], note):
            reply.say(f"PDF is up to date: {versions[number].name}{inside}")
            reply.choices.append({"label": "Open the PDF", "path": str(versions[number])})
            return
        try:
            data = pdf.make_pdf(note, library.color(note["topic"]), logins, self.store.read_drawings(), self.note_key(note["id"]), self.pens.svg)
        except Exception as e:
            print(f"PDF failed: {type(e).__name__}: {e}")
            reply.say("I could not make the PDF. Check that Chrome is installed.")
            return
        path = source.with_name(f"{source.stem} v{number + 1}.pdf")
        # it can hold logins, so only this Mac user may read it
        with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as f:
            f.write(data + self.drawing_mark(note) + self.pdf_mark(note))
        reply.say(f"PDF ready: {path.name}{inside}")
        reply.choices.append({"label": "Open the PDF", "path": str(path)})

    # -- passwords -------------------------------------------------------
    def reference(self, path, number):
        return f"see Account {number} in {path.name} (folder {move.shown(path.parent)})"

    def link_passnotes(self, topic, name, note_body, labels):
        """Give each needed login a blank area in this note's passnote."""
        made = {}

        def make(marker):
            key = marker.group(1)
            if key not in made:
                made[key] = self.store.add_account(topic, name)
            return self.reference(*made[key])

        body = MARKER.sub(make, note_body)
        blanks = list(made.values()) + [
            self.store.add_account(topic, name, safe_name(x, "login")[:30]) for x in labels]
        if blanks:
            body += "\n\nPasswords (fill these in on your computer)\n" + "".join(
                f"- {self.reference(*b)}\n" for b in blanks)
        return body, blanks

    def link_accounts(self, topic, name, body, keys=None):
        """File the /account areas with this note and point the note to them."""
        filed = self.store.file_pending(topic, name, keys)
        used = set()

        def point(marker):
            key = marker.group(1)
            used.add(key)
            return self.reference(*filed[key]) if key in filed else "see this note's passnote"

        body = ACCOUNT_MARKER.sub(point, body)
        for key, entry in filed.items():
            if key not in used:
                body += f"\nAccount: {self.reference(*entry)}"
        return body, list(filed.values())

    def account_parts(self, details):
        """(name, login text) for each /account in what was typed after the first one."""
        for part in ACCOUNT.split(details):
            label, content = "", part.strip()
            named = re.match(r"([^\W\d_][\w \-]{0,29}):(?!//)\s*(.*)", content, re.S)
            if named and not secrets_guard.redact(f"{named.group(1)}: x", lambda: "y")[1]:
                label, content = named.group(1), named.group(2)
            elif re.fullmatch(r"[^\W\d_]{1,30}", content):
                label, content = content, ""  # "/account kaggle": a blank area with a name
            yield label, content

    def pend(self, reply, details):
        """Put each /account on hold on this computer. Returns the markers that stand for them."""
        markers = [f"[ACCOUNT:{self.store.add_pending(*part)}]" for part in self.account_parts(details)]
        reply.say(f"{len(markers)} account area(s) saved on your computer. The AI will not see them.")
        return " ".join(markers)

    def account(self, reply, before, details):
        """Each /account makes its own area. None of this text reaches the AI."""
        marker = self.pend(reply, details)
        if before.split()[:1] == ["/private"]:
            self.private(reply, before[len("/private"):].strip() or "Account saved", marker)
            return
        if before and not before.startswith("/"):
            marker = f"{self.clean(reply, before)} {marker}"
        self.store.add_to_draft(marker)
        reply.say("Type /end when you're finished, to file them with the note.")

    def clean(self, reply, text, counter=None):
        """Hide passwords typed as ordinary text."""
        if counter is None:
            numbers = [int(n) for n in MARKER.findall(self.store.read_draft())]
            counter = iter(range(max(numbers, default=0) + 1, 10 ** 6))
        text = ACCOUNT_MARKER.sub("", MARKER.sub("", text))  # markers typed by hand are not ours
        cleaned, found = secrets_guard.redact(text, lambda: f"[PASSNOTE:{next(counter)}]")
        if found:
            reply.say("I spotted a password or key and did not save it. "
                      "Check the note: I may have removed more of that line than needed.")
        return cleaned

    # -- commands --------------------------------------------------------
    def finish(self, reply):
        draft = self.store.read_draft()
        if not draft:
            reply.say("Nothing to organize yet. Type your notes first.")
            return
        written = pen.MARK.findall(draft)
        if written and not re.sub(r"(?m)^\[[\d :-]+\]", "", pen.MARK.sub("", draft)).strip():  # nothing for the AI to read
            return self.file(reply, {"topic": "Handwriting", "title": f"Handwriting {datetime.now():%d %b %Y, %H.%M}", "body": pen.settle("", written)}, draft)
        self.stopping.clear()
        if not self.ai.acquire(timeout=1):
            reply.say("The AI is still answering in Chat, so I kept your draft. Try again in a moment.")
            return
        try:
            if self.env.get("GEMINI_API_KEY"):  # optional; default mode needs no key
                note = gemini.organize(draft, self.store.topics(), self.env["GEMINI_API_KEY"],
                                       self.env.get("GEMINI_MODEL") or "gemini-3.8-flash")
            else:
                note = chrome_engine.organize(draft, self.store.topics(),
                                              lambda text: setattr(self, "notice", text), self.stopping.is_set)
            if self.stopping.is_set():
                raise chrome_engine.Stopped("Stopped")
        except chrome_engine.Stopped:
            reply.say("Stopped. Your text is still here.")
            return
        except chrome_engine.SignIn as e:
            reply.say(f"{e}. Your draft is kept.")
            return
        except net.NetError as e:
            reply.say(f"The AI did not work, so I kept your draft. Type /end to try again.\n\n{e}")
            return
        finally:
            self.ai.release()
        self.file(reply, {**note, "body": pen.settle(todo.settle(str(note["body"]), draft), written)}, draft)

    def file(self, reply, note, draft):
        """The finished note gets its folder, and the draft goes."""
        topic = self.into if self.into in self.store.topics() else self.store.topic_folder(note.get("topic"))
        title = safe_name(secrets_guard.redact(self.title, lambda: "")[0], "") or note.get("title")
        labels = [str(x) for x in note.get("passwords_needed") or []]
        body = str(note["body"])
        lost = [m.group() for m in MARKER.finditer(draft) if m.group() not in body]
        if lost:
            body += "\n\n" + "\n".join(f"Password: {m}" for m in lost)
        lost = [m.group() for m in ACCOUNT_MARKER.finditer(draft) if m.group() not in body]
        if lost:
            body += "\n\n" + "\n".join(f"Account: {m}" for m in lost)
        topic, name = self.store.new_folder(topic, title)
        body, accounts = self.link_accounts(topic, name, body)  # first, so they get the first numbers
        body, blanks = self.link_passnotes(topic, name, body, labels)
        path = self.store.save_note(topic, name, title, body)
        self.redrawn = self.store.move_drawings({"": self.note_key(path.relative_to(self.store.notes).as_posix())})
        self.store.clear_draft()
        self.saved(reply, path, accounts + blanks)

    def private(self, reply, rest, account=""):
        match = re.match(r"\s*([^:\n]{1,40}):(?!//)\s*(.+)", rest, re.S)
        topic, text = (match.group(1), match.group(2)) if match else ("Private", rest.strip())
        # A label like "password:" is not a folder name.
        if secrets_guard.redact(rest, lambda: "x")[1] and secrets_guard.redact(f"{topic}: x", lambda: "y")[1]:
            topic, text = "Private", rest.strip()
        if not text:
            reply.say("Write it like this: /private Work: salary talk on Monday")
            return
        topic = self.store.topic_folder(topic)
        counter = iter(range(1, 10 ** 6))
        cleaned, found = secrets_guard.redact(ACCOUNT_MARKER.sub("", MARKER.sub("", text)),
                                              lambda: f"[PASSNOTE:{next(counter)}]")
        if found:
            reply.say("I spotted a password or key and did not save it.")
        title = MARKER.sub("", " ".join(re.sub(r"(?m)^\s*(\[[ xX]\]|#{1,3}|-{3,})\s+", "", cleaned).split()[:6]))
        topic, name = self.store.new_folder(topic, title)
        body, accounts = cleaned, []
        if account:  # a draft may have other accounts waiting; file only these
            body, accounts = self.link_accounts(topic, name, f"{cleaned}\n\n{account}",
                                                ACCOUNT_MARKER.findall(account))
        body, blanks = self.link_passnotes(topic, name, body, [])
        path = self.store.save_note(topic, name, title, body, mark=f"{library.PRIVATE}\n")
        self.saved(reply, path, accounts + blanks)

    def saved(self, reply, path, passnotes):
        topic = path.relative_to(self.store.notes).parts[0]
        reply.say(f"Saved in folder: {topic}\n\n{path.read_text(encoding='utf-8')}")
        key = self.note_key(path.relative_to(self.store.notes).as_posix())
        reply.choices.append({"label": "✅ Approve and make PDF", "action": f"pdf:{key}"})
        for file in dict.fromkeys(p for p, _ in passnotes):
            reply.choices.append({"label": f"🔒 Fill in {file.name}", "path": str(file)})
