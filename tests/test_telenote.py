import shutil
import json
import sys
import os
import tempfile
import threading
import time
import unittest
import urllib.error
from contextlib import contextmanager
import urllib.request
from datetime import datetime
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import chrome_engine
import youtube
import chat
import pen
import pipeline
import qr
import gemini
import move
import net
import notes as library
import login
import ontop
import pdf
import picker
import pretend
import secrets_guard
import server as bar_server
import settings
import startup
import todo
import trash
from core import App
from settings import Settings
from storage import Store, safe_name

core_folder = Path(pdf.__file__).parent


def hide(text):
    return secrets_guard.redact(text, lambda: "[X]")[0]


def answer(topic="Work", title="Plan", body="Summary\nDone.", needed=()):
    return {"topic": topic, "title": title, "body": body, "passwords_needed": list(needed)}


class Secrets(unittest.TestCase):
    def test_hidden(self):
        for text in ["pass: Abc@123", "Password = my secret phrase", "password is Abc123",
                     "ពាក្យសម្ងាត់: abc999", "PIN: 4821", "card 4111 1111 1111 1111", "ftp://bob:hunter2@host"]:
            out = hide(text)
            self.assertIn("[X]", out, text)
            for secret in ["Abc", "secret phrase", "abc999", "4821", "4111", "hunter2"]:
                self.assertNotIn(secret, out, text)

    def test_left_alone(self):
        for text in ["we need the admin password", "pass the report to Dara", "compass: north"]:
            self.assertEqual(hide(text), text)


