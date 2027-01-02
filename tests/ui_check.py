"""Try the whole bar with made-up notes: .venv/bin/python tests/ui_check.py [folder for pictures]
Your own notes, Chrome and the running telenote are not touched."""
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import gemini
import login
import net
import pdf
import pretend
import server
import trash
import youtube
from core import App
from storage import Store

NOTES = [
    ("Computer Vision", "Khmer OCR Model Development", "Summary\nការអភិវឌ្ឍម៉ូដែល OCR ភាសាខ្មែរ with CRNN and CTC.\n\nAction Items\n"
     "- Collect more line images\n- ពិនិត្យលទ្ធផល CER លើសំណុំតេស្ត\n\nFlow\nImage -> CRNN -> CTC -> Text"),
    ("Exams", "Upcoming IR and ML Exams", "Summary\nTwo exams next week.\n\nAction Items\n- Revise ranking and evaluation\n- Print the calculus notes"),
    ("Data Engineering", "Airflow Deadline and Power BI Dashboard", "Summary\nThe Airflow pipeline is due on Friday, and the dashboard follows "
     "one week later. Dara checks the numbers before anyone else sees them.\n\nDecisions\n- Use one table for all sales\n- Refresh every night"
     "\n\nFlow\nExtract -> Clean -> Load -> Dashboard"),
]


bins = {}  # one pretend Trash for each try


def throw_away(paths):
    next(put for root, put in bins.items() if paths and root in paths[0].resolve().parents)(paths)


trash.put = throw_away


def run(case, binary, pictures, look, results):
    with tempfile.TemporaryDirectory() as folder, tempfile.TemporaryDirectory() as other:
        store = Store(folder)
        for topic, title, body in NOTES if case != "first" else []:
            store.save_note(topic, title, title, body)
        if case == "settings":
            file, number = store.add_account("Exams", NOTES[1][1], details="me@x.com Lion55")
            path = store.notes / "Exams" / NOTES[1][1] / f"{NOTES[1][1]}.txt"
            path.write_text(path.read_text(encoding="utf-8") + f"\nAccount: see Account {number} in {file.name} (folder {file.parent})\n", encoding="utf-8")
        app = App(store, {"GEMINI_API_KEY": "test"})
        app.fail = case == "trouble"
        bins[Path(folder).resolve()] = pretend.trash(folder)
        door = server.make_server(app, "test", port=0)
        real = app.request

        if case == "login":
            at.update(login="out")

        def request(data):
            if case == "login" and "login" in data:
                return sign_in(data["login"])
            if data.get("text") == "__stop__":
                threading.Thread(target=lambda: (door.shutdown(), door.server_close())).start()
            return real(data)

        app.request = request
        threading.Thread(target=door.serve_forever, daemon=True).start()
        own = Path(folder) / f"telenote-test-{case}"  # its own name, so its own settings
        shutil.copy(binary, own)
        env = {**os.environ, "TELENOTE_URL": f"http://127.0.0.1:{door.server_port}/", "TELENOTE_TOKEN": "test", "TELENOTE_ROOT": folder, "TELENOTE_OTHER": os.path.realpath(other),
               "TELENOTE_CASE": case, "TELENOTE_PICTURES": str(pictures), "TELENOTE_LOOK": look}
        try:
            done = subprocess.run([str(own)], env=env, capture_output=True, text=True, timeout=30)
            results[case] = done.stdout + (f"FAIL  {case} stopped early\n{done.stderr[-1500:]}" if "done " not in done.stdout else "")
        except subprocess.TimeoutExpired as e:
            results[case] = (e.stdout or b"").decode() + f"FAIL  {case} took too long\n"


def tube(path, own=False, secret=False):
    time.sleep(0.2)
    if "lesson" in path:
        assert secret  # words from a note never go into your YouTube history
        words = path.split("=")[1].replace("+", " ")
        return [{"id": f"v{abs(hash(words + str(i))) % 10**10:010d}", "title": f"{words} part {i}", "by": "Teacher", "length": "12:0%d" % i, "list": False} for i in range(3)]
    if path == "/feed/playlists":
        return [{"id": "PLstudy", "title": "Study", "by": "", "length": "", "list": True}]
    names = ["ចម្រៀងខ្មែរ សម្រាប់រៀន", "Calm piano for a quiet evening with a very long name that goes on", "Lofi rain"]
    return [{"id": f"video00000{i}", "title": n, "by": "Some channel", "length": "3:4%d" % i if i < 3 else "1:42:04", "list": False}
            for i, n in enumerate(names + (["A long talk"] if "LL" in path or "RDMM" in path else []))]


failed_once = set()


at = {"login": "in", "said": ""}  # a pretend Google


