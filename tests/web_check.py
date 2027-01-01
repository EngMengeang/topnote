"""Uses the Windows and Linux window like a person would, in a hidden browser. The AI is a pretend one. Run: python tests/web_check.py [picture folder]"""
import base64
import json
import sys
import tempfile
import threading
import time
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import cdp
import chat
import chrome_engine
import login
import picker
import pretend
import server
import trash
import youtube
from core import App
from storage import Store

pictures = Path(sys.argv[1]) if len(sys.argv) > 1 else None
passed = failed = 0


def check(name, ok):
    global passed, failed
    passed, failed = passed + bool(ok), failed + (not ok)
    if not ok:
        print("FAIL ", name)


def organize(draft, folders, notify):
    return {"topic": "Work", "title": "Plan ខ្មែរ", "body": "Summary\n" + "\n".join(x for x in draft.split("\n") if x and x[0] != "["), "passwords_needed": []}


slow = {"wait": 0, "fail": False, "asked": []}


def answer(prompts, notify=None, limit=0):
    slow["asked"].append(prompts[0])
    time.sleep(slow["wait"])
    if slow["fail"]:
        return {"body": "I cannot draw that.", "notes": []}
    return {"body": "Order -> Pay -> Ship\nPay -> Cancel" if str(prompts[0]).startswith(chat.STEPS[:40]) else "It is on Monday.", "notes": [1]}