class Base(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.store = Store(self.dir.name)
        fake = mock.patch.object(trash, "put", pretend.trash(self.dir.name))
        fake.start()
        self.addCleanup(fake.stop)
        self.app = App(self.store, {"GEMINI_API_KEY": "k"})
        self.seen = []

    def tearDown(self):
        self.dir.cleanup()

    def send(self, text):
        return self.app.request({"text": text})

    def end(self, note):
        def fake(draft, folders, key, model):
            self.seen.append(draft)
            return note
        with mock.patch.object(gemini, "organize", fake):
            return self.send("/end")

    def notes(self):
        return list(self.store.notes.rglob("*.txt"))

    def passwords(self):
        return "".join(p.read_text(encoding="utf-8") for p in self.store.passnotes.rglob("*.txt"))


class Notes(Base):
    def test_end_hides_passwords_and_offers_buttons(self):
        self.send("login pass: Zebra#991")
        reply = self.send("also need the database password")
        self.assertEqual(reply["draft"], 2)
        result = self.end(answer("Server", "Meeting", "Log in: [PASSNOTE:1]", ["database"]))
        self.assertNotIn("Zebra", self.seen[0] + result["message"] + self.notes()[0].read_text(encoding="utf-8"))
        self.assertIn("Account 2 in server_pass.txt", result["message"])
        self.assertEqual(result["draft"], 0)
        self.assertEqual(result["choices"][0]["label"], "✅ Approve and make PDF")
        self.assertTrue(Path(result["choices"][1]["path"]).is_file())

    def test_failure_keeps_draft(self):
        self.send("hello")
        with mock.patch.object(gemini, "organize", side_effect=net.NetError("HTTP 429")):
            self.send("/end")
        self.assertIn("hello", self.store.read_draft())
        self.assertEqual(self.notes(), [])

    def test_stop_keeps_the_draft(self):
        self.send("hello")

        def slow(*_):
            self.app.request({"stop": True})  # pressed while the AI works
            return answer("T", "T", "late")
        with mock.patch.object(gemini, "organize", slow):
            self.assertTrue(self.send("/end")["message"].startswith("Stopped"))
        self.assertIn("hello", self.store.read_draft())
        self.assertEqual(self.notes(), [])
        self.end(answer("T", "T", "hello"))  # an old Stop does not stop the next one
        self.assertEqual(len(self.notes()), 1)

    def test_accounts_never_reach_ai(self):
        self.send("deploy /account a@x.com Zebra991 /account Server: b@x.com hunter2")
        result = self.end(answer("Khmer OCR", "T", "Deploy."))
        passwords = self.passwords()
        self.assertIn("Account 1\na@x.com Zebra991", passwords)
        self.assertIn("Account 2 - Server\nb@x.com hunter2", passwords)
        public = "".join(self.seen) + result["message"] + self.notes()[0].read_text(encoding="utf-8")
        for secret in ["Zebra991", "hunter2"]:
            self.assertNotIn(secret, public)

    def test_private_and_cancel_keep_accounts(self):
        with mock.patch.object(gemini, "organize", side_effect=AssertionError):
            self.send("/account a@x.com Zebra991")
            self.send("/private Work: vpn /account b@x.com Lion55")
            self.send("/cancel")
        self.assertIn("Lion55", self.passwords())
        self.assertIn("Zebra991", (self.store.passnotes / "Unsorted").rglob("*.txt").__next__().read_text())

    def open_note(self):
        reply = self.send("/help")
        return reply["notes"][0]["key"], self.app.request({"action": "open:" + reply["notes"][0]["key"]})

    def test_read_and_edit_a_saved_note(self):
        self.send("first")
        self.end(answer())
        key, opened = self.open_note()
        self.assertEqual(opened["note"]["body"], "Summary\nDone.")
        reply = self.app.request({"note": key, "body": "Summary\nChanged.\npass: Zebra991\n/account a@x.com Lion55"})
        text = self.notes()[0].read_text(encoding="utf-8")
        self.assertIn("Changed.", text)
        self.assertIn("Date: ", text)
        for secret in ["Zebra991", "Lion55"]:
            self.assertNotIn(secret, text + reply["body"])
        self.assertIn("Lion55", self.passwords())
        self.app.request({"note": key, "body": reply["body"]})  # saving again adds no new accounts
        self.assertEqual(self.passwords().count("Account "), 2)
        self.app.request({"note": key, "body": "  "})
        self.assertIn("Changed.", self.notes()[0].read_text(encoding="utf-8"))

    def test_pdf_button(self):
        self.send("x")
        action = self.end(answer())["choices"][0]["action"]
        with mock.patch.object(pdf, "make_pdf", return_value=b"%PDF-1.4"):
            result = self.app.request({"action": action})
        self.assertEqual(Path(result["choices"][0]["path"]).suffix, ".pdf")

    def test_editing_makes_the_next_pdf_version(self):
        self.send("x")
        action = self.end(answer())["choices"][0]["action"]
        with mock.patch.object(pdf, "make_pdf", side_effect=[b"one", b"two"]):
            self.app.request({"action": action})
            self.app.request({"action": action})  # unchanged: no new version
            first = self.notes()[0].with_name("Plan v1.pdf")
            os.utime(first, (1, 1))
            key, _ = self.open_note()
            self.app.request({"note": key, "body": "New text"})  # saved, still writing
            self.assertFalse(first.with_name("Plan v2.pdf").exists())
            self.app.request({"note": key, "body": "New text", "done": True})
        self.assertEqual(first.read_bytes(), b"one")
        self.assertEqual(first.with_name("Plan v2.pdf").read_bytes(), b"two")

    def test_page_shows_lines_in_order_without_secrets(self):
        self.send("first line")
        reply = self.send("login pass: Zebra991")
        self.assertEqual(reply["page"], "first line\nlogin pass: [password hidden]")

    def test_page_can_be_edited_and_emptied(self):
        page = lambda text: self.app.request({"page": text})
        self.assertEqual(page("a\nlogin pass: Zebra991\n/help\n")["page"], "a\nlogin pass: [password hidden]")
        stored = self.app.store.read_draft()
        self.assertNotIn("Zebra991", stored)
        reply = page("changed\nlogin pass: [password hidden]\n/account me@x.com Hunter2x")
        self.assertEqual(reply["page"], "changed\nlogin pass: [password hidden]\n[account saved]")
        self.assertIn("[PASSNOTE:1]", self.app.store.read_draft())
        self.assertNotIn("Hunter2x", self.app.store.read_draft())
        self.assertEqual(page("")["draft"], 0)

    def test_list_and_search_for_the_bar(self):
        self.send("x")
        self.end(answer("Exams", "Plan", "Bring the blue calculator."))
        note = self.send("/help")["notes"][0]
        self.assertRegex(note["color"], r"^#[0-9a-f]{6}$")
        self.assertRegex(note["when"], r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d$")
        self.assertEqual(note["pdf"], "")
        self.assertEqual(self.app.request({"search": "CALCULATOR exams"})["found"], [note["key"]])
        self.assertEqual(self.app.request({"search": "banana"})["found"], [])

    def test_names_stay_inside(self):
        for bad in ["../../etc", "/tmp/x", "..", ""]:
            name = safe_name(bad, "General")
            self.assertNotIn("/", name)
            self.assertFalse(name.startswith("."))


class Chat(Base):
    def ask(self, question, said=None, **more):
        def fake(prompt, key, model):
            self.seen.append(prompt)
            return said or {"body": "**Friday** at 8", "notes": [1]}
        with mock.patch.object(gemini, "answer", fake):
            return self.app.request({"ask": {"question": question, **more}})

    def fill(self):
        self.store.save_note("Exams", "IR", "IR exam", "Information retrieval exam is on Friday at 8.")
        self.store.save_note("Work", "Server", "Server", "Restart it on Monday. ផែនការប្រជុំថ្ងៃច័ន្ទ")

    def test_answers_from_the_right_note(self):
        self.fill()
        reply = self.ask("When is my exam?")
        self.assertEqual((reply["answer"], [s["title"] for s in reply["sources"]]), ("Friday at 8", ["IR exam"]))
        self.assertIn("Friday at 8.", self.seen[0])
        self.assertNotIn("Restart it", self.seen[0])
        self.ask("ប្រជុំថ្ងៃណា")
        self.assertIn("Restart it", self.seen[1])

    def test_secrets_and_private_notes_never_reach_the_ai(self):
        self.send("/private Exams: exam salary talk Tiger7")
        self.send("/private exam diary Panda8")
        self.end(answer("Exams", "Exam portal", "Exam portal login [PASSNOTE:1]", ["exam portal"]))
        self.send("exam portal /account Portal: me@x.com Lion55")
        self.end(answer("Exams", "Exam portal", "Exam portal [ACCOUNT:1]"))
        self.store.save_note("Exams", "By hand", "By hand", "exam wifi password: Zebra991")
        self.ask("exam password: Hippo66", history=[["login pass: Koala44", "ok"]])
        self.ask("exam /account x@y.com Otter33")
        for secret in ["Tiger7", "Panda8", "salary", "diary", "Lion55", "me@x.com", "Zebra991", "Hippo66", "Koala44", "Otter33", "x@y.com", "_pass.txt", self.dir.name]:
            self.assertNotIn(secret, "".join(self.seen[-2:]), secret)
        self.assertIn("Exam portal", self.seen[-1])

    def test_the_ai_draws(self):
        def draw(said, **wanted):
            with mock.patch.object(gemini, "answer", lambda prompt, key, model: self.seen.append(prompt) or {"body": said}):
                return self.app.request({"visualize": wanted})
        self.assertEqual(draw("```\n1. A b -> C\n- C --> D\nC → E\nC -> C\n```\nHope this helps", want="x"), {"text": "A b -> C\nC -> D\nC -> E"})
        self.assertEqual(draw("A -> B", want="x"), {"text": "A -> B ->"})
        self.assertIn("failed", draw("I cannot", want="x"))
        self.assertIn("Improve it", (draw("A -> B", now="A -> B ->"), self.seen[-1])[1])
        draw("A -> B", want="login password: Tiger7")
        self.assertNotIn("Tiger7", self.seen[-1])
        count = len(self.seen)
        self.assertIn("login", draw("A -> B", now="A -> password: Tiger7 -> B")["failed"])
        self.send("/private Exams: diary")
        key = next(n["key"] for n in self.app.request({"text": ""})["notes"])
        self.assertIn("private", draw("A -> B", now="A -> B ->", open=key)["failed"])
        self.assertEqual(len(self.seen), count)

    def test_this_note_is_the_open_one(self):
        self.fill()
        key = next(n["key"] for n in self.app.request({"text": ""})["notes"] if n["title"] == "Server")
        self.ask("Summarize this note", open=key)
        self.assertIn("Note 1: Server (folder Work", self.seen[0])
        self.assertIn("open on the screen now", self.seen[0])

    def test_private_note_stays_private_after_editing(self):
        key = self.send("/private Work: salary talk")["choices"][0]["action"][4:]
        self.app.request({"note": key, "body": "salary talk with Dara", "done": True})
        self.ask("What is in this salary note?", open=key)
        self.assertNotIn("Dara", self.seen[0])

    def test_notes_can_stay_out(self):
        self.fill()
        self.ask("When is my exam?", notes=False)
        self.assertNotIn("IR exam", self.seen[0])

    def test_failure_and_busy(self):
        with mock.patch.object(gemini, "answer", side_effect=net.NetError("HTTP 429")):
            self.assertIn("did not answer", self.app.request({"ask": {"question": "x"}})["failed"])
        self.send("a rough line")
        with self.app.ai:
            self.assertIn("busy", self.ask("x")["failed"])
            self.assertIn("kept your draft", self.send("/end")["message"])
        self.assertIn("a rough line", self.store.read_draft())
        self.assertIn("answer", self.ask("x"))  # free again

    def test_saving_works_while_it_thinks(self):
        def slow(prompt, key, model):
            self.app.request({"page": "written meanwhile"})
            return {"body": "ok", "notes": []}
        with mock.patch.object(gemini, "answer", slow):
            self.app.request({"ask": {"question": "x"}})
        self.assertIn("written meanwhile", self.store.read_draft())

    def test_keep_an_answer(self):
        self.fill()
        source = self.ask("When is my exam?")["sources"][0]["key"]
        reply = self.app.request({"keep": {"question": "When is my exam?", "answer": "Friday. pass: Zebra991", "source": source}})
        self.assertTrue(reply["choices"][0]["action"].startswith("pdf:"))
        text = next(p for p in self.notes() if "When is" in p.name).read_text(encoding="utf-8")
        self.assertIn("Topic: Exams", text)
        self.assertNotIn("Zebra991", text)


class Favorites(Base):
    def test_a_star_stays_through_new_names_and_goes_with_the_note(self):
        self.store.save_note("Work", "Plan", "Plan", "text")
        app = self.app
        first = app.request({"text": ""})["notes"][0]
        self.assertEqual(first["star"], "")
        reply = app.request({"star": first["key"], "on": True})
        self.assertEqual(reply["notes"][0]["star"], "yes")
        app.request({"star": first["key"], "on": True})
        self.assertEqual(len(self.store.read_stars()), 1)
        app.request({"rename": {"note": first["key"], "name": "Better"}})
        app.request({"rename": {"folder": "Work", "name": "Job"}})
        note = app.request({"text": ""})["notes"][0]
        self.assertEqual((note["title"], note["topic"], note["star"]), ("Better", "Job", "yes"))
        self.assertEqual(app.request({"star": note["key"], "on": False})["notes"][0]["star"], "")
        app.request({"star": "Job/Nope/Nope.txt", "on": True})
        self.assertEqual(self.store.read_stars(), [])


class PickedFolder(unittest.TestCase):
    def test_the_folder_you_pick_wins(self):
        with tempfile.TemporaryDirectory() as folder:
            store = Store(folder)
            store.save_note("Computer Vision", "a", "a", "x")
            app = App(store, {"GEMINI_API_KEY": "k"})
            made = lambda *a: {"topic": "Work", "title": "New", "body": "text", "passwords_needed": ["portal"]}
            for into, topic in [("Computer Vision", "Computer Vision"), ("", "Work"), ("../outside", "Work"), ("Gone", "Work")]:
                app.request({"page": "an idea"})
                with mock.patch.object(gemini, "organize", made):
                    reply = app.request({"text": "/end", "into": into})
                self.assertIn(f"Saved in folder: {topic}\n", reply["message"], into)
            self.assertEqual(store.topics(), ["Computer Vision", "Work"])
            self.assertTrue((Path(folder) / "Passnotes" / "Computer Vision" / "New").is_dir())  # its logins are there too


class Renaming(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.root = Path(self.folder.name).resolve()
        self.store = Store(self.root)
        self.app = App(self.store, {"GEMINI_API_KEY": "k"})
        for title in ("Plan", "Plan v2 idea"):
            topic, name = self.store.new_folder("My Work", title)
            file, number = self.store.add_account(topic, name, "", "me Lion55")
            self.store.save_note(topic, name, title, f"Topic: My Work\nLogin: {self.app.reference(file, number)}")
            (self.root / f"Notes/My Work/{name}/{name} v1.pdf").write_bytes(b"pdf")
        self.store.save_note("Exams", "Plan", "Plan", "x")

    def key(self, note_id):
        return self.app.note_key(note_id)

    def all(self):
        return {p.relative_to(self.root).as_posix(): p.read_bytes().replace(b"\r\n", b"\n") for p in self.root.rglob("*") if p.is_file()}

    def ask(self, **wanted):
        return self.app.request({"rename": wanted})

    def test_a_note(self):
        reply = self.ask(note=self.key("My Work/Plan/Plan.txt"), name="  Khmer / គម្រោង ")
        new = "Khmer គម្រោង"
        self.assertEqual(reply["keys"], {self.key("My Work/Plan/Plan.txt"): self.key(f"My Work/{new}/{new}.txt")})
        files = self.all()
        text = files[f"Notes/My Work/{new}/{new}.txt"].decode()
        self.assertTrue(text.startswith(f"{new}\nDate: "))
        self.assertIn(f"my_work_pass.txt (folder {move.shown(self.root)}/Passnotes/My Work/{new})", text)
        self.assertIn(f"Notes/My Work/{new}/{new} v1.pdf", files)
        self.assertIn(b"Lion55", files[f"Passnotes/My Work/{new}/my_work_pass.txt"])
        self.assertFalse([f for f in files if "/Plan/" in f and "My Work" in f])
        self.assertIn("Passnotes/My Work/Plan v2 idea)", files["Notes/My Work/Plan v2 idea/Plan v2 idea.txt"].decode())  # the other one is not touched

    def test_a_used_name_gets_a_number(self):
        self.assertEqual(self.ask(note=self.key("My Work/Plan/Plan.txt"), name="plan V2 idea")["name"], "plan V2 idea (2)")
        self.assertEqual(self.ask(note=self.key("Exams/Plan/Plan.txt"), name="PLAN")["name"], "PLAN")  # only capital letters
        self.assertIn("Notes/Exams/PLAN/PLAN.txt", self.all())

    def test_a_folder(self):
        reply = self.ask(folder="My Work", name="Job")
        self.assertEqual((reply["name"], len(reply["keys"])), ("Job", 2))
        files = self.all()
        text = files["Notes/Job/Plan/Plan.txt"].decode()
        self.assertIn("\nTopic: Job\n----", text)
        self.assertIn("\n\nTopic: My Work\n", text)  # what you wrote yourself stays
        self.assertIn(f"job_pass.txt (folder {move.shown(self.root)}/Passnotes/Job/Plan)", text)
        self.assertIn(b"Lion55", files["Passnotes/Job/Plan/job_pass.txt"])
        self.assertFalse([f for f in files if "My Work" in f])
        self.assertEqual({n["topic"] for n in reply["notes"]}, {"Job", "Exams"})
        self.assertEqual(self.ask(folder="Exams", name="exams")["name"], "exams")

    def test_refused_names_change_nothing(self):
        self.store.save_note("Private", "Diary", "Diary", "mine")
        before = self.all()
        for wanted in [dict(folder="My Work", name="EXAMS"), dict(folder="My Work", name=" ../ "), dict(folder="My Work", name="password: Lion55secret"),
                       dict(folder="Private", name="Open"), dict(folder="Gone", name="x"), dict(note="gone", name="x"), dict(note=self.key("Exams/Plan/Plan.txt"), name="")]:
            reply = self.ask(**wanted)
            self.assertNotIn("name", reply, wanted)
            self.assertTrue(reply["message"], wanted)
        self.assertEqual(self.all(), before)

    def test_a_failure_puts_everything_back(self):
        before = self.all()
        real = Path.replace
        for wanted in [dict(folder="My Work", name="Job"), dict(note=self.key("My Work/Plan/Plan.txt"), name="New")]:
            for allowed in (0, 1) if "folder" in wanted else (0,):
                calls = []

                def broken(path, target):
                    calls.append(path)
                    if len(calls) > allowed:
                        raise OSError(28, "No space left")
                    return real(path, target)

                with mock.patch.object(Path, "replace", broken):
                    reply = self.ask(**wanted)
                self.assertIn("everything is as it was", reply["message"])
                self.assertEqual({k: v for k, v in self.all().items() if not k.endswith(".saving")}, before)
                self.assertEqual(self.all().keys(), before.keys())  # nothing half written is left

    def test_your_title_wins_over_the_ai(self):
        made = lambda *a: {"topic": "Work", "title": "AI title", "body": "text", "passwords_needed": []}
        for title, wanted in [("My idea", "My idea"), ("", "AI title")]:
            self.app.request({"page": "an idea"})
            with mock.patch.object(gemini, "organize", made):
                self.app.request({"text": "/end", "title": title})
            self.assertIn(f"Notes/Work/{wanted}/{wanted}.txt", self.all())


class Pipelines(unittest.TestCase):
    def html(self, body):
        import pdf
        return pdf.blocks_html(body)

    def test_a_branch_is_one_drawing(self):
        shown = self.html("Flow\nA -> B -> C\nB -> D\n\nDetails\n- one")
        self.assertEqual((shown.count('class="drawing"'), shown.count('class="step"'), shown.count('class="tip"')), (1, 4, 3))
        self.assertIn("<li>one</li>", shown)

    def test_two_boxes_and_one_box(self):
        self.assertEqual(self.html("text\n\nA -> B ->").count('class="step"'), 2)
        self.assertEqual(self.html("Flow\nA ->").count('class="step"'), 1)

    def test_sentences_with_arrows_stay_text(self):
        self.assertNotIn("drawing", self.html("Details\n- price 10 -> 12\n- old -> new\n\nfrom a -> b"))

    def test_boxes_stay_where_you_put_them(self):
        import pdf
        import pipeline
        layout = {"boxes": [[0, 0], [300, 200], [40, 400]], "bends": [[0, 1, 80, -60]], "names": []}
        code = pipeline.key(["C", "A", "B"])
        self.assertEqual(pipeline.clean_layout(code, layout), layout)
        boxes, _, arrows, size = pipeline.placed(["C", "A", "B"], [(1, 2), (2, 0)], *pipeline.places(["C", "A", "B"], [(1, 2), (2, 0)], {code: layout}, ""))
        self.assertEqual((round(boxes[2][0] - boxes[1][0]), round(boxes[0][1] - boxes[1][1])), (300, 400))
        self.assertEqual(len(arrows), 2)
        body = "Flow\nA -> B -> C"
        self.assertNotEqual(pdf.blocks_html(body), pdf.blocks_html(body, layouts={code: layout}))
        self.assertEqual(len(pipeline.used(body, {code: layout}, "")), 1)
        self.assertEqual(pipeline.used(body, {code: layout}, "abc"), [])  # another note with the same names
        self.assertEqual(len(pipeline.used(body, {code[:64]: layout}, "abc")), 1)  # saved by the first version

    def test_a_renamed_box_does_not_lose_the_others(self):
        import pipeline
        names = ["A", "B", "C"]
        code = lambda n: pipeline._hash(n)[:8]
        saved = {pipeline.key(names, "ab"): {"boxes": [[0, 0], [300, 200], [40, 400]], "bends": [[0, 1, 80, -60]], "names": [code(n) for n in names]}}
        spots, bends, _ = pipeline.places(["A", "New", "C"], [(0, 1), (1, 2)], saved, "ab")
        self.assertEqual((spots[0], spots[2]), ((0, 0), (40, 400)))
        self.assertEqual(bends, {})
        self.assertIsNone(pipeline.places(["X", "Y", "C"], [(0, 1)], saved, "ab"))
        saved[pipeline.key(["A", "New", "C"], "ab")] = {"boxes": [], "bends": [], "names": []}
        self.assertIsNone(pipeline.places(["A", "New", "C"], [(0, 1)], saved, "ab"))  # you chose neat rows

    def test_a_loose_arrow_is_in_the_pdf(self):
        import pdf
        import pipeline
        code, layout = pipeline.key(["A", "B", "C"]), {"boxes": [[0, 0], [300, 0], [600, 0]], "bends": [], "names": [], "loose": [[1, 1, 320, 200]]}
        self.assertEqual(pipeline.clean_layout(code, layout), layout)
        self.assertIsNone(pipeline.clean_layout(code, {**layout, "loose": [[3, 1, 0, 0]]}))
        self.assertEqual(pdf.blocks_html("Flow\nA -> B -> C", layouts={code: layout}).count('class="tip"'), 3)

    def test_only_numbers_are_saved_for_a_drawing(self):
        import pipeline
        code = pipeline.key(["A"])
        for bad in ({"boxes": [["x", 1]], "bends": []}, {"boxes": [[1, float("nan")]], "bends": []}, {"boxes": []}, "text", None):
            self.assertIsNone(pipeline.clean_layout(code, bad))
        self.assertIsNone(pipeline.clean_layout("../x", {"boxes": [[1, 1]], "bends": []}))

    def test_names_are_safe(self):
        self.assertNotIn("<img", self.html("Flow\n<img src=x> -> b -> c"))

    def test_boxes_never_cover_each_other(self):
        import random

        import pipeline
        random.seed(4)
        for _ in range(300):
            names = [f"Box {i}" for i in range(random.randint(1, 9))]
            links = list({(a, b) for a, b in ((random.randrange(len(names)), random.randrange(len(names))) for _ in range(10)) if a != b})
            for down in (True, False):
                boxes, (w, h), arrows, size = pipeline.plan(names, links, down)
                self.assertEqual(len(arrows), len(links))
                for i, (x, y) in enumerate(boxes):
                    self.assertTrue(0 <= x <= size[0] - w and 0 <= y <= size[1] - h)
                    self.assertFalse([1 for a, b in boxes[:i] if abs(a - x) < w and abs(b - y) < h])


class MovedBoxes(Base):
    def test_moving_a_box_makes_a_new_pdf(self):
        import pdf
        import pipeline
        path = self.app.store.notes / "Work/Plan/Plan.txt"
        path.parent.mkdir(parents=True)
        path.write_text("Plan\nTopic: Work\nDate: Sunday, 27 December 2026, 10:00\n" + "-" * 40 + "\nFlow\nA -> B -> C\n", encoding="utf-8")
        note = self.app.note_key("Work/Plan/Plan.txt")
        code, layout = pipeline.key(["A", "B", "C"], note), {"boxes": [[0, 0], [200, 90], [400, 0]], "bends": [], "names": []}
        made = lambda: len(list(path.parent.glob("*.pdf")))
        with mock.patch.object(pdf, "make_pdf", return_value=b"%PDF-1.4") as make:
            counts = []
            for change in (None, None, layout, layout, "tidy"):
                if change:
                    self.app.request({"drawing": code, "layout": None if change == "tidy" else change})
                self.app.request({"text": "/pdf Plan"})
                counts.append(made())
        self.assertEqual(counts, [1, 1, 2, 2, 3])
        self.assertEqual(make.call_args_list[1].args[3], {code: layout})
        self.assertEqual(self.app.request({"drawings": True})["drawings"], {})

    def test_a_deleted_drawing_can_come_back(self):
        layout = {"boxes": [[0, 0], [200, 90]], "bends": [], "names": []}
        self.app.request({"removed": {"text": "A -> B ->", "layout": layout}})
        self.assertEqual(self.app.request({"drawings": True})["removed"], {"text": "A -> B ->", "layout": layout})
        self.app.request({"page": "x"})
        self.assertEqual(self.app.request({"text": "/cancel"})["removed"], {})

    def test_drawings_stay_with_their_note(self):
        import pipeline
        layout = {"boxes": [[0, 0], [200, 90]], "bends": [], "names": []}
        rough = pipeline.key(["A", "B"])
        self.app.request({"drawing": rough, "layout": layout})
        self.app.request({"page": "A -> B ->\n"})
        with mock.patch("gemini.organize", return_value={"topic": "Work", "title": "Plan", "body": "Flow\nA -> B ->"}):
            reply = self.app.request({"text": "/end"})
        first = pipeline.key(["A", "B"], self.app.note_key("Work/Plan/Plan.txt"))
        self.assertEqual(reply["drawings"], {first: layout})
        reply = self.app.request({"rename": {"note": first[65:], "name": "Better"}})
        self.assertEqual(reply["drawings"], {pipeline.key(["A", "B"], self.app.note_key("Work/Better/Better.txt")): layout})
        reply = self.app.request({"rename": {"folder": "Work", "name": "Job"}})
        self.assertEqual(reply["drawings"], {pipeline.key(["A", "B"], self.app.note_key("Job/Better/Better.txt")): layout})
        self.app.request({"drawing": rough, "layout": layout})
        self.app.request({"page": "A -> B ->\n"})
        self.assertNotIn(rough, self.app.request({"text": "/cancel"})["drawings"])


class Suggestions(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.store = Store(self.folder.name)
        self.app = App(self.store, {"GEMINI_API_KEY": "k"})

    def ask(self, key="", said="1. ranking lesson\n- \"ML exam tips\"\n\nthird one\nfourth one"):
        prompts, paths = [], []

        def answer(prompt, *_):
            prompts.append(prompt)
            if isinstance(said, Exception):
                raise said
            return {"body": said, "notes": []}

        def fetch(path, own=False, secret=False):
            paths.append((path, own, secret))
            return [{"id": path[-5:] + str(i), "title": "t", "by": "", "length": "9:00", "list": i == 0} for i in range(3)]

        with mock.patch.object(gemini, "answer", answer), mock.patch.object(youtube, "fetch", fetch):
            return self.app.request({"youtube": {"do": "note", "note": key}}), prompts, paths

    def key(self, title):
        import notes
        return self.app.note_key(next(n["id"] for n in notes.load_notes(self.store.root) if n["title"] == title))

    def test_videos_for_a_note(self):
        self.store.save_note("Exams", "IR", "IR exam", "Revise ranking\npassword: Lion55secret")
        reply, prompts, paths = self.ask(self.key("IR exam"))
        self.assertIn("Revise ranking", prompts[0])
        self.assertNotIn("Lion55secret", prompts[0])
        self.assertEqual(sorted(p[0].split("=")[1] for p in paths), ["ML+exam+tips", "ranking+lesson", "third+one"])
        self.assertTrue(all(secret and not own for _, own, secret in paths))  # never in the YouTube history
        self.assertEqual(len(reply["items"]), 6)  # no playlists
        self.assertEqual(self.ask(self.key("IR exam"))[1], [])  # the AI reads a note once

    def test_private_notes_are_never_sent(self):
        import notes
        self.store.save_note("Home", "P", "My secret plan", "a long private text about something", mark=notes.PRIVATE)
        reply, prompts, paths = self.ask(self.key("My secret plan"))
        self.assertEqual((prompts, paths, reply["items"]), ([], [], []))
        self.assertIn("private", reply["problem"])

    def test_a_private_line_on_the_page_is_never_sent(self):
        self.app.request({"page": "learn about airflow pipelines\n/private Home: my hidden diary\n/account Lion55 secret"})
        _, prompts, _ = self.ask("")
        self.assertIn("airflow", prompts[0])
        self.assertNotIn("diary", prompts[0])
        self.assertNotIn("Lion55", prompts[0])

    def test_a_silent_ai_sends_nothing_to_youtube(self):
        self.store.save_note("Exams", "IR", "IR exam", "Revise ranking and evaluation")
        reply, _, paths = self.ask(self.key("IR exam"), net.NetError("HTTP 429"))
        self.assertEqual(paths, [])
        self.assertTrue(reply["problem"])
        self.assertIn("problem", self.ask("nothing")[0])
        self.assertIn("Write a little", self.ask("")[0]["problem"])

    def test_songs_are_only_songs(self):
        items = [{"id": str(i), "title": "t", "by": "", "length": length, "list": False} for i, length in enumerate(["3:40", "1:42:04", "0:20", "45:00", ""])]
        with mock.patch.object(youtube, "account", lambda: True), mock.patch.object(youtube, "fetch", lambda *a, **k: items):
            self.assertEqual([x["id"] for x in youtube.request({"do": "songs"})["items"]], ["0"])


class YouTubeTab(unittest.TestCase):
    PAGE = """<script>var ytInitialData = {"a": [
      {"videoRenderer": {"videoId": "aaaaaaaaaaa", "title": {"runs": [{"text": "Song {1}"}]}, "ownerText": {"runs": [{"text": "Band"}]}, "lengthText": {"simpleText": "3:20"}}},
      {"videoRenderer": {"videoId": "live0000000", "title": {"runs": [{"text": "Live"}]}}},
      {"lockupViewModel": {"contentId": "PLx", "contentType": "LOCKUP_CONTENT_TYPE_PLAYLIST", "metadata": {"lockupMetadataViewModel": {"title": {"content": "Study"}}}}},
      {"playlistVideoRenderer": {"videoId": "bbbbbbbbbbb", "title": {"runs": [{"text": "Two"}]}, "lengthText": {"simpleText": "1:00"}}}]};</script>"""

    def test_reads_a_page(self):
        items = youtube.read_list(self.PAGE)
        self.assertEqual([(x["id"], x["title"], x["list"]) for x in items],
                         [("aaaaaaaaaaa", "Song {1}", False), ("PLx", "Study", True), ("bbbbbbbbbbb", "Two", False)])
        self.assertEqual((items[0]["by"], items[0]["length"]), ("Band", "3:20"))
        self.assertEqual(youtube.read_list("<html>no data</html>"), [])

    def ask(self, pages, **wanted):
        page = mock.MagicMock()
        page.evaluate.side_effect = pages

        @contextmanager
        def chrome():
            yield page

        with mock.patch.object(chrome_engine, "chrome_page", chrome), mock.patch.dict(youtube._known, clear=not wanted.pop("again", False)):
            return youtube.request(wanted), [c.args[0] for c in page.goto.call_args_list], [c.args[1] for c in page.evaluate.call_args_list]

    def test_uses_the_login_it_has(self):
        reply, visited, asked = self.ask([self.PAGE, self.PAGE + '"LOGGED_IN":true'], do="liked")
        self.assertEqual([x["id"] for x in reply["items"]], ["aaaaaaaaaaa", "bbbbbbbbbbb"])
        self.assertIn(youtube.LOGIN, visited)
        self.assertEqual(self.ask([self.PAGE + '"LOGGED_IN":true'], do="lists")[0]["items"][0]["title"], "Study")
        self.assertEqual(self.ask([self.PAGE], do="search", words="a b&c")[2], ["/results?search_query=a+b%26c"])

    def test_remembers_a_list_for_a_while(self):
        page = mock.MagicMock()
        page.evaluate.side_effect = [self.PAGE, "", self.PAGE]
        with mock.patch.object(chrome_engine, "chrome_page", lambda: contextmanager(lambda: iter([page]))()), mock.patch.dict(youtube._known, clear=True):
            self.assertEqual(youtube.fetch("/a"), youtube.fetch("/a"))
            self.assertEqual(page.evaluate.call_count, 1)
            self.assertEqual(youtube.fetch("/b"), [])  # nothing found is asked again
            self.assertEqual(len(youtube.fetch("/b")), 3)

    def test_failure(self):
        self.assertIn("did not answer", self.ask([OSError()], do="search", words="x")[0]["problem"])


class Delete(Base):
    def files(self):
        return sorted(p.relative_to(self.store.root).as_posix() for p in self.store.root.rglob("*") if p.is_file())

    def make(self, topic, title):
        topic, name = self.store.new_folder(topic, title)
        self.store.add_account(topic, name, "mail", "secret")
        path = self.store.save_note(topic, name, title, "words")
        (path.parent / f"{name} v1.pdf").write_bytes(b"pdf")
        return self.app.note_key(path.relative_to(self.store.notes).as_posix())

    def test_goes_to_the_trash_with_everything(self):
        first, other = self.make("Work", "Plan"), self.make("Home", "Food")
        reply = self.app.request({"delete": first})
        self.assertEqual((reply["deleted"], [n["title"] for n in reply["notes"]]), (first, ["Food"]))
        self.assertEqual([f for f in self.files() if f.startswith("Trashed")],
                         ["Trashed/Notes/Work/Plan/Plan v1.pdf", "Trashed/Notes/Work/Plan/Plan.txt", "Trashed/Passnotes/Work/Plan/work_pass.txt"])
        self.assertEqual(self.store.topics(), ["Home"])  # the empty folder is gone
        self.assertIn("can't find", self.app.request({"delete": first})["message"])
        self.assertNotIn("deleted", self.app.request({"delete": "../../x"}))
        self.app.request({"delete": self.make("Work", "Plan")})  # the same name again
        self.assertTrue((self.store.root / "Trashed/Notes/Work/Plan (2)/Plan.txt").exists())
        self.assertTrue((self.store.root / "Trashed/Passnotes/Work/Plan (2)/work_pass.txt").exists())
        self.assertEqual([n["key"] for n in self.app.request({"search": "words"})["notes"]], [other])

    def test_a_failure_changes_nothing(self):
        key, before = self.make("Work", "Plan"), self.files()
        with mock.patch.object(trash, "put", side_effect=OSError(5, "the Trash did not take it")):
            reply = self.app.request({"delete": key})
        self.assertIn("the Trash did not take it", reply["message"])
        self.assertNotIn("deleted", reply)
        self.assertEqual((self.files(), len(reply["notes"])), (before, 1))

    def test_a_folder(self):
        keys = {self.make("Work", "Plan"), self.make("Work", "Idea")}
        other = self.make("Home", "Food")
        reply = self.app.request({"delete_folder": "Work"})
        self.assertEqual((set(reply["deleted"]), [n["key"] for n in reply["notes"]], self.store.topics()), (keys, [other], ["Home"]))
        self.assertEqual(len([f for f in self.files() if f.startswith(("Trashed/Notes/Work/", "Trashed/Passnotes/Work/"))]), 6)
        self.assertFalse([f for f in self.files() if f.startswith(("Notes/Work", "Passnotes/Work"))])
        for wrong in ("Work", "", "..", ".", "../Notes", "Home/Food"):
            self.assertNotIn("deleted", self.app.request({"delete_folder": wrong}))
        self.make("Work", "Plan")
        self.app.request({"delete_folder": "Work"})
        self.assertTrue((self.store.root / "Trashed/Notes/Work (2)/Plan/Plan.txt").exists())
        self.assertTrue((self.store.root / "Trashed/Passnotes/Work (2)/Plan/work_pass.txt").exists())

    def test_a_folder_that_fails_stays_whole(self):
        self.make("Work", "Plan")
        before, real = self.files(), Path.rename

        def broken(old, new):  # a password file is open in another program on Windows
            if "Passnotes" in str(old) and "leaving" in str(new):
                raise OSError(13, "Permission denied")
            return real(old, new)

        with mock.patch.object(Path, "rename", broken), mock.patch.object(trash, "put") as put:
            self.assertNotIn("deleted", self.app.request({"delete_folder": "Work"}))
        put.assert_not_called()
        self.assertEqual(self.files(), before)

    def test_a_file_put_there_by_hand(self):
        (self.store.notes / "Mine").mkdir()
        (self.store.notes / "Mine" / "a.txt").write_text("one")
        (self.store.notes / "Mine" / "b.txt").write_text("two")
        self.app.request({"delete": self.app.note_key("Mine/a.txt")})
        self.assertEqual(self.files(), ["Notes/Mine/b.txt", "Trashed/Notes/Mine/a.txt"])


    def test_the_old_deleted_folder_goes_too(self):
        (self.store.root / "Deleted" / "Notes").mkdir(parents=True)
        (self.store.root / "Deleted" / "Notes" / "old.txt").write_text("old")
        self.app.request({"delete": self.make("Work", "Plan")})
        self.assertFalse((self.store.root / "Deleted").exists())
        self.assertTrue((self.store.root / "Trashed/Deleted/Notes/old.txt").exists())


class RealTrash(unittest.TestCase):
    @unittest.skipUnless(os.environ.get("CI"), "it would fill your own Trash")
    def test_put(self):
        with tempfile.TemporaryDirectory(dir=Path.home()) as folder:
            note, words = Path(folder) / f"TopNote test ខ្មែរ {os.getpid()}", f"topnote-{os.getpid()}"
            for path in (note, Path(folder) / "two" / note.name):
                path.mkdir(parents=True)
                (path / "a.txt").write_text(words)
            trash.put([note, Path(folder) / "two" / note.name, Path(folder) / "nothing"])
            self.assertFalse(note.exists() or (Path(folder) / "two" / note.name).exists())
        if os.name == "nt":
            bins = Path(Path.home().anchor, "$Recycle.Bin").glob("*/$R*/a.txt")
        elif sys.platform == "darwin":
            try:
                os.listdir(Path.home() / ".Trash")
            except PermissionError:
                return  # most Macs do not let programs look in the Trash
            bins = (Path.home() / ".Trash").glob("TopNote test*/a.txt")
        else:
            bins = (Path.home() / ".local/share/Trash/files").glob("TopNote test*/a.txt")
        self.assertEqual(len([p for p in bins if p.read_text() == words]), 2)

    @unittest.skipIf(os.name == "nt", "the Trash of Linux")
    def test_linux(self):
        with tempfile.TemporaryDirectory() as folder, mock.patch.dict(os.environ, {"XDG_DATA_HOME": folder + "/share"}):
            one, two = Path(folder, "a", "Plan"), Path(folder, "b", "Plan")
            for path in (one, two):
                path.mkdir(parents=True)
                (path / "x.txt").write_text(path.parent.name)
            trash._linux([one, two])
            files = Path(folder, "share", "Trash")
            self.assertEqual([(files / "files" / n / "x.txt").read_text() for n in ("Plan", "Plan (2)")], ["a", "b"])
            self.assertIn(f"Path={two}\n", (files / "info" / "Plan (2).trashinfo").read_text())
            one.mkdir()
            with self.assertRaises(OSError):
                trash._linux([one, Path(folder, "gone")])
            self.assertTrue(one.exists())
            self.assertEqual(len(list((files / "info").iterdir())), 2)


class WindowSettings(Base):
    def test_show_the_folder(self):
        with mock.patch.object(self.app, "launch") as launch:
            self.app.request({"show": "folder"})
        launch.assert_called_once_with(self.store.root)

    def test_keep_on_top(self):
        with mock.patch.object(ontop, "can", True), mock.patch.object(ontop, "put") as put:
            self.assertIs(self.app.request({"settings": {"start": True}})["settings"]["on_top"], False)
            put.assert_not_called()
            self.assertIs(self.app.request({"settings": {"on_top": True}})["settings"]["on_top"], True)
            self.app.request({"settings": {"start": True}})  # the next time TopNote starts
            self.assertEqual(put.call_args_list, [mock.call(True), mock.call(True)])
        with mock.patch.object(ontop, "can", False):
            self.assertIsNone(self.app.request({"settings": {}})["settings"]["on_top"])


    def test_google_is_above_topnote(self):
        with mock.patch.object(ontop, "can", True), mock.patch.object(ontop, "put"), mock.patch.object(login, "over", False):
            self.app.request({"settings": {"on_top": True}})
            self.assertTrue(login.over)
            self.app.request({"settings": {"on_top": False}})
            self.assertFalse(login.over)

    def test_choices_are_kept(self):
        with tempfile.TemporaryDirectory() as folder:
            file = Path(folder) / "new" / "settings.json"
            for name, value in (("pdf_logins", False), ("on_top", True), ("folder", "/some/ខ្មែរ")):
                settings.Settings(file).set(name, value)
                self.assertEqual(settings.Settings(file)[name], value)
            file.write_text('{"pdf_logins": "no", "on_top": 1, "other": 2}', encoding="utf-8")  # damaged: the usual choices
            self.assertEqual(settings.Settings(file).values, settings.DEFAULTS)

    def test_folders_on_the_internet(self):
        for path, online in (("/Users/a/OneDrive - School/Notes", True), ("/Users/a/Library/CloudStorage/X", True), ("/home/a/Dropbox", True), ("/Users/a/Documents/TopNote", False)):
            self.assertIs(move.online(path), online, path)

    @unittest.skipUnless(os.name == "nt", "Windows keeps it in the registry")
    def test_open_with_the_computer(self):
        import winreg
        place = r"Software\TopNoteTest"
        with mock.patch.object(startup, "can", True), mock.patch.object(startup, "APP", r"C:\My ឯកសារ\TopNote.exe"), mock.patch.object(startup, "HOME", place):
            self.assertIs(startup.on(), False)
            startup.put(True)
            self.assertIs(startup.on(), True)
            self.assertEqual(startup._value(r"\Run"), '"C:\\My ឯកសារ\\TopNote.exe" --login')
            approved = place + r"\Explorer\StartupApproved\Run"
            with winreg.CreateKey(winreg.HKEY_CURRENT_USER, approved) as k:
                winreg.SetValueEx(k, "TopNote", 0, winreg.REG_BINARY, b"\x03" + bytes(11))
            self.assertIs(startup.on(), False)  # turned off in Task Manager
            startup.put(True)
            self.assertIs(startup.on(), True)
            startup.put(False)
            startup.put(False)
            self.assertIs(startup.on(), False)
        for key in (approved, place + r"\Explorer\StartupApproved", place + r"\Explorer", place + r"\Run", place):
            winreg.DeleteKey(winreg.HKEY_CURRENT_USER, key)


class Todos(Base):
    def test_read_and_tick(self):
        text = "[ ] buy ink\n  - [X] old\n[x] done\n[ ]\nnot [ ] this\n[ ] buy ink"
        self.assertEqual(todo.read(text), [("buy ink", False), ("old", True), ("done", True), ("", False), ("buy ink", False)])
        self.assertEqual(todo.tick(text, "buy ink").count("[x] buy ink"), 1)
        self.assertIsNone(todo.tick(text, "other"))

    def test_the_ai_cannot_lose_them(self):
        draft = "[2027-01-02 10:00]\n[ ] buy ink\n\n[x] call dara\n\n[ ] ទិញទឹកខ្មៅ"
        self.assertEqual(todo.settle("Action items\n- Buy ink.\n- Call Dara", draft), "Action items\n[ ] Buy ink.\n[x] Call Dara\n\nTo-do\n[ ] ទិញទឹកខ្មៅ")
        self.assertEqual(todo.settle("[x] Buy ink\n[ ] Call Dara\n[ ] Purchase", draft), "[ ] Buy ink\n[x] Call Dara\n[ ] Purchase")
        self.assertEqual(todo.settle("- a\n- b", "no list"), "- a\n- b")
        self.assertEqual(todo.read(todo.settle("Nothing here", draft)), [("buy ink", False), ("call dara", True), ("ទិញទឹកខ្មៅ", False)])

    def test_from_every_note(self):
        self.app.request({"page": "[ ] buy ink\n[x] old"})
        self.app.request({"text": "/private Work: [ ] print the poster"})
        found = self.app.request({"text": ""})["todos"]
        self.assertEqual([x["text"] for x in found], ["buy ink", "print the poster"])
        self.assertEqual(found[1]["note"], "print the poster")
        file = next(self.store.notes.rglob("*.txt"))
        file.write_text(file.read_text(encoding="utf-8").replace("print the poster\n", "[ ] print the poster\n", 1), encoding="utf-8")  # a title that looks like one
        self.assertEqual(found[0]["key"], "")
        for x in found:
            self.assertEqual(self.app.request({"tick": x})["ticked"], x["text"])
        after = self.app.request({"text": ""})
        self.assertEqual(after["todos"], [])
        self.assertTrue(file.read_text(encoding="utf-8").startswith("[ ] print the poster\nDate:"))
        self.assertIn("[x] print the poster", file.read_text(encoding="utf-8"))
        self.assertEqual(after["page"], "[x] buy ink\n[x] old")
        self.assertIn("not there", self.app.request({"tick": {"key": "", "text": "buy ink"}})["message"])
        self.assertIn("not there", self.app.request({"tick": {"key": "gone", "text": "buy ink"}})["message"])

    def test_a_login_stays_hidden(self):
        reply = self.app.request({"page": "[ ] server pass: Zebra991"})
        self.assertNotIn("Zebra991", json.dumps(reply))
        self.assertTrue(self.app.request({"tick": reply["todos"][0]}).get("ticked"))

    def test_in_the_pdf(self):
        html = pdf.blocks_html("# Big plan\n[ ] buy\n[x] call\n1. one\n2. two\n---\n- dot\nlast words.")
        for part in ("Big plan</h2>", '<li class="open">buy</li>', '<li class="done">call</li></ul>', '<ol><li value="1">one</li>', "</ol><hr><ul><li>dot</li></ul><p>last words.</p>"):
            self.assertIn(part, html)
        self.assertEqual(html.count("<h2>"), 1)

    def test_an_arrow_in_a_list_is_no_drawing(self):
        self.assertFalse(pipeline.is_drawing(["[ ] move a -> b", "[ ] move c -> d"], False))


class BreakIn(Base):
    """What somebody would try."""
    def setUp(self):
        super().setUp()
        self.server = bar_server.make_server(self.app, "right", 0)
        self.port = self.server.server_port
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)

    def call(self, method, path, body=None, port=None, **headers):
        import http.client
        line = http.client.HTTPConnection("127.0.0.1", port or self.port, timeout=5)
        line.request(method, path, body, {k.replace("_", "-"): v for k, v in headers.items()})
        said = line.getresponse()
        data = said.read()
        line.close()
        return said, data

    def test_a_ticket_works_once(self):
        name = bar_server.ticket("right")
        self.assertEqual(self.call("GET", "/open/" + name, Host=f"evil.com:{self.port}")[0].status, 404)
        name = bar_server.ticket("right")
        first = self.call("GET", "/open/" + name)[0]
        self.assertEqual((first.status, first.getheader("Location")), (303, "/#right"))
        self.assertEqual(self.call("GET", "/open/" + name)[0].status, 404)
        self.assertEqual(self.call("GET", "/open/")[0].status, 404)

    def test_wrong_ways_in(self):
        good = {"X_Telenote_Token": "right"}
        self.assertEqual(self.call("POST", "/api", "{}", **good)[0].status, 200)
        for more in ({}, {"X_Telenote_Token": "wrong"}, {**good, "Origin": "https://evil.com"}, {**good, "Origin": "null"}, {**good, "Host": "evil.com"}):
            self.assertEqual(self.call("POST", "/api", "{}", **more)[0].status, 403)
        for path in ("/../core.py", "/%2e%2e/core.py", "/index.html", "/.env", "/open/../core.py"):
            self.assertEqual(self.call("GET", path)[0].status, 404)

    def test_only_our_scripts_run(self):
        for path in ("/", "/pen.html", "/player"):
            said = self.call("GET", path)[0]
            scripts = next(x for x in said.getheader("Content-Security-Policy").split(";") if "script-src" in x)
            self.assertIn("'sha256-", scripts)
            self.assertNotIn("unsafe", scripts)
            self.assertNotIn("Python", said.getheader("Server"))

    def test_a_phone_keeps_others_out(self):
        pens = self.app.pens
        door = pens.door = pen.Door(pens, "0123456789", "127.0.0.1")
        self.addCleanup(pens.shut)
        port = int(door.host.split(":")[1])
        ask = lambda code: self.call("POST", "/api", '{"pen": {"rev": -1}}', port, X_Telenote_Token=code)[0].status
        page = self.call("GET", "/", None, port)[0]
        self.assertIn("'sha256-", page.getheader("Content-Security-Policy"))
        self.assertEqual((ask("wrong"), ask(door.code), ask(door.code)), (403, 200, 200))
        self.assertFalse(door.welcome("192.168.1.77"))  # another device, also with the code
        for _ in range(20):
            ask("guess")
        self.assertEqual(ask(door.code), 403)

    def test_files_outside_stay_closed(self):
        outside = Path(self.tmp.name if hasattr(self, "tmp") else tempfile.gettempdir()) / "x_pass.txt"
        opened = []
        self.app.launch = opened.append
        for path in (str(outside), "/etc/passwd", str(self.store.root / "Notes" / ".." / ".." / "x.pdf"), str(self.store.root / ".draft")):
            self.assertFalse(self.app.open_file(path))
        self.assertEqual(opened, [])

    def test_names_cannot_leave_the_folder(self):
        for name in ("../../x", "..", "/etc/x", "a/../../b", "C:\\x", "~/.ssh"):
            topic, folder = self.store.new_folder(name, name)
            path = (self.store.notes / topic / folder).resolve()
            self.assertTrue(path.is_relative_to(self.store.notes.resolve()) and path != self.store.notes.resolve(), name)

    def test_more_secrets_are_hidden(self):
        block = "-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNz\nabc\n-----END OPENSSH PRIVATE KEY-----"
        for text, secret in ((block, "b3BlbnNz"), ("recovery code: 1234-abcd", "1234"), ("Seed phrase: apple river", "apple"), ("passphrase = lion", "lion"),
                             ("sk_" + "live_" + "a1B2" * 6, "a1B2"), ("x eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0In0.abcDEF123456789 y", "abcDEF"), ("hf_" + "Ab12" * 9, "Ab12")):
            clean, count = secrets_guard.redact(text, lambda: "[hidden]")
            self.assertNotIn(secret, clean)
            self.assertGreater(count, 0)
        for plain in ("pinned the poster", "the access was slow", "secretary: Dara", "recovery plan: rest", "a token of thanks"):
            self.assertEqual(secrets_guard.redact(plain, lambda: "[hidden]"), (plain, 0))

    def test_changed_notes_are_seen(self):
        self.app.request({"text": "/private Work: first words"})
        file = next(self.store.notes.rglob("*.txt"))
        text = file.read_text(encoding="utf-8")
        library.load_notes(self.store.root)[0]["title"] = "changed only here"
        self.assertNotEqual(library.load_notes(self.store.root)[0]["title"], "changed only here")
        file.write_text(text.replace("first words\n", "other words, longer\n"), encoding="utf-8")
        self.assertIn("other words", library.load_notes(self.store.root)[0]["body"])
        file.unlink()
        self.assertEqual(library.load_notes(self.store.root), [])


class ChooseFolder(Base):
    def ways(self, *scripts):
        """Pretend windows: small programs that say or fail what a real one would."""
        return mock.patch.object(picker, "_ways", lambda start: [([sys.executable, "-c", code, start], stop) for code, stop in scripts])

    def test_choosing(self):
        with self.ways(("import sys; sys.stdout.buffer.write('/x/ខ្មែរ\\n'.encode('utf-8'))", ())):
            self.assertEqual(self.app.request({"choose": "folder"}), {"chosen": "/x/ខ្មែរ"})
        with self.ways(("import sys; print('/x'); sys.exit(1)", (1,))):
            self.assertEqual(self.app.request({"choose": "folder"}), {"chosen": ""})

    def test_the_next_way_when_one_is_missing(self):
        with self.ways(("import nothing_like_this", ()), ("import sys; print(sys.argv[1])", ())):
            self.assertEqual(self.app.request({"choose": "folder"}), {"chosen": str(self.store.root)})
        with self.ways(("import nothing_like_this", ())):
            self.assertIn("problem", self.app.request({"choose": "folder"}))

    def test_you_can_write_while_it_is_open_and_it_closes_with_topnote(self):
        with self.ways(("import time; time.sleep(30)", ())):
            thread = threading.Thread(target=lambda: self.app.request({"choose": "folder"}))
            thread.start()
            while not picker._running:
                pass
            self.app.request({"page": "still writing"})
            self.assertIn("still writing", self.store.read_draft())
            self.assertIn("open already", self.app.request({"choose": "folder"})["message"])
            picker.stop()
            thread.join(10)
            self.assertFalse(thread.is_alive())


class Version(unittest.TestCase):
    def test_is_the_same_everywhere(self):
        import settings
        windows = Path(settings.__file__).resolve().parent / "windows"
        self.assertIn(f"AppVersion={settings.VERSION}\n", (windows / "setup.iss").read_text(encoding="utf-8"))
        self.assertIn(f'AssemblyVersion("{settings.VERSION}.0.0")', (windows / "TopNote.cs").read_text(encoding="utf-8"))


STROKE = {"k": "a1", "t": "pen", "c": "#1d1d1f", "w": 5, "p": [10, 20, .5, 60, 80, .9, 90, 40, .2]}


class Handwriting(Base):
    def pen(self, **wanted):
        return self.app.request({"pen": wanted})

    def write(self, *strokes):
        name = self.pen(new=True)["id"]
        self.pen(id=name, rev=-1, add=list(strokes or [STROKE]), gone=[])
        return name

    def test_lines_are_kept_and_shown(self):
        name = self.write()
        self.app.pens = pen.Pens(lambda: self.store.root / "Pen")  # TopNote was started again
        self.assertEqual(self.pen(id=name, rev=-1, add=[], gone=[])["all"][0]["p"][:3], [10, 20, .5])
        picture = self.pen(id=name, image=True)["svg"]
        self.assertIn("#1d1d1f", picture)
        self.assertNotIn("metadata", picture)

    def test_only_lines_are_taken(self):
        bad = [{**STROKE, "c": '"/><script>'}, {**STROKE, "t": "x"}, {**STROKE, "p": [1, 2]}, {**STROKE, "p": ["a", 1, 1]}, {**STROKE, "p": [float("nan"), 1, 1]},
               {**STROKE, "k": "../x"}, {}, 7, None, {**STROKE, "w": None}]
        name = self.write(*bad)
        self.assertEqual(self.pen(id=name, rev=-1, add=[], gone=[])["all"], [])
        for wrong in ("../../x", "", "0123456789.", "ABCDEF0123"):
            with self.assertRaises(ValueError):
                self.pen(id=wrong, rev=-1, add=[STROKE], gone=[])

    def test_two_screens_see_the_same(self):
        name = self.write()
        rev = self.pen(id=name, rev=-1, add=[], gone=[])["rev"]
        self.pen(id=name, rev=rev, add=[{**STROKE, "k": "b2"}], gone=["a1"])
        late = self.pen(id=name, rev=rev, add=[], gone=[])
        self.assertEqual(([s["k"] for s in late["add"]], late["gone"]), (["b2"], ["a1"]))
        self.assertEqual(self.pen(id=name, rev=late["rev"], add=[], gone=[]), {"rev": late["rev"], "add": [], "gone": [], "guest": False})

    def test_organize_keeps_it_in_its_place(self):
        a, b = self.write(), self.write()
        self.app.request({"page": f"plan\n[pen:{a}]\nlater\n[pen:{b}]"})
        note = self.end(answer("Work", "Plan", f"Summary\n- plan [pen:{a}]\n- later"))["message"]
        self.assertIn(f"\n[pen:{a}]\n", note)
        self.assertEqual((note.count(a), note.count(b)), (1, 1))  # the AI lost the second one
        self.assertNotIn("#1d1d1f", "".join(self.seen))

    def test_only_handwriting_needs_no_ai(self):
        name = self.write()
        self.app.request({"page": f"[pen:{name}]"})
        with mock.patch.object(gemini, "organize", side_effect=AssertionError("asked the AI")):
            self.assertIn(name, self.send("/end")["message"])
        self.assertEqual(self.notes()[0].parts[-3], "Handwriting")
        self.assertEqual(self.store.read_draft(), "")

    def test_it_is_in_the_pdf_and_never_in_the_chat(self):
        name = self.write()
        note = {"title": "T", "topic": "W", "when": datetime.now(), "body": f"Hello\n\n[pen:{name}]\nmore"}
        page = pdf.build_html(note, "#123456", ink=self.app.pens.svg)
        self.assertEqual((page.count('class="hand"'), page.count("[pen:")), (1, 0))
        self.assertIn('stroke="#1d1d1f"', page)
        self.assertNotIn("pen:", chat.safe(note["body"]))
        self.assertEqual([list(p)[0] for p in pipeline.parts(note["body"], {}, "")], ["text", "pen", "text"])

    def test_deleted_with_its_note(self):
        a, b = self.write(), self.write()
        self.app.request({"page": f"one\n[pen:{a}]"})
        self.end(answer("Work", "One", f"one\n[pen:{a}]"))
        self.app.request({"page": f"two\n[pen:{b}]"})
        key = self.app.note_key(self.notes()[0].relative_to(self.store.notes).as_posix())
        gone = []
        with mock.patch.object(trash, "put", lambda files: [(gone.append(Path(f).name), shutil.rmtree(f) if Path(f).is_dir() else Path(f).unlink()) for f in files]):
            self.app.request({"delete": key})
            self.assertIn(f"{a}.svg", gone)
            self.assertNotIn(f"{b}.svg", gone)
            self.send("/cancel")
        self.assertIn(f"{b}.svg", gone)

    def test_old_ones_nobody_uses_go_to_the_trash(self):
        used, left, new = self.write(), self.write(), self.write()
        self.app.request({"page": f"[pen:{used}]"})
        for name in (used, left):
            os.utime(self.store.root / "Pen" / f"{name}.svg", (1, 1))
        gone = []
        with mock.patch.object(trash, "put", gone.extend):
            self.app.tidy()
        self.assertEqual([f.stem for f in gone], [left])

    def test_the_phone_reaches_one_drawing_only(self):
        name, other = self.write(), self.write({**STROKE, "k": "secret"})
        with mock.patch.object(pen, "address", lambda: "127.0.0.1"):
            shared = self.pen(id=name, share=True)
        self.addCleanup(self.app.pens.shut)
        self.assertIn("<svg", shared["qr"])
        address, code = shared["url"].split("/#")

        def ask(body, token=code, path="/api", **headers):
            try:
                request = urllib.request.Request(address + path, json.dumps(body).encode(), {"X-Telenote-Token": token, **headers})
                with urllib.request.urlopen(request, timeout=5) as r:
                    return json.load(r)
            except urllib.error.HTTPError as e:
                return e.code
        self.assertEqual([s["k"] for s in ask({"pen": {"id": other, "rev": -1}})["all"]], ["a1"])  # it cannot choose another
        ask({"pen": {"rev": -1, "add": [{**STROKE, "k": "phone"}]}})
        seen = self.pen(id=name, rev=-1, add=[], gone=[])
        self.assertEqual(([s["k"] for s in seen["all"]], seen["guest"]), (["a1", "phone"], True))
        self.assertEqual(ask({"pen": {"share": True, "image": True, "new": True, "rev": seen["rev"]}}), {"rev": seen["rev"], "add": [], "gone": []})
        for answer_ in (ask({"pen": {}}, "wrong"), ask({"pen": {}}, Origin="http://evil.example"), ask({"pen": {}}, Host="evil.example"), ask({"pen": {}}, path="/other")):
            self.assertEqual(answer_, 403)
        self.assertEqual(ask({"text": ""}), 400)
        with self.assertRaises(urllib.error.HTTPError):
            urllib.request.urlopen(address + "/index.html", timeout=5)
        self.pen(id=name, share=False)
        with self.assertRaises(OSError):
            urllib.request.urlopen(address + "/", timeout=2)

    def test_the_code_to_scan(self):
        grid = qr.grid("http://192.168.1.5:8766/#AbCdEfGhIjKlMnOpQrStUv")
        self.assertEqual((len(grid), {len(r) for r in grid}), (33, {33}))
        self.assertEqual("".join("#" if x else "." for x in grid[0][:9]), "#######.." if not grid[0][8] else "#######.#")
        with self.assertRaises(ValueError):
            qr.grid("x" * 63)


class SigningIn(unittest.TestCase):
    def run_it(self, seen, session, ends=False):
        """The state after one try, with a pretend browser."""
        import login
        proc = mock.MagicMock()
        proc.poll.side_effect = lambda: 0 if ends else None
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(chrome_engine, "PROFILE", Path(folder) / "p"), \
                mock.patch.object(chrome_engine, "SIGNED_IN", Path(folder) / "p" / "signed-in"), mock.patch.object(chrome_engine, "has_key", False), \
                mock.patch.object(login.subprocess, "Popen", return_value=proc), mock.patch.object(login, "_through", lambda p: seen), \
                mock.patch.object(login, "_close"), mock.patch.object(login.cdp, "find_browser", lambda: "chrome"), \
                mock.patch.object(chrome_engine, "has_google_session", side_effect=session), mock.patch.object(chrome_engine, "tidy"), mock.patch.object(chrome_engine, "close_if_idle"):
            login.request("start")
            end = time.monotonic() + 5
            while login._now["state"] and time.monotonic() < end:
                time.sleep(0.02)
            self.assertTrue((Path(folder) / "p" / "Default" / "Preferences").exists())
            return login.request("state")

    def test_it_ends_by_itself(self):
        self.assertEqual(self.run_it(True, [True])["login"], "in")
        self.assertEqual(self.run_it(True, [False, True])["login"], "in")  # the browser was slow to save it

    def test_says_what_went_wrong(self):
        reply = self.run_it(False, [False], ends=True)
        self.assertEqual(reply["login"], "out")
        self.assertIn("closed before", reply["said"])

    @unittest.skipIf(os.name == "nt", "Windows looks at the window's title")
    def test_sees_the_last_page_at_once(self):
        """Not only when the browser writes its cookies, which takes up to half a minute."""
        import login
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(chrome_engine, "PROFILE", Path(folder)), mock.patch.object(login, "_old", set()):
            pages = Path(folder) / "Default" / "Sessions"
            pages.mkdir(parents=True)
            (pages / "Session_1").write_bytes(b"\x01" + login.ADDRESS.encode())
            self.assertFalse(login._through(None))  # only on the way there
            (pages / "Session_1").write_bytes(b"\x01https://www.google.com/search?hl=en&q=TopNote+is+connected&sei=1")
            self.assertTrue(login._through(None))
            login._old = login._sessions()  # from the last time
            self.assertFalse(login._through(None))

    def test_knows_the_last_page(self):
        import login
        for title in ("TopNote is connected - Google Search", "https://www.google.com/search?hl=en&q=TopNote+is+connected - Google Chrome"):
            self.assertTrue(login._last(title))
        self.assertFalse(login._last("Sign in - Google Accounts"))


class ChromeMode(unittest.TestCase):
    def test_reads_only_the_answer(self):
        prompt = chrome_engine.build_prompt('{"id": "other", "body": "x"}', [], "tn1")
        self.assertIsNone(chrome_engine.find_note(prompt, "tn1"))
        text = 'json\n{"id": "tn1", "topic": "Work", "title": "T", "body": "a\\nb", "passwords_needed": []}'
        self.assertEqual(chrome_engine.find_note(prompt + text, "tn1")["body"], "a\nb")


    def test_tries_other_words_when_google_refuses(self):
        page, asked = mock.MagicMock(), []
        page.addresses.return_value = []
        page.text.side_effect = lambda: (
            '{"id": "%s", "body": "done"}' % asked[1][1] if len(asked) > 1 and asked[0][0] != "never" else "Skip\nHere are top web results for exploring this topic:\nA site")

        @contextmanager
        def chrome():
            yield page

        with mock.patch.object(chrome_engine, "chrome_page", chrome), \
                mock.patch.object(chrome_engine, "ask", lambda p, text: asked.append((text.split()[0], text.split("(the text ")[1][:10]))):
            self.assertEqual(chrome_engine.answer(["long", "short"], print)["body"], "done")
            self.assertEqual([a[0] for a in asked], ["long", "short"])
            asked.clear()
            with self.assertRaises(net.NetError):
                chrome_engine.answer(["never", "never"], print)

    def test_a_drawing_has_more_than_one_wording(self):
        seen = []

        def answer(prompts, notify=None, limit=0):
            seen.extend(p("tn1") if callable(p) else p for p in prompts)
            return {"body": "Flow\nOrder -> Pay\nPay -> Ship", "notes": []}
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(chrome_engine, "answer", answer):
            app = App(Store(folder), {})
            self.assertEqual(app.request({"visualize": {"want": "an online order"}})["text"], "Order -> Pay\nPay -> Ship")
            self.assertEqual(len(set(seen)), 3)
            self.assertTrue(all("an online order" in p for p in seen))
            seen.clear()
            app.request({"visualize": {"want": "add a refund", "now": "Order -> Pay"}})
            self.assertEqual(len(set(seen)), 2)
            self.assertTrue(all("add a refund" in p and "Order -> Pay" in p for p in seen))
        self.assertTrue(chrome_engine.refused_in("No response available for this search", "x"))
        self.assertFalse(chrome_engine.refused_in("All good", "x"))

    def test_asks_again_when_google_is_silent(self):
        page, asked, shown = mock.MagicMock(), [], []
        page.addresses.return_value = []
        page.text.side_effect = lambda: (
            '{"id": "%s", "body": "done"}' % asked[1] if len(asked) > 1 else "thinking")

        @contextmanager
        def chrome():
            yield page

        with mock.patch.object(chrome_engine, "chrome_page", chrome), mock.patch.object(chrome_engine, "QUIET", -1), \
                mock.patch.object(chrome_engine, "show_window", shown.append), \
                mock.patch.object(chrome_engine, "ask", lambda p, text: asked.append(text.split("(the text ")[1][:10])):
            self.assertEqual(chrome_engine.organize("x", [], print)["body"], "done")
        self.assertEqual((len(asked), shown), (2, []))


class Server(Base):
    def test_only_the_bar_can_send(self):
        server = bar_server.make_server(self.app, "secret", port=0)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        base = f"http://127.0.0.1:{server.server_port}"

        def post(**headers):
            request = urllib.request.Request(base + "/api", json.dumps({"text": "hi"}).encode(), headers)
            try:
                with urllib.request.urlopen(request) as reply:
                    return reply.status
            except urllib.error.HTTPError as error:
                return error.code

        try:
            self.assertEqual(post(), 403)
            self.assertEqual(post(**{"X-Telenote-Token": "wrong"}), 403)
            self.assertEqual(post(**{"X-Telenote-Token": "secret", "Origin": "http://evil.example"}), 403)
            self.assertEqual(post(**{"X-Telenote-Token": "secret", "Host": "evil.example"}), 403)
            self.assertEqual(self.store.read_draft(), "")
            self.assertEqual(post(**{"X-Telenote-Token": "secret"}), 200)
            self.assertIn("hi", self.store.read_draft())
        finally:
            server.shutdown()
            server.server_close()

    def test_pdf_shows_the_notes_own_logins(self):
        topic, name = self.store.new_folder("Work", "Plan")
        self.store.save_note(topic, name, "Plan <b>", "Summary\nShip it.\n\nFlow\nA -> B -> C")
        self.store.add_account(topic, name, "Kaggle", "me@x.com\nZebra<991")
        self.store.add_account(topic, name)
        self.store.add_account("Work", "Another note", details="Lion55")
        note = library.load_notes(self.dir.name)[0]
        logins = self.app.logins(note)
        self.assertEqual(logins[0], ("Account 1 - Kaggle", "me@x.com\nZebra<991"))
        shown = pdf.build_html(note, "#000000", logins)
        self.assertIn("Zebra&lt;991", shown)
        self.assertIn("Not filled in yet", shown)
        self.assertNotIn("Lion55", shown)
        self.assertNotIn("<b>Plan", shown)
        self.assertIn('class="step"', shown)
        self.assertNotIn("Zebra", note["body"])  # the note itself stays clean

    def test_pdf_is_private_and_follows_its_logins(self):
        topic, name = self.store.new_folder("Work", "Plan")
        path = self.store.save_note(topic, name, "Plan", "Hello")
        file, _ = self.store.add_account(topic, name, details="Zebra991")
        action = "pdf:" + self.app.note_key(path.relative_to(self.store.notes).as_posix())
        names = lambda: sorted(p.name for p in path.parent.glob("*.pdf"))
        with mock.patch.object(pdf, "make_pdf", return_value=b"%PDF-1.4"):
            self.app.request({"action": action})
            first = path.with_name("Plan v1.pdf")
            if os.name != "nt":  # Windows has no such numbers
                self.assertEqual(first.stat().st_mode & 0o777, 0o600)
            self.app.request({"action": action})
            self.assertEqual(names(), ["Plan v1.pdf"])
            os.utime(file, (first.stat().st_mtime + 5,) * 2)  # a login was filled in later
            self.app.request({"action": action})
            self.assertEqual(names(), ["Plan v1.pdf", "Plan v2.pdf"])
            os.utime(file, (1, 1))
            path.with_name("Plan v2.pdf").write_bytes(b"%PDF-1.4")  # made before PDFs showed logins
            self.app.request({"action": action})
            self.assertEqual(len(names()), 3)
            self.app.request({"settings": {"pdf_logins": False}})
            for _ in range(2):  # turned off: one new version, without them
                self.app.request({"action": action})
            self.assertEqual(len(names()), 4)
            self.assertEqual(self.app.logins(library.load_notes(self.dir.name)[0]), [])


class Moving(Base):
    def setUp(self):
        super().setUp()
        self.other = tempfile.TemporaryDirectory()
        self.new = Path(self.other.name).resolve()
        self.old = Path(self.dir.name).resolve()
        self.app.store = self.store = Store(self.old)
        topic, name = self.store.new_folder("Work", "Plan (2)")
        self.file, number = self.store.add_account(topic, name, details="Zebra991")
        self.note = self.store.save_note(topic, name, "ផែនការ", f"Log in, {self.app.reference(self.file, number)}")
        os.utime(self.note, (1000, 1000))
        self.note.with_name("Plan (2) v1.pdf").write_bytes(b"%PDF")
        self.send("draft line")
        self.send("/account Kaggle: me Lion55")

    def tearDown(self):
        self.other.cleanup()
        super().tearDown()

    def all(self, root):
        return sorted(str(p.relative_to(root)) for p in root.rglob("*") if p.is_file())

    def go(self, chosen, **more):
        return self.app.request({"folder": str(chosen), "move": True, **more})

    def test_everything_moves(self):
        before, listed = self.all(self.old), self.app.request({})["notes"]
        asked = self.app.request({"folder": str(self.new)})
        self.assertEqual((asked["target"], self.all(self.new)), (str(self.new), []))  # only asked so far
        result = self.go(self.new)
        self.assertEqual((result["moved"], result["message"]), (str(self.new), ""))
        self.assertEqual(self.all(self.new), before)
        self.assertFalse(self.old.exists())
        self.assertEqual(result["notes"], listed)  # same notes, same keys
        moved = self.new / "Notes/Work/Plan (2)/Plan (2).txt"
        self.assertIn(f"(folder {move.shown(self.new)}/Passnotes/Work/Plan (2))", moved.read_text(encoding="utf-8"))
        self.assertNotIn(move.shown(self.old), moved.read_text(encoding="utf-8"))
        self.assertEqual(moved.stat().st_mtime, 1000)
        if os.name != "nt":
            self.assertEqual((self.new / "Passnotes/Work/Plan (2)/work_pass.txt").stat().st_mode & 0o777, 0o600)
        self.assertEqual(self.app.settings["folder"], str(self.new))
        self.send("after moving")
        self.assertIn("after moving", (self.new / ".draft").read_text(encoding="utf-8"))

    def test_a_folder_reached_through_a_link(self):
        link = self.new / "link"
        link.symlink_to(self.old)
        self.note.write_text(self.note.read_text(encoding="utf-8").replace(move.shown(self.old), move.shown(link)), encoding="utf-8")
        self.app.store = Store(link)
        (self.new / "n").mkdir()
        self.go(self.new / "n")
        text = (self.new / "n/Notes/Work/Plan (2)/Plan (2).txt").read_text(encoding="utf-8")
        self.assertIn(f"(folder {move.shown(self.new)}/n/Passnotes/", text)

    def test_a_used_folder_gets_its_own_folder_inside(self):
        (self.new / "photo.jpg").write_text("mine")
        self.assertEqual(self.go(self.new)["moved"], str(self.new / "TopNote"))
        self.assertEqual((self.new / "photo.jpg").read_text(), "mine")

    def test_bad_places_are_refused(self):
        (self.new / "a").mkdir()
        (self.new / "a" / "TopNote").mkdir()
        (self.new / "a" / "TopNote" / "mine.txt").write_text("mine")
        (self.new / "b (1)").mkdir()
        before = self.all(self.old)
        for place in [self.old, self.old / "Notes", self.new / "a", self.new / "b (1)", self.new / "missing", Path(core_folder), "relative"]:
            result = self.go(place)
            self.assertNotIn("moved", result, place)
            self.assertTrue(result["message"], place)
        self.assertEqual(self.all(self.old), before)
        self.assertEqual((self.new / "a" / "TopNote" / "mine.txt").read_text(), "mine")

    def test_a_failure_leaves_the_old_folder_complete(self):
        before = self.all(self.old)
        for what in ["move._same", "shutil.copy2", "settings.Settings.set"]:
            change = {"return_value": False} if what == "move._same" else {"side_effect": OSError(28, "No space left")}
            with mock.patch(what, **change):
                result = self.go(self.new)
            self.assertNotIn("moved", result, what)
            self.assertIn("nothing was moved", result["message"], what)
            self.assertEqual((self.all(self.old), self.all(self.new)), (before, []), what)
        self.assertEqual(self.app.store.root, self.old)

    def test_other_files_in_the_old_folder_stay(self):
        (self.old / "my own.txt").write_text("mine")
        self.go(self.new)
        self.assertEqual(self.all(self.old), ["my own.txt"])

    def test_settings_are_remembered(self):
        file = self.new / "sub" / "settings.json"
        Settings(file).set("folder", "/somewhere")
        self.assertEqual(Settings(file)["folder"], "/somewhere")
        self.assertTrue(Settings(file)["pdf_logins"])
        file.write_text('{"folder": 5, "pdf_logins": "x"')
        self.assertTrue(Settings(file)["folder"].endswith(("telenotepersonal_bot", "EC Note", "TopNote")))


if __name__ == "__main__":
    unittest.main()