def sign_in(wanted):
    if at["login"] == "open" and wanted in ("done", "cancel"):
        at.update({"login": "out", "said": "The Google window was closed before you were signed in."} if wanted == "done" else {"login": "out", "said": ""})
    if wanted in ("start", "other"):
        at.update(login="open", said="", until=time.monotonic() + (1.5 if at.get("tried") else 99), tried=True)
    if at["login"] == "open" and time.monotonic() > at["until"]:
        at.update(login="in", said="You are signed in.")
    return dict(at)


def organize(draft, folders, key, model):
    time.sleep(1.2 if "keep me" in draft else 2.5)
    if "keep me" in draft and "x" not in failed_once:
        failed_once.add("x")
        raise net.NetError("AI Mode did not give an answer in time")
    lines = [x for x in draft.split("\n") if x and not x.startswith("[")]
    return {"topic": "Exams", "title": "Friday Exam", "passwords_needed": ["portal"],
            "body": "Summary\nThe exam is on Friday.\n\nAction Items\n" + "\n".join(f"- {x}" for x in lines)}


def chat_answer(prompt, key, model):
    if "You draw simple diagrams" in prompt:
        time.sleep(1)
        if "nonsense" in prompt:
            return {"body": "I cannot draw that.", "notes": []}
        if "The drawing now:" not in prompt:
            return {"body": "Order -> Pay\nPay -> Pack\nPay -> Cancel\nPack -> Ship", "notes": []}
        return {"body": "1. Order -> Check stock\n2. Check stock -> Pay\n3. Pay → Pack\n4. Pay → Cancel\n5. Pack → Ship", "notes": []}
    if "YouTube searches" in prompt:
        time.sleep(1)
        word = next(w for w in ("ranking", "OCR", "airflow") if w in prompt.split("Note:")[-1])
        return {"body": f"1. {word} lesson\n2. {word} lesson for beginners\n3. {word} lesson examples", "notes": []}
    time.sleep(3 if "[hidden]" in prompt.split("Question:")[-1] else 1.2)
    if "fail once" in prompt.split("Question:")[-1] and "chat" not in failed_once:
        failed_once.add("chat")
        raise net.NetError("AI Mode did not give an answer in time")
    if "Khmer OCR" in prompt.split("Question:")[-1]:
        return {"body": "ម៉ូដែល OCR ភាសាខ្មែរ ត្រូវការរូបភាពបន្ទាត់បន្ថែម។", "notes": [1]}
    return {"body": "Your two exams are next week.\n\n- Revise ranking and evaluation\n- Print the calculus notes", "notes": [1]}


def main():
    pictures = Path(sys.argv[1] if len(sys.argv) > 1 else tempfile.mkdtemp(prefix="telenote-ui-"))
    pictures.mkdir(parents=True, exist_ok=True)
    gemini.organize = organize
    login.request = lambda wanted: {"login": "in", "said": ""}
    gemini.answer = chat_answer
    youtube.fetch = tube
    youtube.account = lambda: True
    pdf.make_pdf = lambda note, accent, logins, layouts=None, key="", ink=None: b"%PDF-1.4"
    with tempfile.TemporaryDirectory() as build:
        binary = Path(build) / "bar"
        sources = sorted(str(p) for p in (HERE.parent / "bar").glob("*.swift")) + [str(HERE / "ui_drive.swift")]
        subprocess.run(["swiftc", "-D", "UITEST", *sources, "-o", str(binary)], check=True)
        results = {}
        looks = {"blocks": "light", "rough": "light", "organize": "light", "find": "dark", "trouble": "dark", "first": "light", "settings": "light", "hide": "light", "motion": "light", "list": "light", "full": "light", "gallery": "light", "back": "light", "login": "light", "chat": "light", "youtube": "light", "suggest": "dark", "cover": "light", "into": "light", "rename": "light", "delete": "light", "title": "light", "draw": "light", "wild": "light", "drawnote": "light", "hidden": "light", "starts": "light", "loose": "light", "inline": "light", "ask": "light", "side": "light", "pen": "light"}
        only = os.environ.get("ONLY")  # some scenarios, like find,hide
        looks = {c: l for c, l in looks.items() if not only or c in only.split(",")}
        with ThreadPoolExecutor(6) as pool:  # more at once makes the timing checks unfair
            list(pool.map(lambda x: run(x[0], binary, pictures, x[1], results), looks.items()))
    text = "".join(results[c] for c in looks)
    print(text)
    print("Pictures:", pictures)
    print(f"{text.count('ok   ')} passed, {text.count('FAIL')} failed")
    sys.exit(1 if "FAIL" in text else 0)


if __name__ == "__main__":
    main()