opened, video = [], {"id": "aaaaaaaaaaa", "title": "A song", "by": "Band", "length": "3:20", "list": False}
with tempfile.TemporaryDirectory() as folder, tempfile.TemporaryDirectory() as other, cdp.hidden(cdp.find_browser()) as browser, \
        mock.patch.object(chrome_engine, "organize", organize), mock.patch.object(chrome_engine, "answer", answer), \
        mock.patch.object(chrome_engine, "has_key", True), \
        mock.patch.object(youtube, "request", lambda wanted: {"account": False, "items": [video]}), \
        mock.patch.object(trash, "put", lambda paths: pretend.trash(app.store.root)(paths)), \
        mock.patch.object(youtube, "for_words", lambda words: [video]), \
        mock.patch.object(App, "open_file", lambda self, path: opened.append(path) or True), \
        mock.patch.object(App, "launch", lambda self, path: opened.append(path)):
    app = App(Store(folder), {})
    web = server.make_server(app, "secret", port=0)
    threading.Thread(target=web.serve_forever, daemon=True).start()
    page = browser.new_page()
    page.call("Emulation.setDeviceMetricsOverride", {"width": 1060, "height": 700, "deviceScaleFactor": 1, "mobile": False})
    page.call("Runtime.enable")
    page.call("Emulation.setEmulatedMedia", {"features": [{"name": "prefers-color-scheme", "value": "light"}]})
    page.goto(f"http://127.0.0.1:{web.server_port}/#secret")

    js = lambda code: page.evaluate(f"() => {{ {code} }}")

    def until(code, seconds=8):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            if js("return !!(" + code + ")"):
                return True
            time.sleep(0.05)
        return False

    def mouse(kind, x, y, clicks=1):
        page.call("Input.dispatchMouseEvent", {"type": kind, "x": x, "y": y, "button": "left", "buttons": 0 if kind == "mouseReleased" else 1, "clickCount": clicks})

    def click(at, clicks=1):
        for n in range(1, clicks + 1):
            mouse("mousePressed", *at, n)
            mouse("mouseReleased", *at, n)

    def middle(code):
        return js(f"const e = {code}; e.scrollIntoView({{block: 'nearest'}}); const r = e.getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2]")

    def drag(a, b):
        mouse("mousePressed", *a)
        for i in range(1, 9):
            mouse("mouseMoved", a[0] + (b[0] - a[0]) * i / 8, a[1] + (b[1] - a[1]) * i / 8)
        mouse("mouseReleased", *b)

    def key(name, code, **more):
        for kind in ("rawKeyDown", "keyUp"):
            page.call("Input.dispatchKeyEvent", {"type": kind, "key": name, "code": name, "windowsVirtualKeyCode": code, **more})

    typed = lambda words: page.call("Input.insertText", {"text": words})
    settle = lambda: (js("return line.then(() => drawing).then(() => line).then(() => 1)"), time.sleep(0.15))

    def shoot(name):
        if pictures:
            pictures.mkdir(exist_ok=True)
            time.sleep(.25)  # colours fade in
            (pictures / f"{name}.png").write_bytes(base64.b64decode(page.call("Page.captureScreenshot")["data"]))

    box = lambda i: middle(f"document.querySelectorAll('rect.b')[{i}]")
    draft = lambda: app.store.read_draft()

    check("opens on an empty page", until("S.parts.length === 1 && document.activeElement.tagName === 'TEXTAREA'"))
    shoot("web-empty")
    typed("meeting on Monday ប្រជុំ\npassword: Hunter2x9")
    page.enter()
    settle()
    check("saves a line", "meeting on Monday ប្រជុំ" in draft())
    check("a password is never saved", "Hunter2x9" not in draft() and "Hunter2x9" not in js("return text()"))
    typed("/")
    check("/ opens the menu", until("!$('slash').hidden && $('slash').children.length === 9"))
    shoot("web-slash")
    typed("pi")
    check("and it follows what you type", js("return $('slash').children.length === 1 && $('slash').textContent.includes('/pipeline')"))
    page.enter()
    check("/pipeline asks what to draw", until("S.open && document.activeElement.matches('.ask input')") and js("return !text().includes('/pi')"))
    typed("an online order")
    page.enter()
    check("the AI draws it", until("S.open && S.open.d.names.length === 4"))
    settle()
    ask_box = lambda: js("return document.querySelector('.ask input')?.value")
    js("document.querySelector('.ask input').focus()")
    typed("add a refund")
    empty = js("const r = document.querySelector('.pic').getBoundingClientRect(); return [r.x + 8, r.y + 8]")
    click(empty)
    page.call("Emulation.setDeviceMetricsOverride", {"width": 1000, "height": 680, "deviceScaleFactor": 1.25, "mobile": False})
    time.sleep(.3)
    page.call("Emulation.setDeviceMetricsOverride", {"width": 1060, "height": 700, "deviceScaleFactor": 1, "mobile": False})
    time.sleep(.3)
    check("your words to the AI stay after a click and a new window size", ask_box() == "add a refund")
    slow.update(wait=.6, fail=True)
    js("document.querySelector('.ask input').focus()")
    page.enter()
    check("they stay while it thinks, and it says so", js("return !!S.open.wait && document.querySelector('.ask p').textContent.includes('AI is drawing') && document.querySelector('.ask .main').textContent === 'Stop'") and ask_box() == "add a refund")
    check("and when it fails, with the reason beside them", until("!S.open.wait && document.querySelector('.ask p').textContent.includes('Try other words')") and ask_box() == "add a refund")
    slow["fail"] = False
    boxes = js("return S.open.d.names.length")
    js("document.querySelector('.ask .main').click(); document.querySelector('.ask .main').click()")
    time.sleep(.9)
    check("Stop changes nothing", js("return !S.open.wait && S.open.d.names.length") == boxes and ask_box() == "add a refund")
    js("S.parts.find(p => p.d).d.names[0] = 'Zero'; keepIt(S.open)")
    settle()
    js("document.querySelector('.ask .main').click(); S.parts[0].area.focus()")
    check("you can go on writing while the AI draws", js("return !S.open && document.activeElement === S.parts[0].area && !!document.querySelector('.ask')"))
    check("and the drawing is not lost", until("(() => { const p = S.parts.find(p => p.d); return !p.wait && p.d.names.includes('Order') && !p.d.names.includes('Zero') })()") and js("return document.activeElement === S.parts[0].area"))
    settle()
    slow["wait"] = 0
    js("const p = S.parts.find(p => p.d); S.open = p; p.asks = true; p.news = 'The AI drew it.'; draw(p)")
    check("and it is saved", "Order -> Pay" in draft())
    shoot("web-drawing")
    before = js("return S.open.d.spots")
    at = box(0)
    drag(at, (at[0] + 10, at[1] + 70))
    settle()
    after = js("return S.open.d.spots")
    check("a box moves", abs(after[0][1] - before[0][1]) > 20 and app.store.read_drawings())
    check("the others stay", all(abs(a[0] - b[0]) < .1 and abs(a[1] - b[1]) < .1 for a, b in zip(before[1:], after[1:])))
    click(box(2))
    time.sleep(.1)
    click(middle("document.querySelector('.plus')"))
    check("+ gives an arrow, not a box", js("return !!S.open.pull && S.open.d.names.length === 4"))
    names = js("return S.open.d.names")
    click(box(names.index("Cancel")))
    settle()
    check("a click on a box connects it", js("const d = S.open.d; return d.links.some(l => d.names[l[0]] !== 'Pay' && d.names[l[1]] === 'Cancel')"))
    click(box(0), 2)
    check("a double click renames", until("document.activeElement.matches('.name')", 2))
    typed("Buy")
    page.enter()
    settle()
    check("with the new name in the note", "Buy ->" in draft() and "Order" not in draft())
    links = js("return S.open.d.links.length")
    click(middle("document.querySelector('.cut')"))
    settle()
    check("the x of an arrow deletes it", js("return S.open.d.links.length") == links - 1)
    js("undo(S.open)")
    settle()
    check("undo brings it back", js("return S.open.d.links.length") == links)
    js("redo(S.open)")
    settle()
    check("redo deletes it again", js("return S.open.d.links.length") == links - 1)
    js("undo(S.open)")
    settle()
    link = js("const d = S.open.d; return d.links[0]")
    at = js("const e = document.querySelector('.wire'), m = e.getPointAtLength(e.getTotalLength() * .25), c = e.getScreenCTM(); return [m.x * c.a + c.e, m.y * c.d + c.f]")
    drag(at, (at[0] + 15, at[1] + 45))
    settle()
    check("an arrow bends where you pull it", js("return S.open.d.bends.length") == 1 and js("return S.open.d.bends[0].slice(0, 2)") == link)
    js("undo(S.open)")
    settle()
    check("and Undo makes it straight", js("return S.open.d.bends.length") == 0)
    click(box(1))
    time.sleep(.55)
    count = js("return S.open.d.names.length")
    key("Tab", 9)
    check("Tab makes the next step, ready to name", until("document.activeElement.matches('.name')") and js("return S.open.d.names.length") == count + 1)
    typed("Extra")
    page.enter()
    settle()
    check("with an arrow to it", "-> Extra" in draft())
    key("Delete", 46)
    settle()
    check("Delete removes the picked box", "Extra" not in draft() and js("return S.open.d.names.length") == count)
    at, was = box(0), js("return S.open.d.spots[0][1]")
    touch = lambda kind, *p: page.call("Input.dispatchTouchEvent", {"type": kind, "touchPoints": [{"x": x, "y": y} for x, y in p]})
    touch("touchStart", at)
    for i in range(1, 7):
        touch("touchMove", (at[0], at[1] + 8 * i))
    touch("touchEnd")
    settle()
    check("a finger moves a box too", js("return S.open.d.spots[0][1]") > was + 25)
    js("undo(S.open)")
    settle()
    js("close(); const a = S.parts[2].area; a.focus(); a.selectionStart = a.selectionEnd = 0")
    for _ in range(4):
        key("Backspace", 8, commands=["deleteBackward"])
    check("Backspace never deletes a drawing", js("return S.parts.filter(p => p.d).length") == 1)
    js("document.querySelector('.gone').click()")
    settle()
    check("the red x does", "->" not in draft())
    js("$('back').click()")
    settle()
    check("and Undo brings it back", "Buy ->" in draft())
    js("$('go').click()")
    check("organize opens the new note", until("S.cur && $('title').textContent === 'Plan ខ្មែរ' && !S.busy"))
    settle()
    check("with its drawing, where you put it", js("return S.parts.filter(p => p.d).length") == 1 and not draft() and
          abs(js("return S.parts[1].d.spots")[0][1] - js("return S.parts[1].d.spots")[1][1]) > 20)
    check("headings have the colour of the folder", js("return [...document.querySelectorAll('.ink b')].map(b => b.textContent).join().startsWith('Summary')"))
    check("the coloured words lie exactly on the typed ones", js("return S.parts.filter(p => p.area).every(p => p.area.ink.textContent === p.area.value && p.area.ink.scrollHeight <= p.area.offsetHeight + 1 && p.area.ink.clientWidth === p.area.clientWidth)"))
    shoot("web-note")
    js("const a = S.parts[0].area; a.focus(); a.selectionStart = a.value.length")
    typed("\nbring the report")
    js("document.activeElement.blur()")
    settle()
    file = next(app.store.notes.rglob("*.txt"))
    check("an edit is saved in the note", "bring the report" in file.read_text(encoding="utf-8"))
    click(middle("$('title')"))
    typed("Big plan")
    page.enter()
    settle()
    check("a click on the title renames the note", (app.store.notes / "Work" / "Big plan" / "Big plan.txt").exists() and js("return $('title').textContent") == "Big plan")
    check("the top says the folder and the note", js("return $('where').textContent") == "Work/Big plan")
    slow["wait"] = .8
    js("S.parts[S.parts.length - 1].area.focus()")
    typed("\n/pipeline a second one")
    page.enter()
    check("/pipeline with words asks the AI at once, in a saved note too", until("S.open && !!S.open.wait && S.open.want === 'a second one'"))
    key_open = js("return S.cur")
    js("fresh()")
    check("leaving the note stops it, and you are told", until("!S.cur && $('status').textContent.includes('stopped drawing')"))
    time.sleep(1)
    check("and leaves nothing behind", js("return text()") == "" and "Step" not in (app.store.notes / "Work" / "Big plan" / "Big plan.txt").read_text(encoding="utf-8"))
    slow["wait"] = 0
    js(f"load({key_open!r})")
    until(f"S.cur === {key_open!r}")
    settle()
    js("$('star').click()")
    check("a star puts it in Favorites", until("[...document.querySelectorAll('.sect')].some(x => x.textContent === 'Favorites') && $('star').classList.contains('lit')"))
    check("and the page says where its logins are now", js("return text().includes('Big plan)') && !text().includes('Plan ខ្មែរ)')"))
    js("S.dirty = S.edited = true; save()")
    settle()
    check("saving it again makes no second login", "Account 2" not in (app.store.notes / "Work" / "Big plan" / "Big plan.txt").read_text(encoding="utf-8"))
    js("$('go').click()")
    shown = until("!$('box').hidden", 20)
    settle()  # the file is opened a moment after the message
    check("a PDF is made and opened", shown and opened and opened[0].endswith("Big plan v1.pdf"))
    check("then the button says Open PDF", js("return $('go').textContent.startsWith('Open PDF')"))
    made = len(opened)
    app.store.save_note("Zoo", "Newest", "Newest", "another note")
    js("$('box').hidden = true; const a = S.parts[S.parts.length - 1].area; a.focus(); a.selectionStart = a.value.length")
    typed("\n/pdf")
    page.enter()
    until("!$('box').hidden", 20)
    settle()
    check("/pdf makes the PDF of the note you read, not of the newest", len(opened) > made and "Big plan" in opened[-1])
    js("$('box').hidden = true; askDelete(S.notes.find(n => n.title === 'Newest').key); document.querySelector('#box .danger').click()")
    time.sleep(.9)
    js("document.querySelector('#box .danger').click()")
    settle()
    js("$('box').hidden = true; $('new').click()")
    check("a new note is empty", until("!S.cur && !text()"))
    js("document.querySelector('[title=\"New note in Work\"]').click()")
    check("the folder of a rough note can be chosen", js("$('where').click(); const m = [...document.querySelectorAll('#menu button')]; const names = m.map(b => b.textContent).join(); m[0].click(); return names === 'Choose for me,Work' && $('where').textContent === 'Rough note' && $('menu').hidden"))
    js("document.querySelector('[title=\"New note in Work\"]').click()")
    settle()
    check("every button without words says what it does", js("return [...document.querySelectorAll('button')].filter(b => b.offsetParent && !b.textContent.trim() && !b.getAttribute('aria-label')).length") == 0)
    check("+ on a folder starts a note there", until("S.into === 'Work' && $('title').textContent === 'Untitled'"))
    js("load(S.notes[0].key)")
    until("S.cur && !$('throw').hidden && $('throw').textContent === 'Delete'")
    settle()
    js("$('throw').click()")
    check("delete asks first", until("!$('box').hidden && $('box').textContent.includes('Delete “Big plan”')"))
    js("document.querySelector('#box .danger').click(); document.querySelector('#box .danger').click()")
    check("and again, not fooled by a double click", js("return !$('box').hidden && $('box').textContent.includes('Are you sure')") and (app.store.notes / "Work" / "Big plan").exists())
    shoot("web-delete")
    page.enter()
    settle()
    check("Return means no", js("return $('box').hidden") and (app.store.notes / "Work" / "Big plan").exists())
    app.store.save_note("Work", "Old", "Old", "old words")
    js("$('new').click()")
    settle()
    js("askDelete(S.notes.find(n => n.title === 'Old').key); document.querySelector('#box .danger').click()")
    time.sleep(.9)
    js("document.querySelector('#box .danger').click()")
    settle()
    check("two answers delete it", not (app.store.notes / "Work" / "Old").exists() and (app.store.root / "Trashed" / "Notes" / "Work" / "Old").exists() and js("return S.notes.length") == 1)
    app.store.save_note("Trips", "One", "One", "a")
    app.store.save_note("Trips", "Two", "Two", "b")
    js("$('new').click()")
    settle()
    js("load(S.notes.find(n => n.title === 'One').key)")
    until("S.cur && $('title').textContent === 'One'")
    shoot("web-bins")
    js("localStorage.sort = 'Date'; list()")
    check("sorted by date", js("return [...document.querySelectorAll('.sect')].some(x => x.textContent === 'Today') && document.querySelectorAll('.line').length === 4"))
    shoot("web-date")
    js("document.querySelector('[title=\"Sort your notes\"]').click(); $('menu').querySelector('button').click()")
    check("a folder folds", js("fold('Trips'); const n = document.querySelectorAll('.deep').length; fold('Trips'); return n === 1 && document.querySelectorAll('.deep').length === 3"))
    js("document.querySelector('[title=\"More about the folder Trips\"]').click()")
    shoot("web-folder-menu")
    js("[...$('menu').querySelectorAll('button')].pop().click()")
    check("deleting a folder asks first", until("!$('box').hidden && $('box').textContent.includes('the folder “Trips” and its 2 notes')"))
    js("document.querySelector('#box .danger').click()")
    time.sleep(.9)
    check("and again", js("return $('box').textContent.includes('Are you sure')") and (app.store.notes / "Trips").exists())
    js("document.querySelector('#box .danger').click()")
    settle()
    check("two answers delete the folder", not (app.store.notes / "Trips").exists() and (app.store.root / "Trashed" / "Notes" / "Trips" / "Two").exists() and
          js("return S.notes.length === 1 && !S.cur && !S.into"))
    js("document.querySelector('[title=\"More about Big plan\"]').click(); [...$('menu').querySelectorAll('button')].pop().click()")
    check("deleting a note asks too, without opening it", until("!$('box').hidden && $('box').textContent.includes('Delete “Big plan”')") and js("return !S.cur"))
    js("[...document.querySelectorAll('#box .go button')].pop().click()")
    key("k", 75, modifiers=2)
    check("Ctrl+K opens the search", until("!$('finder').hidden && document.activeElement === $('find')"))
    typed("report")
    check("search finds words in notes", until("S.found && S.found.length === 1 && $('hits').querySelectorAll('.row').length === 1"))
    shoot("web-search")
    js("$('find').value = 'zzz'; $('find').oninput()")
    check("or nothing", until("S.found && !S.found.length"))
    js("$('find').value = 'report'; $('find').oninput()")
    until("S.found && S.found.length === 1")
    page.enter()
    check("Enter opens it", until("S.cur && $('title').textContent === 'Big plan' && $('finder').hidden"))
    js("fresh()")
    settle()
    js("tab('chat')")
    check("Chat has questions to start with", js("return $('said').querySelectorAll('.row').length === 3"))
    typed("when is it?")
    page.enter()
    check("chat answers", until("$('said').textContent.includes('It is on Monday.')"))
    shoot("web-chat")
    wide = js("return $('aside').offsetWidth")
    at = middle("$('grip')")
    drag(at, (at[0] + 90, at[1]))
    time.sleep(.1)
    check("the side can be made wider", js("return $('aside').offsetWidth") > wide + 70)
    js("$('grip').ondblclick(); $('side').click()")
    check("or hidden, with its buttons still there", js("return $('aside').hidden && !!$('show').offsetParent"))
    js("$('show').click(); $('help').click()")
    check("help opens", js("return !$('box').hidden && $('box').textContent.includes('/account')"))
    shoot("web-help")
    js("$('box').hidden = true")
    js("tab('tube')")
    check("YouTube lists videos", until("document.querySelectorAll('.video').length === 1"))
    shoot("web-youtube")
    js("play({id: 'wrong', title: 'Not a video'})")
    check("a video that is gone says so", until("$('screen').textContent.includes('not on YouTube any more') && !$('screen').querySelector('button, iframe')"))
    js("play({id: 'aaaaaaaaaaa', title: 'A song'})")
    check("every video can also play in a small window", js("return !$('controls').hidden && $('popout').getAttribute('aria-label') === 'Play in a small window'"))
    js("window.kept = $('screen').querySelector('iframe'); $('bigger').click()")
    check("a video can be big on the page, without starting again", js("return $('screen').offsetWidth > 560 && $('screen').querySelector('iframe') === kept"))
    js("$('bigger').click(); S.queue = [{id: 'aaaaaaaaaaa', title: 'A song'}, {id: 'bbbbbbbbbbb', title: 'Two'}]; playingNow(); dispatchEvent(new MessageEvent('message', {source: kept.contentWindow, data: {video: 'aaaaaaaaaaa', what: 'state', number: 0}}))")
    check("the next one follows by itself", js("return S.video.id === 'bbbbbbbbbbb' && $('playing').textContent === 'Two'"))
    js("$('prev').click()")
    js("const f = $('screen').querySelector('iframe'); dispatchEvent(new MessageEvent('message', {source: f.contentWindow, data: {video: 'aaaaaaaaaaa', what: 'error', number: 150}}))")
    check("a video only for YouTube opens in a small window", js("let asked; const real = window.open; window.open = (...a) => { asked = a; return null }; $('screen').querySelector('button').click(); window.open = real; return asked[0] === 'https://www.youtube.com/watch?v=aaaaaaaaaaa'"))
    shoot("web-only-youtube")
    js("stopVideo()")
    js("$('suggest').click()")
    check("no videos are suggested for an empty page", js("return localStorage.suggest === '1' && S.tubeDo !== 'note'"))
    js("S.parts[0].area.value = 'exam about pipelines tomorrow'; S.dirty = true; suggestNow()")
    check("videos are suggested for the note", until("S.tubeDo === 'note' && document.querySelectorAll('.video').length === 1"))
    js("$('suggest').click(); S.parts[0].area.value = ''; S.dirty = true; return save()")
    settle()
    pick = lambda name: js(f"[...document.querySelectorAll('.card')].find(c => c.textContent.endsWith({json.dumps(name)})).click()")
    colour = lambda: js("return getComputedStyle(document.querySelector('main')).backgroundColor + getComputedStyle(document.body).backgroundColor")
    js("tab('notes'); $('gear').click()")
    check("settings open", until("!$('prefs').hidden && $('prefs').textContent.includes('Notes folder')"))
    check("with the same ready looks as the Mac", js("return [...document.querySelectorAll('.card')].map(c => c.lastChild.textContent).join()") == "Auto,Simple,Classic,Milk,Meadow,Blossom,Blueprint,Dusk,Forest,Midnight,More looks…")
    check("the folder is chosen in the computer's own window", js("return !$('prefs').querySelector('input.field') && $('move').textContent === 'Change…'"))
    shoot("web-settings-light")
    pick("Blueprint")
    check("one click changes the whole look", js("return document.body.isConnected && now().name === 'Blueprint' && $('prefs').querySelector('[aria-pressed=true]').textContent.endsWith('Blueprint')") and "rgb(242, 248, 253)" in colour())
    js("localStorage.autoLook = 1; use(READY[0]); [...document.querySelectorAll('.card')][0].click()")
    check("Auto follows the day", js("return localStorage.autoLook === '1' && ['Milk', 'Forest'].includes(now().name)"))
    pick("Classic")
    pick("More looks…")
    check("all 25 looks, 5 papers and 6 letters", js("return document.querySelectorAll('.card').length") == 36)
    at = middle("[...document.querySelectorAll('.card')].find(c => c.textContent.endsWith('Espresso'))")
    page.call("Input.dispatchMouseEvent", {"type": "mouseMoved", "x": at[0], "y": at[1]})
    check("pointing at one shows it first", until("document.querySelector('.doing b').textContent === 'Espresso'") and js("return now().name === 'Classic'"))
    shoot("web-looks")
    pick("Notebook")
    check("and Undo goes back", js("const n = now().name; [...document.querySelectorAll('.doing button')].find(b => b.textContent === 'Undo').click(); return n === 'Notebook' && now().name === 'Classic'"))
    for look in ("Notebook", "Midnight", "Meadow", "Blueprint"):
        js(f"use(READY.find(r => r.name === {json.dumps(look)})); leave(); S.parts[0].area.value = 'exam ir ml tomorrow 8am\\n- buy ink\\nប្រជុំនៅថ្ងៃច័ន្ទ'; paint()")
        check(f"{look} on the page", js("const a = S.parts[0].area; return a.sheet.offsetHeight > 400 && getComputedStyle(a).fontFamily === getComputedStyle(a.ink).fontFamily && a.ink.textContent === a.value && a.clientWidth === a.ink.clientWidth"))
        shoot("web-look-" + look)
    js("S.parts[0].area.value = ''; use(READY[0]); $('gear').click()")
    until("!$('prefs').hidden")
    js("const c = document.createElement('canvas'); c.width = 3000; c.height = 1500; const g = c.getContext('2d'), f = g.createLinearGradient(0, 0, 3000, 1500); f.addColorStop(0, '#ff9ad5'); f.addColorStop(1, '#3f7cff'); g.fillStyle = f; g.fillRect(0, 0, 3000, 1500); c.toBlob(b => setPicture(b))")
    check("your own picture behind the page", until("localStorage.picture && getComputedStyle(document.querySelector('main')).backgroundImage.includes('data:image/jpeg') && $('prefs').querySelector('.opt img')?.naturalWidth === 1920"))
    shoot("web-picture")
    js("[...$('prefs').querySelectorAll('button')].find(b => b.textContent === 'Reset the look').click()")
    check("Reset removes it", js("return !localStorage.picture && !$('prefs').querySelector('.opt img') && now().name === 'Simple'"))
    js("[...$('prefs').querySelectorAll('button')].find(b => b.textContent === 'Show the folder').click()")
    time.sleep(.2)
    check("the folder can be shown", opened[-1] == app.store.root)
    new = Path(other) / "My ឯកសារ"
    new.mkdir()
    chosen = mock.patch.object(picker, "choose", lambda start: {"chosen": str(new)})
    chosen.start()
    js("$('move').click()")
    check("then it asks before it moves", until("$('box').textContent.includes('Move all your notes')") and not list(new.iterdir()))
    js("document.querySelector('#box .main').click()")
    check("and moves them", until("$('box').textContent.includes('now in')") and (new / "Notes" / "Work" / "Big plan" / "Big plan.txt").exists() and app.store.root.samefile(new))
    chosen.stop()
    with mock.patch.object(picker, "choose", lambda start: {"chosen": ""}):
        until("$('move') && $('prefs').textContent.includes('My ឯកសារ')")
        js("$('move').click()")
        time.sleep(.3)
        check("Cancel changes nothing", js("return !$('prefs').hidden && !$('move').disabled") and app.store.root.samefile(new))
    at = {"login": "out", "said": ""}

    def pretend_login(wanted):
        at["login"] = {"start": "open", "done": "in", "cancel": "out"}.get(wanted, at["login"])
        return dict(at)
    with mock.patch.object(login, "request", pretend_login):
        js("$('box').hidden = true; leave(); signIn()")
        check("asks to sign in", until("helloOpen() && $('hello').textContent.includes('Sign in with Google')"))
        shoot("web-sign-in")
        js("$('hello').querySelectorAll('button')[1].click()")
        check("Later lets you write", js("return !helloOpen()"))
        js("needs('Sign in to Google first. Your draft is kept.')")
        until("helloOpen()")
        js("$('hello').querySelector('.main').click()")
        check("says that the browser is open", until("$('hello').querySelectorAll('li').length === 3 && $('hello').textContent.includes('Show the Google window')"))
        shoot("web-sign-in-open")
        at.update(login="out", said="The Google window was closed before you were signed in.")
        check("says what went wrong, and offers to try again", until("$('hello').textContent.includes('Not signed in yet') && $('hello').textContent.includes('was closed') && $('hello').querySelector('.main').textContent === 'Try again'"))
        shoot("web-sign-in-again")
        js("$('hello').querySelector('.main').click()")
        until("$('hello').dataset.at === 'open'")
        at["login"] = "in"
        check("sees by itself that you are in", until("$('hello').textContent.includes('You are signed in')"))
        js("$('hello').querySelector('.main').click()")
        check("and lets you write", js("return !helloOpen() && !S.signing"))
        js("settings()")
        until("inPrefs()")
        check("Settings has the account", js("return $('prefs').textContent.includes('Use another account')"))
    js("[...$('prefs').querySelectorAll('.pair button')].find(b => b.textContent === 'Dark').click()")
    js("$('box').hidden = true")
    shoot("web-settings")
    js("leave()")
    js("const a = S.parts[0].area; a.focus()")
    typed("<img src=x onerror=document.title='bad'> last words")
    page.goto("about:blank")
    time.sleep(.4)
    check("closing the window saves the last words", "last words" in draft())
    page.goto(f"http://127.0.0.1:{web.server_port}/#secret")
    until("S.parts.length")
    check("and they come back, as plain text", js("return text().includes('last words') && document.title === 'TopNote'"))
    check("and can be thrown away", js("return !$('throw').disabled"))
    page.call("Emulation.setDeviceMetricsOverride", {"width": 640, "height": 480, "deviceScaleFactor": 1, "mobile": False})
    time.sleep(.2)
    check("fits a small window", js("return document.documentElement.scrollWidth <= innerWidth"))
    shoot("web-small")
    errors = [e["params"]["exceptionDetails"].get("exception", {}).get("description", "?") for e in browser.events if e["method"] == "Runtime.exceptionThrown"]
    check(f"no errors in the page {errors[:2]}", not errors)
    web.shutdown()
print(f"{passed} passed, {failed} failed")
sys.exit(bool(failed))
