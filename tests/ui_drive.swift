// Presses real keys and buttons in the bar, checks the result, and takes pictures of its window.
// Only built by tests/ui_check.py, never part of the real bar.
import SwiftUI

func drive(_ bar: Bar) {
    setlinebuf(stdout)
    let environment = ProcessInfo.processInfo.environment
    let model = bar.model!, panel = bar.panel!, page = model.page
    let root = URL(fileURLWithPath: environment["TELENOTE_ROOT"]!), pictures = environment["TELENOTE_PICTURES"]!
    let name = environment["TELENOTE_CASE"]!
    NSApp.appearance = NSAppearance(named: environment["TELENOTE_LOOK"] == "dark" ? .darkAqua : .aqua)
    var opened: [String] = []
    model.openFile = { opened.append(($0 as NSString).lastPathComponent) }

    func wait(_ seconds: Double = 0.25) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
    func settle() {
        wait(0.1)
        let end = Date().addingTimeInterval(8)
        while !model.idle && Date() < end { wait(0.05) }
        wait(0.1)
    }
    func check(_ what: String, _ ok: Bool) { print(ok ? "ok   " : "FAIL ", name, "-", what) }
    // macOS ends an undo step after every real key. Simulated keys need help with it.
    var steps = false
    func step(_ work: () -> Void) {
        guard steps, let undo = page.undoManager else { return work() }
        undo.groupsByEvent = false
        undo.beginUndoGrouping(); work(); undo.endUndoGrouping()
    }
    func key(_ text: String, _ code: UInt16 = 0, _ flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
        if flags.contains(.command) { _ = panel.performKeyEquivalent(with: event) } else { step { panel.sendEvent(event) } }
        wait(0.01)
    }
    func type(_ text: String) { text.forEach { key(String($0)) } }
    func enter() { key("\r", 36); settle() }
    func escape() { key("\u{1b}", 53); wait() }
    func up() { key("\u{F700}", 126); settle() }
    func down() { key("\u{F701}", 125); settle() }
    func command(_ text: String) { key(text, 0, .command); settle() }
    func picture(_ title: String) {
        wait(0.35)
        let view = panel.contentView!
        let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: image)
        try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(pictures)/\(name)-\(title).png"))
    }
    func read(_ path: String) -> String { (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? "" }
    func everything(_ folder: String) -> String {
        let files = FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil)!
        return files.compactMap { $0 as? URL }.filter { $0.pathExtension == "txt" }.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined()
    }
    func caretToEnd() { page.setSelectedRange(NSRange(location: (page.string as NSString).length, length: 0)); settle() }
    func openTitled(_ title: String) { model.openNote(model.notes.first { $0.title == title }!.key); settle() }

    func press(_ name: String, _ times: Int = 1) {  // a real click on the button with this name
        guard let frame = spots[name] else { return check("there is a button “\(name)”", false) }
        let at = NSPoint(x: frame.midX, y: panel.frame.height - frame.midY)
        for n in 1...times { for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            panel.sendEvent(NSEvent.mouseEvent(with: kind, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: n, pressure: 1)!); wait(0.05)
        } }
        wait(0.45)
    }

    let cases: [String: () -> Void] = [
        "blocks": {
            type("/tod"); check("/ has to-do lists", model.slash.first?.name == "/todo"); enter()
            type("buy ink"); enter(); type("call Dara"); enter(); enter()
            check("a to-do list continues, and an empty one ends it", page.string == "[ ] buy ink\n[ ] call Dara\n")
            for c in ["-", " ", "[", "]", " "] { type(c) }; type("ទិញទឹកខ្មៅ"); enter(); enter()
            check("[] and a space make one too", page.string.hasSuffix("\n[ ] ទិញទឹកខ្មៅ\n"))
            type("1. open"); enter(); type("close"); enter(); enter()
            type("/h1 Plan"); enter(); enter(); type("## Small"); enter(); type("/div"); enter(); type("the end")
            check("numbers, headings and a line", page.string.hasSuffix("1. open\n2. close\n# Plan\n## Small\n---\nthe end"))
            enter(); settle(); picture("page")
            let box = page.tickBoxes()[1], at = page.convert(NSPoint(x: box.midX, y: box.midY), to: nil)
            page.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: at, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!); settle()
            check("a click ticks it, and it is saved", page.string.contains("[x] call Dara") && read(".draft").contains("[x] call Dara"))
            check("the cursor stays", page.selectedRange().location == (page.string as NSString).length)
            check("the side shows what is open", model.todos.map(\.text) == ["buy ink", "ទិញទឹកខ្មៅ"])
            press("Done: buy ink"); settle(); check("the box at the side ticks it on the page", page.string.hasPrefix("[x] buy ink") && model.todos.count == 1); picture("ticked")
            page.setSelectedRange(NSRange(location: 2, length: 0)); _ = panel.shortcut("\r", true); settle()
            check("⇧⌘Return opens it again", page.string.hasPrefix("[ ] buy ink") && model.todos.count == 2)
            openTitled("Upcoming IR and ML Exams"); press("Done: buy ink"); settle()
            check("also while you read another note", read(".draft").contains("[x] buy ink") && model.todos.count == 1 && model.current != nil)
            caretToEnd(); enter(); type("[ ] bring the card"); enter(); settle(); check("a finished note has to-dos too", model.todos.contains { $0.text == "bring the card" && !$0.key.isEmpty }); picture("note")
            press("todo:ទិញទឹកខ្មៅ"); settle()
            check("the words open the place", model.current == nil && (page.string as NSString).substring(to: page.selectedRange().location).hasSuffix("ទិញទឹកខ្មៅ"))
            for name in ["Midnight", "Blueprint"] { model.style.use(Ready.all.first { $0.name == name }!); wait(0.2); picture(name) }
            model.resetLook()
        },
        "rough": {
            type("meeting with Dara"); check("a line being typed is not sent", read(".draft").isEmpty)
            enter(); check("Return saves", read(".draft").contains("meeting with Dara"))
            enter(); type("- buy ink"); enter(); type("paper"); enter(); enter()
            check("lists continue, and an empty bullet ends them", page.string == "meeting with Dara\n\n- buy ink\n- paper\n")
            type("server pass: Zebra991")
            check("a half typed password is not sent", !read(".draft").contains("server pass"))
            enter()
            check("password is hidden on the page, blank lines stay", page.string == "meeting with Dara\n\n- buy ink\n- paper\nserver pass: [password hidden]\n")
            check("password is not in the draft file", !read(".draft").contains("Zebra"))
            check("the user is told", model.status.contains("password"))
            command("z"); check("undo cannot bring it back", !page.string.contains("Zebra"))
            caretToEnd(); type("oops"); command("z"); check("undo works", !page.string.contains("oops"))
            caretToEnd(); type("/ac"); picture("menu")
            check("menu filters", model.slash.map(\.name) == ["/account"])
            enter(); type("Kaggle: me@x.com Lion55"); picture("login"); enter()
            check("login is kept apart", page.string.hasSuffix("[account saved]\n") && !read(".draft").contains("Lion55"))
            type("ប្រជុំពិនិត្យម៉ូដែល នៅថ្ងៃច័ន្ទ"); enter(); picture("page")
            let start = NSRange(location: 0, length: 1), last = NSRange(location: (page.string as NSString).range(of: "ប្រជុំ").location, length: 1)
            func base(_ at: Int) -> CGFloat { let l = page.layoutManager!, g = l.glyphIndexForCharacter(at: at); return l.lineFragmentRect(forGlyphAt: g, effectiveRange: nil).minY + l.location(forGlyphAt: g).y }
            check("Khmer stands on its line like English", abs(base(last.location) - base(0) - 6 * page.line) < 1)
            do {
                let l = page.layoutManager!; var g = 0, off = 0
                while g < l.numberOfGlyphs { var r = NSRange(); let f = l.lineFragmentRect(forGlyphAt: g, effectiveRange: &r); if abs(f.height - page.line) > 0.1 { off += 1 }; g = NSMaxRange(r) }
                check("every line is one rule tall, Khmer too", off == 0 && abs(l.extraLineFragmentRect.minY - 7 * page.line) < 1)
            }
            type("last words"); page.setSelectedRange(NSRange(location: 0, length: 0)); settle()
            check("leaving a line saves it", read(".draft").contains("last words"))
            caretToEnd(); type(" more"); escape(); settle()
            check("Esc closes and saves", !model.open && read(".draft").contains("last words more"))
            wait(0.3); picture("pill"); bar.set(open: true); wait()
            check("the cursor is on the page when opened again", panel.firstResponder === page)
            check("text is there when opened again", page.string.contains("last words more"))
            command("a"); key("\u{7f}", 51); settle(); check("erasing all empties the draft", read(".draft").isEmpty)
        },
        "organize": {
            type("exam on friday"); enter(); type("bring calculator"); key("\r", 36, .command)
            wait(0.4); check("shows that it is working", model.working != nil && !page.isEditable); picture("waiting")
            check("still working", model.working != nil); escape(); check("Esc closes while it works", !model.open && model.working != nil); wait(0.4); picture("pill-working")
            let end = Date().addingTimeInterval(8); while model.working != nil && Date() < end { wait(0.05) }
            settle(); picture("pill-ready"); bar.set(open: true); wait()
            check("the finished note is on the page", model.note?.title == "Friday Exam" && page.string.hasPrefix("Summary"))
            check("the AI got the unsaved last line", page.string.contains("bring calculator"))
            check("the draft is empty", read(".draft").isEmpty && model.draft.isEmpty); picture("review")
            page.clicked(onLink: "exams_pass.txt", at: 0)
            check("a login reference opens its file", opened == ["exams_pass.txt"])
            command("\r"); check("PDF is made and opened", opened.last == "Friday Exam v1.pdf" && model.note?.hasPDF == true)
            check("an alert says the PDF is open", model.message?.good == true && model.message!.text.contains("Friday Exam v1.pdf")); picture("pdf-alert")
            model.message?.buttons.first?.1(); check("Open again opens it again", opened.filter { $0 == "Friday Exam v1.pdf" }.count == 2)
            escape(); check("Esc closes the alert, not the note", model.message == nil && model.open)
            caretToEnd(); enter(); type("added by hand"); enter()
            check("a finished note saves by itself", everything("Notes").contains("added by hand"))
            type("wifi pass: Tiger77"); enter()
            check("password in a finished note is moved", !everything("Notes").contains("Tiger77") && page.string.contains("Account 2 in exams_pass.txt"))
            type("tail"); openTitled("Airflow Deadline and Power BI Dashboard")
            check("switching saves the last line", everything("Notes").contains("- tail")); picture("flow")
            check("the edited note got a new PDF", FileManager.default.fileExists(atPath: root.path + "/Notes/Exams/Friday Exam/Friday Exam v2.pdf"))
            let old = everything("Notes"); command("n")
            check("⌘N gives an empty rough page", model.current == nil && page.string.isEmpty)
            type("next idea"); enter(); openTitled("Friday Exam"); command("n")
            check("the rough note waits for you", page.string == "next idea\n" && everything("Notes") == old)
            type("/private Work: salary talk"); enter()
            check("/private files it without AI", model.note?.topic == "Work" && read(".draft").contains("next idea"))
        },
        "find": {
            picture("home"); command("f"); wait()
            type("airflow"); settle(); wait()
            check("typing goes to the search box", model.query == "airflow" && page.string.isEmpty)
            check("search looks inside notes", model.listed.map(\.title) == ["Airflow Deadline and Power BI Dashboard"])
            picture("search"); key("\r", 36); settle()
            check("Return opens the result", model.note?.title == "Airflow Deadline and Power BI Dashboard")
            model.query = "e"; settle(); command("f"); wait(); let first = model.highlighted; down()
            check("arrows move", model.highlighted != first && model.highlighted != nil); up(); check("and back", model.highlighted == first)
            model.query = "banana"; settle(); picture("nothing"); check("nothing found", model.listed.isEmpty)
            escape(); check("Esc clears the search first", model.query.isEmpty && model.open)
            model.byFolder = true; settle()
            check("folders are in order", model.groups.map(\.name) == ["Computer Vision", "Data Engineering", "Exams"]); picture("folders")
            command("n"); type("/find calculus"); enter(); check("/find fills the search box", model.query == "calculus" && page.string.isEmpty)
            escape(); escape(); check("Esc clears the words, then closes the search", model.query.isEmpty && !model.finding && model.open)
            model.setStar(model.notes[1]); settle(); check("a star puts a note in Favorites", model.notes.filter(\.star).count == 1); picture("star")
            press("Folder Exams"); check("a folder closes", model.folded == ["Exams"]); picture("folded"); press("Folder Exams"); check("and opens", model.folded.isEmpty)
            type("/help"); enter(); check("/help", model.help); picture("help"); escape()
            check("Esc closes help, not the bar", !model.help && model.open)
            for _ in 0..<4 { command("=") }; openTitled("Khmer OCR Model Development"); picture("big")
            check("text size", abs(model.zoom - 1.4) < 0.01); command("0"); check("normal size", model.zoom == 1)
            for _ in 0..<3 { command("-") }; picture("small")
        },
        "trouble": {
            type("keep me"); enter(); command("\r"); wait(1.5); settle(); picture("failed")
            check("AI failure keeps the text", model.message != nil && page.string == "keep me\n" && page.isEditable && read(".draft").contains("keep me"))
            model.message?.buttons.first?.1(); wait(2.2); settle()
            check("Try again works", model.note?.title == "Friday Exam")
            command("n"); type("/nope text"); enter()
            check("an unknown command is not erased", page.string == "/nope text" && model.message != nil); escape()
            command("a"); key("\u{7f}", 51); type("junk"); enter(); type("/cancel"); enter()
            check("throwing away asks first", read(".draft").contains("junk") && model.message != nil); picture("ask")
            model.message?.buttons.first?.1(); settle(); check("then it is gone", read(".draft").isEmpty && page.string.isEmpty)
            openTitled("Friday Exam"); caretToEnd(); type(" precious")
            model.send(["text": "__stop__"]) { _ in }; settle(); wait(0.6)
            command("n"); wait(0.5); picture("offline")
            check("text can be rescued when the program is gone", model.message?.text.contains("Copy your text") == true)
            command("n"); type("still typing"); enter(); wait(0.3)
            check("the page keeps your text", page.string.contains("still typing") && model.dirty)
        },
        "first": {
            check("the cursor is the one in the logo", page.insertionPointColor == Logo.cursor)
            try? NSBitmapImageRep(data: Logo.menuIcon.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: pictures + "/menu-icon.png"))
            picture("empty"); check("no notes yet", model.notes.isEmpty)
            check("empty note is not sent to the AI", { command("\r"); return model.working == nil }())
            panel.setContentSize(NSSize(width: 700, height: 400)); type("/"); picture("smallest"); check("menu opens", model.slash.count == 16)
            down(); down(); check("arrows choose", model.slashIndex == 2); escape(); check("Esc closes only the menu", model.slash.isEmpty && model.open)
            let area = panel.screen!.visibleFrame, edges = bar.edges
            let start = NSRect(x: area.midX.rounded() - 380, y: area.midY.rounded() - 250, width: 760, height: 500)
            var hand = NSPoint.zero; edges.mouse = { hand }
            func pull(_ at: NSPoint, _ dx: CGFloat, _ dy: CGFloat) -> NSRect {  // a real press goes to whatever is under it
                panel.setFrame(start, display: true); wait(0.03); hand = .zero
                func send(_ kind: NSEvent.EventType) {
                    panel.sendEvent(NSEvent.mouseEvent(with: kind, location: at, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                                                       context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
                }
                send(.leftMouseDown); hand = NSPoint(x: dx / 2, y: dy / 2); send(.leftMouseDragged)
                hand = NSPoint(x: dx, y: dy); send(.leftMouseDragged); send(.leftMouseUp); wait(0.03)
                return panel.frame
            }
            let w = start.width, h = start.height
            let spots: [(String, NSPoint, CGFloat, CGFloat)] = [
                ("left", NSPoint(x: 3, y: h / 2), -1, 0), ("right", NSPoint(x: w - 3, y: h / 2), 1, 0),
                ("top", NSPoint(x: w / 2, y: h - 3), 0, 1), ("bottom", NSPoint(x: w / 2, y: 3), 0, -1),
                ("top left", NSPoint(x: 7, y: h - 7), -1, 1), ("top right", NSPoint(x: w - 7, y: h - 7), 1, 1),
                ("bottom left", NSPoint(x: 7, y: 7), -1, -1), ("bottom right", NSPoint(x: w - 7, y: 7), 1, -1)]
            for (side, at, x, y) in spots {
                func wanted(_ d: CGFloat) -> NSRect {
                    NSRect(x: start.minX + (x < 0 ? -d : 0), y: start.minY + (y < 0 ? -d : 0), width: w + (x == 0 ? 0 : d), height: h + (y == 0 ? 0 : d))
                }
                let bigger = pull(at, x * 40, y * 40), smaller = pull(at, x * -20, y * -20)
                check("resize from \(side)", bigger == wanted(40).integral && smaller == wanted(-20).integral)
            }
            let tiny = pull(NSPoint(x: 7, y: 7), 900, 900)
            check("never smaller than the smallest size", tiny.size == panel.minSize && tiny.maxX == start.integral.maxX && tiny.maxY == start.integral.maxY)
            let kept = pull(spots[7].1, 40, -40).size; model.close(); wait(0.5)
            check("the closed pill has no edges", edges.side(at: NSPoint(x: 3, y: 10)).isEmpty)
            bar.set(open: true); wait(0.4); check("the new size is remembered", panel.frame.size == kept)
            check("the page and close button are not covered", edges.side(at: NSPoint(x: 200, y: 200)).isEmpty
                && edges.side(at: NSPoint(x: panel.frame.width - 24, y: panel.frame.height - 24)).isEmpty)
            picture("resized")
        },
        "settings": {
            let style = model.style, other = URL(fileURLWithPath: environment["TELENOTE_OTHER"]!)
            type("a rough line"); command(","); picture("page")
            check("⌘, opens the settings and saves the page", model.settings && read(".draft").contains("a rough line"))
            check("it shows where notes are", model.folder == root.path && model.pdfLogins)
            let text = page.string; type("xyz"); check("keys do not reach the page behind", page.string == text)
            command("\r"); check("⌘Return does nothing here", model.working == nil)
            for paper in Paper.all { style.paper = paper; wait(0.05); check("page colour \(paper.name)", Theme.sheet == paper.sheet) }
            for one in Ready.all {
                style.use(one); wait(0.05)
                check("ready-made look \(one.name)", style.ready == one && Theme.sheet == Paper.named(one.paper).sheet && page.lines == one.lines && page.letters == one.letters)
                if ["Milk", "Blueprint", "Forest", "Midnight"].contains(one.name) { picture("look-" + one.name); model.showSettings(false); picture("page-" + one.name); model.showSettings(true) }
            }
            check("a look stays after a restart", Style().ready == Ready.all.last && !Style().auto)
            check("Auto knows the time", [0, 4, 5, 12, 17, 18, 23].map { Ready.at($0).name } == ["Forest", "Forest", "Milk", "Milk", "Milk", "Forest", "Forest"])
            style.followDay(8); check("Auto starts at once", style.auto && style.ready?.name == "Milk")
            style.checkDay(18); wait(0.1); check("Auto changes later", style.auto && style.ready?.name == "Forest" && Style().auto); picture("look-auto")
            style.lines = .plain; check("your own choice turns Auto off", !style.auto && style.lines == .plain)
            style.checkDay(8); check("and it stays off", style.lines == .plain && style.paper.name == "Forest")
            check("your text is still there", page.string == text); model.resetLook(); model.message = nil
            model.showSettings(false); model.changeZoom(0.1); let kept = page.string
            page.show("exam ir ml tomorrow 8am room 204\nask dara about dataset, she has new one\n- buy ink\n- fix login bug before friday\n\nប្រជុំពិនិត្យម៉ូដែល នៅថ្ងៃច័ន្ទ\nត្រូវរៀនខ្មែរ OCR ឱ្យចប់ ស្អែកព្រឹក\nserver down again?? check logs", caret: 0); caretToEnd()
            check("the rough text is small", abs(page.font!.pointSize - 13 * 1.1) < 0.1 && page.line == 28)
            style.use(Ready.all[6]); picture("messy-forest"); style.use(Ready.all[1]); picture("messy-milk")
            page.show("", caret: 0); picture("messy-empty"); page.show(kept, caret: 0); model.resetZoom(); model.resetLook(); model.message = nil; model.showSettings(true)
            style.look = .dark; wait(); check("dark theme", isDark(panel.effectiveAppearance)); picture("dark")
            style.look = .light; wait(); check("light theme", !isDark(panel.effectiveAppearance))
            let size = page.font!.pointSize
            model.changeZoom(0.1); check("text size", page.font!.pointSize > size); model.resetZoom()
            style.paper = Paper.all[1]; style.letters = .book; style.lines = .grid
            escape(); check("Esc goes back to the page", !model.settings && model.open); picture("cream-grid-book")
            let start = NSRange(location: 0, length: 1)
            check("letters change", page.textStorage!.attribute(.font, at: 0, effectiveRange: nil) as? NSFont != NSFont.systemFont(ofSize: size))
            check("the page still works", { caretToEnd(); type(" more"); return page.string.contains("more") }()); _ = start
            style.lines = .dots; style.letters = .typewriter; style.paper = Paper.all[4]; picture("sky-dots-typewriter")

            let photo = other.appendingPathComponent("photo.png")
            let art = NSImage(size: NSSize(width: 900, height: 600), flipped: false) { area in
                NSGradient(colors: [.systemOrange, .systemPurple, .black])!.draw(in: area, angle: 60); return true }
            try? NSBitmapImageRep(data: art.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: photo)
            var asked = 0, answer = photo
            model.ask = { _, chosen in asked += 1; chosen(answer) }
            style.lines = .lines; style.letters = .clean
            model.choosePicture(); check("your own picture", asked == 1 && style.picture != nil && page.clear); picture("photo")
            try? FileManager.default.removeItem(at: photo)
            style.look = .dark; picture("photo-dark"); style.look = .light
            let again = Style()
            check("choices are kept for next time", again.paper.name == "Sky" && again.look == .light && again.picture != nil)
            answer = other.appendingPathComponent("nothing.png"); model.choosePicture()
            check("a bad picture is explained", model.message != nil && style.picture != nil); model.message = nil
            style.removePicture(); check("the picture can be removed", style.picture == nil && !page.clear && Style().picture == nil)

            openTitled("Upcoming IR and ML Exams"); command(",")
            model.setPDFLogins(false); settle(); check("logins in PDFs can be turned off", !model.pdfLogins)
            style.openPDF = false; model.showSettings(false); command("\r")
            check("the PDF can stay closed", opened.isEmpty && model.message?.good == true); picture("pdf-closed")
            model.message = nil; style.openPDF = true; command(",")
            style.use(Ready.all.first { $0.name == "Lagoon" }!); style.letters = .hand; style.small = .behind; style.noteOnTop = false; style.openPDF = false; model.autoSuggest = true; model.changeZoom(0.2)
            let later = Style(), store = UserDefaults.standard
            check("every choice is kept", later.look == .light && later.paper.name == "Teal" && later.lines == .dots && later.letters == .hand && later.small == .behind && !later.noteOnTop && !later.openPDF && !later.auto && store.bool(forKey: "autoSuggest"))
            check("and the text size", model.zoom > 1.1 && store.dictionaryRepresentation().contains { ($0.value as? Double).map { abs($0 - Double(model.zoom)) < 0.001 } == true })
            model.autoSuggest = false; style.small = .onTop; style.noteOnTop = true; style.openPDF = true; model.resetLook(); settle()
            check("Reset puts look and size back", style.ready?.name == "Simple" && model.zoom == 1)
            answer = root; model.chooseFolder(); settle()
            check("the same folder is refused", model.message?.text.contains("already") == true && model.message!.buttons.isEmpty)
            answer = other; model.chooseFolder(); settle(); picture("move")
            check("it asks before moving", model.message?.buttons.first?.0 == "Move them" && FileManager.default.fileExists(atPath: root.path + "/Notes"))
            model.message?.buttons.first?.1(); settle(); picture("moved")
            check("everything moved", model.message?.good == true && model.folder == other.path && !FileManager.default.fileExists(atPath: root.path + "/Notes")
                && FileManager.default.fileExists(atPath: other.path + "/Notes/Exams/Upcoming IR and ML Exams/Upcoming IR and ML Exams.txt"))
            check("the list is the same", model.notes.count == 3)
            escape(); escape(); check("back on the same note", !model.settings && model.note?.title == "Upcoming IR and ML Exams")
            check("the note points to the new folder", page.string.contains("(folder \(other.path)/Passnotes/"))
            page.clicked(onLink: "exams_pass.txt", at: 0)
            check("the login file opens from the new folder", model.passFiles.first?.hasPrefix(other.path) == true && opened.last == "exams_pass.txt")
            command("n"); caretToEnd(); type("written later"); enter()
            check("new lines go to the new folder", (try? String(contentsOfFile: other.path + "/.draft", encoding: .utf8))?.contains("written later") == true)
            command(","); model.resetLook(); wait(); check("the look can be reset", style.paper.name == "White" && style.look == .auto && style.lines == .plain)
            panel.setContentSize(NSSize(width: 700, height: 400)); picture("smallest")
            try? FileManager.default.removeItem(at: Style.pictureFile.deletingLastPathComponent())
        },
        "hide": {
            let style = model.style
            func shows() -> Bool { panel.isVisible && panel.alphaValue > 0.95 && !panel.ignoresMouseEvents }
            func onlyLogo() -> Bool { panel.alphaValue < 0.05 && panel.ignoresMouseEvents && bar.logo.isVisible && bar.logo.alphaValue == 1 }
            bar.welcome = false; picture("places-top")
            press("Let other windows cover TopNote"); check("one click puts it behind", style.small == .behind && panel.level == .normal && model.open); picture("places-behind")
            press("Keep TopNote above other windows"); check("one click puts it on top", style.small == .onTop && panel.level == .statusBar)
            press("Hide TopNote. Only the small logo stays."); check("Hide first says how to get it back", model.open && model.message?.text.contains("⌥ Space") == true); picture("places-hide")
            model.message?.buttons.first?.1(); wait(0.7); check("then it hides", onlyLogo() && style.small == .hidden)
            bar.set(open: true); wait(0.5); model.put(.hidden); wait(0.7); check("next time it hides at once", onlyLogo() && model.status.isEmpty)
            bar.set(open: true); wait(0.5); picture("places-hidden"); model.put(.onTop); model.status = ""; wait(); command(","); picture("settings")
            check("at first everything is on top", panel.level == .statusBar && style.small == .onTop && style.noteOnTop)
            style.small = .hidden; wait(); check("an open note is not hidden", shows())
            model.close(); wait(0.7); check("hidden when closed", onlyLogo())
            bar.set(open: true); wait(); check("opens again", shows() && model.open)
            type("exam on friday"); model.organize(); wait(0.3); model.close(); wait(0.4)
            check("shows while it works", shows() && model.working != nil)
            let end = Date().addingTimeInterval(8); while model.working != nil && Date() < end { wait(0.05) }
            settle(); wait(); check("shows when the note is ready", shows() && model.ready != nil); picture("news")
            bar.set(open: true); wait(); model.close(); wait(0.7); check("hides again after you looked", onlyLogo())
            let task = Process(); task.launchPath = "/usr/sbin/screencapture"; task.arguments = ["-x", "-o", "-l\(bar.logo.windowNumber)", pictures + "/hide-only-logo.png"]; try? task.run(); task.waitUntilExit()
            panel.setFrameOrigin(NSPoint(x: panel.frame.minX - 60, y: panel.frame.minY - 40)); wait(0.1)
            check("the logo alone can be moved", onlyLogo() && abs(bar.logo.frame.maxX - panel.frame.minX) < 2)
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                bar.logo.sendEvent(NSEvent.mouseEvent(with: kind, location: NSPoint(x: 21, y: 25), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: bar.logo.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!); wait(0.05)
            }
            wait(0.5); check("a click on the logo opens telenote", model.open && shows()); model.close(); wait(0.7); check("and only the logo is left again", onlyLogo())
            check("remembered for next time", Style().small == .hidden)
            bar.hideOrShow(); wait(); check("the menu brings it back", shows() && style.small == .onTop)
            style.small = .behind; wait(); check("behind other windows", shows() && panel.level == .normal)
            bar.set(open: true); wait(); check("the open note is still on top", panel.level == .statusBar)
            style.noteOnTop = false; wait(); check("an open note can go behind", panel.level == .normal && !Style().noteOnTop)
            style.noteOnTop = true; style.small = .onTop; model.close(); wait(0.4); check("back on top", shows() && panel.level == .statusBar)
        },
        "login": {
            bar.set(open: true); wait(0.9)
            check("a new user is welcomed", model.welcoming && spots["Sign in with Google"] != nil); picture("welcome")
            type("x"); check("keys do not reach the page behind it", page.string.isEmpty)
            press("Later"); check("Later lets you write", !model.welcoming); type("my words"); enter()
            check("and you can write", page.string.contains("my words"))
            command(","); wait(0.4); check("Settings says it", model.settings && model.login == "out"); model.showSettings(false)
            model.signIn("start"); wait(1); check("the steps are on the page", model.welcoming && model.login == "open" && spots["Show the Google window"] != nil); picture("open")
            check("Google's window is not behind TopNote", panel.level == .normal)
            escape(); check("Esc does not lose the sign-in", model.welcoming)
            press("It did not close by itself"); wait(1); check("says what went wrong", model.login == "out" && model.loginSaid.contains("closed")); picture("again")
            press("Try again"); wait(3); check("sees by itself that you are in", model.login == "in" && model.welcoming); picture("in")
            check("and is above the others again", panel.level == .statusBar)
            press("Start writing"); check("back at your words", !model.welcoming && page.string.contains("my words"))
        },
        "back": {
            func organizeIt() { model.organize(); wait(0.5) }
            type("exam on Friday"); enter()
            organizeIt(); check("there is a Stop while the AI works", model.working != nil && spots["Stop"] != nil); picture("stop")
            press("Stop"); settle(); wait(0.4)
            check("Stop keeps your words", model.current == nil && model.message == nil && page.string.contains("exam on Friday"))
            organizeIt(); settle(); wait(0.4); let note = model.current
            check("the note is made the next time", note != nil)
            command(","); wait(0.3); picture("settings"); model.gallery = true; wait(0.3)
            press("Back"); check("Back from the looks is Settings", model.settings && !model.gallery)
            press("Back"); settle(); check("then the note", !model.settings && model.current == note)
            press("Back (⌘[)"); settle(); check("then the rough note", model.current == nil && !model.settings)
            press("Forward (⌘])"); settle(); check("Forward is the note again", model.current == note); picture("note")
            command("["); settle(); check("the keyboard goes back too", model.current == nil)
            model.help = true; wait(0.3); press("Back"); check("Back leaves Help", !model.help)
            model.show(.chat); wait(0.4); model.goBack(); wait(0.4); check("Back returns to the tab you had", model.tab == .notes)
        },
        "gallery": {
            let style = model.style; type("my own words"); command(","); wait(0.3); picture("start")
            model.gallery = true; wait(0.5); picture("open")
            func mouse(_ kinds: [NSEvent.EventType], _ x: CGFloat, _ y: CGFloat) {  // from the top left corner
                for kind in kinds {
                    panel.sendEvent(NSEvent.mouseEvent(with: kind, location: NSPoint(x: x, y: panel.frame.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: kind == .mouseMoved ? 0 : 1, pressure: 1)!); wait(0.05)
                }
                wait(0.35)
            }
            model.gallery = false; wait(0.4); press("More looks…"); check("the More looks card opens them all", model.gallery)
            Trial.last?.shown = Ready.all.first { $0.name == "Forest" }; wait(0.2); picture("pointing")
            check("looking at one does not change your page", style.ready?.name == "Simple"); Trial.last?.shown = nil
            press("all Milk"); check("a click uses the look", style.ready?.name == "Milk"); picture("clicked")
            press("Undo"); check("Undo gives the old look back", style.ready?.name == "Simple")
            check("every look has its own name and exists", Set(Ready.all.map(\.name)).count == Ready.all.count && Ready.all.allSatisfy { one in Paper.all.contains { $0.name == one.paper } })
            check("no two looks are the same", !Ready.all.contains { a in Ready.all.contains { b in a.name != b.name && a.same(as: b) } })
            for one in Letters.allCases { style.letters = one; wait(0.05); check("letters \(one.rawValue)", page.font!.fontName == one.font(13).fontName) }
            for name in ["Notebook", "Espresso", "Terminal", "Raspberry"] {
                style.use(Ready.all.first { $0.name == name }!); wait(0.2); picture("look-" + name)
            }
            style.use(Ready.all.first { $0.name == "Notebook" }!); escape(); check("Esc goes back to the settings", !model.gallery && model.settings)
            escape(); check("Esc again goes back to the page", !model.settings && model.open && page.string == "my own words"); picture("page-Notebook")
            command(","); check("settings start at the top again", !model.gallery); model.gallery = true; wait(0.4)
            panel.setFrame(NSRect(x: panel.frame.minX, y: panel.frame.minY, width: 1080, height: 1250), display: true); wait(0.4); picture("tall"); model.gallery = false; wait(0.4); picture("settings-tall"); model.gallery = true; wait(0.3)
            panel.setFrame(NSRect(x: panel.frame.minX, y: panel.frame.minY, width: 700, height: 400), display: true); wait(0.4); picture("smallest")
        },
        "full": {
            func shoot(_ name: String) { let task = Process(); task.launchPath = "/usr/sbin/screencapture"; task.arguments = ["-x", "-o", "-l\(panel.windowNumber)", pictures + "/" + name + ".png"]; try? task.run(); task.waitUntilExit() }
            bar.set(open: true); wait(0.7)
            let usual = panel.frame, area = panel.screen!.visibleFrame, logo = bar.logo
            func gone() -> Bool { logo.alphaValue < 0.01 && logo.ignoresMouseEvents }
            let red = spots["Close (Esc)"] ?? .zero, yellow = spots["Make it small (⌘M)"] ?? .zero, green = spots["Full screen (⌃⌘F)"] ?? .zero
            check("red, yellow and green are at the top left", red.minX > 0 && red.maxX < yellow.minX && yellow.maxX < green.minX && green.maxX < 90 && green.maxY < 50)
            command("m"); wait(0.7); check("⌘M makes it small", !model.open); bar.set(open: true); wait(0.7)
            press(model.full ? "Leave full screen (⌃⌘F)" : "Full screen (⌃⌘F)"); wait(0.6); shoot("full")
            check("one click fills the screen", model.full && panel.frame == area)
            check("no logo beside it", gone())
            type("full page"); check("you can type there", model.page.string == "full page")
            _ = bar.shortcut("\\"); wait(0.5); shoot("full-alone"); _ = bar.shortcut("\\"); wait(0.4)
            bar.remember(); bar.resized(); press("Make it small (⌘M)"); wait(0.7)
            check("the yellow button brings the small bar back", !model.open && panel.frame.width == 240 && logo.alphaValue == 1 && !logo.ignoresMouseEvents && logo.frame.maxX <= panel.frame.minX + 1)
            bar.set(open: true); wait(0.7); check("it opens full again", panel.frame == area)
            press(model.full ? "Leave full screen (⌃⌘F)" : "Full screen (⌃⌘F)"); wait(0.6)
            check("the same button gives your size and place back", !model.full && panel.frame == usual && gone()); shoot("full-after")
        },
        "chat": {
            func shoot(_ name: String) { let task = Process(); task.launchPath = "/usr/sbin/screencapture"; task.arguments = ["-x", "-o", "-l\(panel.windowNumber)", pictures + "/" + name + ".png"]; try? task.run(); task.waitUntilExit() }
            func answer() { let end = Date().addingTimeInterval(6); while model.asking && Date() < end { wait(0.05) }; wait(0.4) }
            bar.set(open: true); wait(0.7)
            check("Notes is the first tab", model.tab == .notes); shoot("chat-tabs")
            type("half a line"); _ = bar.shortcut("2"); wait(0.5)
            check("Chat opens with the cursor in it", model.tab == .chat && model.chatting && panel.firstResponder !== page)
            check("the page is still there", page.string == "half a line"); shoot("chat-empty")
            type("When are my exams? pass: Zebra991"); check("typing goes to the chat", model.question.hasPrefix("When are") && page.string == "half a line")
            key("\r", 36); wait(0.4); check("Return asks", model.asking && model.question.isEmpty); shoot("chat-thinking")
            page.window?.makeFirstResponder(page); caretToEnd(); type(" more"); enter()
            check("it is still thinking", model.asking); check("and your writing is saved meanwhile", read(".draft").contains("half a line more"))
            answer(); shoot("chat-answer")
            check("the answer names its note", model.talk.last?.answer?.contains("two exams") == true && model.talk.last?.sources.first?.title == "Upcoming IR and ML Exams")
            check("a password in a question is hidden", model.talk.last?.question.contains("Zebra") == false)
            model.openNote(model.talk.last!.sources[0].key); settle(); wait(0.3)
            check("its note opens beside the chat", model.note?.title == "Upcoming IR and ML Exams" && model.tab == .chat)
            _ = bar.shortcut("2"); wait(0.3); type("fail once"); key("\r", 36); answer(); shoot("chat-failed")
            check("a failure says so", model.talk.last?.failed?.contains("did not answer") == true)
            model.askAgain(); answer(); check("try again works", model.talk.count == 2 && model.talk.last?.answer != nil)
            let count = model.notes.count; model.keep(model.talk[0]); settle(); wait(0.5); shoot("chat-kept")
            check("an answer is saved as a note, in the same folder", model.notes.count == count + 1 && model.note?.topic == "Exams" && page.string.contains("Print the calculus notes"))
            model.ask("Khmer OCR?"); wait(0.2); model.close(); wait(0.5); check("closed, it says it is thinking", model.pillWords == "Thinking…")
            answer(); check("then that the answer is ready", model.pillWords == "Your answer is ready")
            bar.set(open: true); wait(0.7); shoot("chat-khmer")
            check("opening shows the answer", model.tab == .chat && !model.answered && model.pillWords != "Your answer is ready")
            key("\u{1b}", 53); wait(0.3); check("Esc goes back to the page", model.open && panel.firstResponder === page)
            _ = bar.shortcut("f"); wait(0.4); check("search opens over everything", model.finding); model.endFind()
            model.show(.chat); wait(0.2); model.clearTalk(); check("the chat can be cleared", model.talk.isEmpty)
        },
        "youtube": {
            func shoot(_ name: String) { let task = Process(); task.launchPath = "/usr/sbin/screencapture"; task.arguments = ["-x", "-o", "-l\(panel.windowNumber)", pictures + "/" + name + ".png"]; try? task.run(); task.waitUntilExit() }
            let player = model.player, screen = player.screen
            func shape(_ least: CGFloat, _ most: CGFloat) -> Bool {
                let size = screen.web?.frame.size ?? .zero
                print("size ", Int(size.width), "x", Int(size.height))
                return size.width > least && size.width < most && abs(size.width / max(1, size.height) - 16 / 9) < 0.05
            }
            bar.set(open: true); wait(0.7); _ = bar.shortcut("3"); wait(0.8); shoot("youtube-start")
            check("songs come first, and the page keeps the cursor", player.heading == Player.songs && player.account && player.videos.count == 3 && panel.firstResponder === page)
            player.find(["do": "liked"], Player.liked); wait(0.5); check("your liked videos", player.videos.count == 4)
            player.find(["do": "lists"], "Your playlists"); wait(0.5); check("your playlists too", player.videos.first?.isList == true)
            player.play(player.videos[0]); wait(0.5); check("a playlist opens", player.heading == "Study" && player.videos.count == 3)
            player.words = "piano"; player.searchTube(); wait(0.5); check("search finds videos", player.heading == "Results" && player.videos.count == 3)
            player.play(player.videos[1]); wait(0.4); shoot("youtube-small")
            check("the video is in the tab", player.playing && screen.log.last == "video000001" && screen.web?.window === panel && shape(150, 330))
            type("notes go on"); check("writing goes on beside it", page.string == "notes go on")
            model.watch(true); wait(0.5); shoot("youtube-big")
            check("big, it is on the page", screen.web?.window === panel && screen.web!.frame.width > 500 && screen.web!.frame.height > 200 && panel.firstResponder !== page)
            type("x"); check("keys do not reach the hidden page", page.string == "notes go on")
            model.escape(); wait(0.5); check("Esc makes it small again", model.open && !player.big && screen.web!.frame.width < 330 && panel.firstResponder === page)
            screen.heard("state", 1); screen.heard("state", 2); check("pausing in the video shows here", !player.playing)
            player.toggle(); check("and play", player.playing && screen.log.last == "p.playVideo()")
            screen.heard("state", 0); check("the next one follows", player.name == "Lofi rain" && screen.log.last == "video000002")
            screen.heard("error", 150); check("one that is not allowed here is skipped, and you are told", player.video?.id == "video000000" && player.problem.contains("Lofi rain"))
            screen.heard("error", 150); screen.heard("error", 150); check("it does not try for ever", !player.playing)
            player.play(player.videos[1]); screen.heard("state", 1)
            model.close(); wait(0.6); check("it keeps playing when telenote is closed", player.playing && screen.web != nil)
            bar.set(open: true); wait(0.8); check("and the video is back when you open", screen.web?.window === panel)
            model.show(.notes); wait(0.3); model.show(.youtube); wait(0.4); check("also after another tab", screen.web?.window === panel && shape(150, 330))
            player.stop(); wait(0.3); check("stopping closes the video", player.video == nil && screen.web == nil && !player.playing)
        },
        "side": {
            func shoot(_ name: String) { let task = Process(); task.launchPath = "/usr/sbin/screencapture"; task.arguments = ["-x", "-o", "-l\(panel.windowNumber)", pictures + "/" + name + ".png"]; try? task.run(); task.waitUntilExit() }
            func mouse(_ kind: NSEvent.EventType, _ x: CGFloat, _ clicks: Int = 1) {
                panel.sendEvent(NSEvent.mouseEvent(with: kind, location: NSPoint(x: x, y: 150), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!); wait(0.05)
            }
            func pull(_ by: CGFloat) {
                let x = model.sideWidth(in: panel.frame.width)
                mouse(.leftMouseDown, x); for i in 1...5 { mouse(.leftMouseDragged, x + by * CGFloat(i) / 5) }; mouse(.leftMouseUp, x + by); wait(0.2)
            }
            bar.set(open: true); wait(0.7); let frame = panel.frame, usual = page.frame.width
            pull(200); check("pulling right makes the side wider", model.side == 464 && abs(usual - page.frame.width - 200) < 2)
            check("the window does not move or grow", panel.frame == frame)
            check("the width is remembered", UserDefaults.standard.double(forKey: "side") == 464)
            model.show(.youtube); wait(0.6); model.player.play(model.player.videos[1]); wait(0.5); shoot("side-wide")
            print("size ", model.player.screen.web!.frame.size)
            model.show(.chat); wait(0.4); shoot("side-chat"); model.show(.notes); wait(0.3)
            pull(900); check("the page keeps its room", abs(model.side - (panel.frame.width - 330)) < 2); shoot("side-widest")
            pull(-900); check("and the side too", model.side == 248); shoot("side-narrow")
            let x = CGFloat(248); mouse(.leftMouseDown, x); mouse(.leftMouseUp, x); mouse(.leftMouseDown, x, 2); mouse(.leftMouseUp, x, 2); wait(0.2)
            check("a double click brings back the usual width", model.side == 264 && abs(page.frame.width - usual) < 2)
            panel.setFrame(NSRect(x: frame.minX, y: frame.minY - 300, width: frame.width, height: 800), display: true); wait(0.3)
            model.show(.youtube); wait(0.4); let small = model.player.screen.web!.frame.width
            pull(300); wait(0.2); shoot("side-video"); check("a wider side makes the video bigger", model.player.screen.web!.frame.width > small + 280)
            model.side = 600; panel.setFrame(NSRect(x: frame.minX, y: frame.minY, width: 700, height: 400), display: true); wait(0.4)
            check("in a small window both still fit", page.frame.width > 260 && model.sideWidth(in: 700) == 370); shoot("side-small")
            model.openNote(model.notes[0].key); settle(); model.passFiles = ["/x/exams_pass.txt"]; model.ready = model.current; wait(0.4); shoot("side-note")
            model.passFiles = []; model.ready = nil; model.write(); settle()
            panel.setFrame(frame, display: true); wait(0.3); model.toggleList(); wait(0.5); check("it can still be hidden", page.frame.width > 950)
            model.toggleList(); wait(0.5); check("and comes back as wide as it was", model.side == 600)
            _ = bar.shortcut("0"); wait(0.4); check("the normal size resets it", model.side == 264)
        },
        "cover": {
            func shoot(_ name: String) { let task = Process(); task.launchPath = "/usr/sbin/screencapture"; task.arguments = ["-x", "-o", "-l\(panel.windowNumber)", pictures + "/" + name + ".png"]; try? task.run(); task.waitUntilExit() }
            func tap(_ x: CGFloat, _ fromTop: CGFloat) {  // a real click
                for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    panel.sendEvent(NSEvent.mouseEvent(with: kind, location: NSPoint(x: x, y: panel.frame.height - fromTop), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!); wait(0.05)
                }
                wait(0.5)
            }
            let player = model.player
            bar.set(open: true); wait(0.7); _ = bar.shortcut("3"); wait(0.8); shoot("cover-short")
            func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
            func box() -> NSRect { all(panel.contentView!).compactMap { $0 as? NSTextField }.first { $0.placeholderString == "Search YouTube" || $0.placeholderAttributedString?.string == "Search YouTube" }.map { $0.convert($0.bounds, to: nil) } ?? .zero }
            let lists = all(panel.contentView!).compactMap { $0 as? NSScrollView }.filter { !($0 is PageScroll) && $0.convert($0.bounds, to: nil).maxX < 300 }
            let before = box(), list = lists.first
            list?.contentView.scroll(to: NSPoint(x: 0, y: 60)); if let list { list.reflectScrolledClipView(list.contentView) }; wait(0.4); shoot("cover-scrolled")
            check("the list scrolls and the search box stays", before != .zero && box() == before && (list?.contentView.bounds.minY ?? 0) > 30)
            player.words = "piano"; player.searchTube(); wait(0.6); check("new results start at the top", player.videos.count == 3 && abs(list?.contentView.bounds.minY ?? 99) < 1)
            player.words = ""; player.find(["do": "songs"], Player.songs); wait(0.5)
            let old = panel.frame
            panel.setFrame(NSRect(x: old.minX, y: old.maxY - 760, width: old.width, height: 760), display: true); wait(0.4); shoot("cover-tall")
            check("nothing plays by itself", player.video == nil && player.screen.web == nil)
            tap(132, 170); shoot("cover-playing")
            check("a click on the big picture plays it right there", player.video == player.videos.first && player.playing && player.screen.web?.window === panel)
            player.stop(); wait(0.3); player.find(["do": "lists"], Player.lists); wait(0.5); shoot("cover-lists")
            tap(132, 170); check("with only playlists there is nothing to start", player.video == nil)
        },
        "into": {
            func shoot(_ name: String) { let task = Process(); task.launchPath = "/usr/sbin/screencapture"; task.arguments = ["-x", "-o", "-l\(panel.windowNumber)", pictures + "/" + name + ".png"]; try? task.run(); task.waitUntilExit() }
            func organized() { command("\r"); let end = Date().addingTimeInterval(8); while model.working != nil && Date() < end { wait(0.05) }; settle() }
            bar.set(open: true); wait(0.7); model.byFolder = true; wait(0.3)
            panel.setFrame(NSRect(x: panel.frame.minX, y: panel.frame.maxY - 620, width: panel.frame.width, height: 620), display: true); wait(0.4); shoot("into-start")
            check("no folder is picked at first", model.into == nil)
model.into = "Computer Vision"; wait(0.2); shoot("into-picked"); check("the page says where it goes", model.into == "Computer Vision")
            model.openNote(model.notes[0].key); settle(); check("and opening a note", model.into == nil)
            press("New note in Computer Vision"); check("the + starts a note in that folder", model.into == "Computer Vision" && model.current == nil && panel.firstResponder === page)
            type("exam idea"); enter(); shoot("into-writing"); openTitled("Upcoming IR and ML Exams"); command("n")
            check("a note you began keeps its folder", model.into == "Computer Vision" && page.string.hasPrefix("exam idea"))
            organized(); shoot("into-done"); check("it is filed there, not where the AI wanted", model.note?.topic == "Computer Vision" && model.note?.title == "Friday Exam")
            check("the next one is automatic again", model.into == nil)
            command("n"); type("another exam"); enter(); organized(); check("and the AI chooses", model.note?.topic == "Exams")
            model.write(in: "Data Engineering"); settle(); try? FileManager.default.removeItem(at: root.appendingPathComponent("Notes/Data Engineering"))
            type("more"); enter(); check("a folder that is gone is forgotten", model.into == nil && page.string.hasPrefix("more"))
        },
        "rename": {
            func shoot(_ name: String) { let task = Process(); task.launchPath = "/usr/sbin/screencapture"; task.arguments = ["-x", "-o", "-l\(panel.windowNumber)", pictures + "/" + name + ".png"]; try? task.run(); task.waitUntilExit() }
            func name(_ text: String) { model.newName = text; wait(0.1); key("\r", 36); settle(); wait(0.2) }
            func there(_ path: String) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) }
            bar.set(open: true); wait(0.7); model.byFolder = true
            panel.setFrame(NSRect(x: panel.frame.minX, y: panel.frame.maxY - 620, width: panel.frame.width, height: 620), display: true); wait(0.4)
            check("no Untitled at first", !model.untitled)
            press("New note in Computer Vision"); shoot("rename-untitled"); check("the + shows an Untitled note, and you can write", model.untitled && panel.firstResponder === page)
            press("draft", 2); check("a double click on it asks for a name", model.renaming == "draft" && panel.firstResponder is NSTextView && panel.firstResponder !== page); shoot("rename-typing")
            name("My idea"); check("it has your name", model.draftName == "My idea" && model.renaming == nil && panel.firstResponder === page)
            type("detect Khmer text"); enter(); shoot("rename-named"); command("\r"); let end = Date().addingTimeInterval(8); while model.working != nil && Date() < end { wait(0.05) }; settle()
            check("your name stays after Organize", model.note?.title == "My idea" && model.note?.topic == "Computer Vision" && there("Notes/Computer Vision/My idea/My idea.txt"))
            check("and there is no Untitled left", !model.untitled && model.draftName == nil)
            model.rename("note:" + model.current!, "My idea"); wait(0.4); name("Khmer/idea: two")
            check("a note gets a new name, and stays open", model.note?.title == "Khmer idea two" && there("Notes/Computer Vision/Khmer idea two/Khmer idea two.txt") && !there("Notes/Computer Vision/My idea"))
            check("its password file came along", there("Passnotes/Computer Vision/Khmer idea two/computer_vision_pass.txt") && page.string.contains("Khmer idea two)"))
            caretToEnd(); enter(); type("one more line"); enter(); check("writing goes on in it", read("Notes/Computer Vision/Khmer idea two/Khmer idea two.txt").contains("one more line"))
            press("Folder Computer Vision", 2); check("a double click on a folder too", model.renaming == "folder:Computer Vision" && model.folded.isEmpty); shoot("rename-folder")
            name("Vision"); check("the folder has a new name", model.note?.topic == "Vision" && there("Notes/Vision/Khmer idea two") && there("Passnotes/Vision/Khmer idea two/vision_pass.txt") && !there("Notes/Computer Vision"))
            check("the page points to the right file", page.string.contains("vision_pass.txt") && !page.string.contains("computer_vision_pass"))
            model.rename("folder:Vision", "Vision"); wait(0.4); name("exams"); shoot("rename-taken")
            check("a used name is refused, and you are told", model.message?.text.contains("already") == true && there("Notes/Vision") && page.isEditable); model.message = nil
            model.rename("folder:Vision", "Vision"); wait(0.4); model.newName = "Nope"; escape(); check("Esc keeps the old name", model.renaming == nil && model.open && there("Notes/Vision"))
            model.rename("folder:Exams", "Exams"); wait(0.4); model.newName = "Tests"; model.openNote(model.notes.first { $0.topic == "Exams" }!.key); settle(); wait(0.3); settle()
            check("a click on a note keeps the new name and opens it", model.note?.topic == "Tests" && there("Notes/Tests"))
        },
        "delete": {
            func shoot(_ name: String) { let task = Process(); task.launchPath = "/usr/sbin/screencapture"; task.arguments = ["-x", "-o", "-l\(panel.windowNumber)", pictures + "/" + name + ".png"]; try? task.run(); task.waitUntilExit() }
            func there(_ path: String) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) }
            bar.set(open: true); wait(0.6); type("my rough words"); enter(); settle()
            let note = model.notes.first { $0.topic == "Exams" }!, path = "Exams/\(note.title)", count = model.notes.count
            model.openNote(note.key); settle(); wait(0.2); shoot("delete-button")
            model.askToDelete(note.key); wait(0.2); shoot("delete-first"); check("it asks first", model.message?.text.contains(note.title) == true && there("Notes/" + path))
            model.message!.buttons[0].1(); wait(0.1); check("and asks again", model.message?.text.hasPrefix("Are you sure") == true && there("Notes/" + path))
            model.message!.buttons[0].1(); settle(); check("a double click can't answer both", model.message != nil && there("Notes/" + path)); shoot("delete-second")
            model.message = nil; settle(); check("Not now keeps it", there("Notes/" + path) && model.current == note.key)
            model.askToDelete(note.key); model.message!.buttons[0].1(); wait(0.8); model.message!.buttons[0].1(); settle(); wait(0.2); settle(); shoot("delete-after")
            check("two answers delete it", !there("Notes/" + path) && there("Trashed/Notes/" + path) && model.notes.count == count - 1 && model.message == nil)
            check("your rough note is back on the page", model.current == nil && page.string.contains("my rough words") && page.isEditable && panel.firstResponder === page)
            let other = model.notes[0], open = model.notes[1]; model.openNote(open.key); settle(); wait(0.2); let text = page.string
            model.askToDelete(other.key); model.message!.buttons[0].1(); wait(0.8); model.message!.buttons[0].1(); settle(); wait(0.2)
            check("deleting another note leaves this one open", model.current == open.key && page.string == text && !model.notes.contains { $0.key == other.key })
            model.byFolder = true; wait(0.3); shoot("delete-bins")
            let folder = model.note!.topic
            model.askToDelete(folder: folder); wait(0.2)
            check("Delete in the ••• asks about the folder", model.message?.text.contains("the folder “\(folder)” and its 1 note") == true); shoot("delete-folder")
            model.message?.buttons[0].1(); wait(0.8); check("and asks again", model.message?.text.hasPrefix("Are you sure") == true && there("Notes/" + folder))
            model.message?.buttons[0].1(); settle(); wait(0.2); settle()
            check("two answers delete the folder", !there("Notes/" + folder) && there("Trashed/Notes/" + folder) && model.notes.isEmpty && model.current == nil && page.string.contains("my rough words"))
        },
        "title": {
            func shoot(_ name: String) { let task = Process(); task.launchPath = "/usr/sbin/screencapture"; task.arguments = ["-x", "-o", "-l\(panel.windowNumber)", pictures + "/" + name + ".png"]; try? task.run(); task.waitUntilExit() }
            func mouse(_ kind: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
                NSEvent.mouseEvent(with: kind, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            func tapTitle() { press("title") }
            var at: NSPoint { NSPoint(x: spots["title"]!.midX, y: panel.frame.height - spots["title"]!.midY) }
            func name(_ text: String) { model.newName = text; wait(0.1); key("\r", 36); settle(); wait(0.2) }
            bar.set(open: true); wait(0.7); tapTitle()
            check("a click on the date lets you name the note", model.renaming == "draft" && model.onPage && panel.firstResponder is NSTextView && panel.firstResponder !== page)
            name("Exam plan"); shoot("title-draft"); check("the page has that name", model.draftName == "Exam plan" && panel.firstResponder === page)
            type("exam on friday"); enter(); command("\r"); let end = Date().addingTimeInterval(8); while model.working != nil && Date() < end { wait(0.05) }; settle()
            check("and keeps it after Organize, in the folder the AI chose", model.note?.title == "Exam plan" && model.note?.topic == "Exams" && model.draftName == nil)
            tapTitle(); shoot("title-typing"); check("a click on a finished title too", model.renaming == "note:" + model.current! && model.onPage)
            name("Final exam plan"); shoot("title-done"); check("the note is renamed", model.note?.title == "Final exam plan" && FileManager.default.fileExists(atPath: root.path + "/Notes/Exams/Final exam plan/Final exam plan.txt"))
            tapTitle(); model.newName = "No"; escape(); check("Esc keeps the old one", model.note?.title == "Final exam plan" && model.renaming == nil && model.open)
            let from = panel.frame.origin; panel.sendEvent(mouse(.leftMouseDown, at.x, at.y)); panel.sendEvent(mouse(.leftMouseUp, at.x, at.y)); wait(0.4); model.endRename(keep: false); wait(0.3)
            check("the window did not move", panel.frame.origin == from)
            let edges = bar.edges, w = panel.frame.width, h = panel.frame.height
            for (side, x, y, called) in [(Edges.Side.left, CGFloat(4), h / 2, "left"), (.right, w - 4, h / 2, "right"), (.bottom, w / 2, 4, "bottom"), (.top, w / 2, h - 4, "top"), ([.right, .bottom], w - 6, 6, "corner")] {
                edges.mouseMoved(with: mouse(.mouseMoved, x, y)); wait(0.25); check("hovering lights up the \(called), without a click", edges.lit == side); if called == "corner" || called == "left" { shoot("title-\(called)") }
            }
            edges.mouseMoved(with: mouse(.mouseMoved, w / 2, h / 2)); check("and it goes out on the page", edges.lit.isEmpty)
        },
        "wild": {  // the pipelines without the mouse
            func same(_ a: Pipeline, _ b: Pipeline) -> Bool {
                func set(_ p: Pipeline) -> Set<String> { Set(p.links.map { p.names[$0.from] + ">" + p.names[$0.to] }) }
                return Set(a.names) == Set(b.names) && set(a) == set(b)
            }
            var lost = 0, over = 0
            for _ in 0..<300 {
                var p = Pipeline(); let n = Int.random(in: 1...8)
                for i in 0..<n { p.names.append(["Extract", "សម្អាត", "Load it all", "D", "E 5", "Train a very long name for a box", "G", "H"][i]) }
                for _ in 0..<Int.random(in: 0...10) { p.link(Int.random(in: 0..<n), Int.random(in: 0..<n)) }
                if !same(Pipeline(p.text), p) || Pipeline.find(("Flow\n" + p.text).components(separatedBy: "\n")) != [1...p.text.components(separatedBy: "\n").count] { lost += 1 }
                for down in [true, false] {
                    let boxes = Plan(p, down: down, z: 1).boxes
                    for a in boxes.indices { for b in boxes.indices where a < b && boxes[a].intersects(boxes[b]) { over += 1 } }
                }
            }
            check("300 random pipelines: the text keeps every box and arrow", lost == 0); check("and no box covers another", over == 0)
            check("a sentence with an arrow is not a drawing", Pipeline.find(["price 10 -> 12 today", "", "- old -> new", "- a -> b"]).isEmpty)

            do { var p = Pipeline(); p.names = ["Zoo 2", "សម្អាត", "Extract"]; check("the bar and the PDF use the same codes", Layout.key(p) == "5f7c68076cca9767a5896ac348c2effc5bf909e43b82bb1797b85f23e90a6a38-" && Layout.code("សម្អាត") == "3ceb2292") }
            var broken: [String] = []
            for round in 0..<120 {  // somebody clicking and dragging like mad
                let s = Sketch(round % 3 == 0 ? "" : round % 3 == 1 ? "A -> B -> C\nB -> D" : SketchView.starts[round % 9 / 3].text, place: 0), began = s.pipeline
                func any() -> CGPoint {
                    let spots: [CGPoint] = s.spots.flatMap { [s.at($0), CGPoint(x: s.at($0).x + CGFloat.random(in: -60...60), y: s.at($0).y + CGFloat.random(in: -50...50))] } + s.arrows.map { s.at(s.wire($0).middle) } + s.loose.map { s.at($0.at) } + s.spots.indices.flatMap { i in s.sides(i).map { s.at(s.dot(i, $0)) } }
                    return Bool.random() ? spots.randomElement() ?? .zero : CGPoint(x: .random(in: -50...950), y: .random(in: -50...420))
                }
                for _ in 0..<25 {
                    var did = ""
                    switch Int.random(in: 0...15) {
                    case 0...5: let a = any(), b = any(); did = "drag"; s.hover(a); s.drag(from: a, to: a); s.drag(from: a, to: any()); s.drag(from: a, to: b); s.drop(from: a, at: b, clicks: 1)
                    case 6...8: let a = any(); did = "click"; s.hover(a); s.drag(from: a, to: a); s.drop(from: a, at: a, clicks: Int.random(in: 1...2))
                    case 9: did = "name"; if s.naming != nil { s.name = ["X", "", "A", "a very long name for a box that needs two lines", "P -> Q -> R", "->"].randomElement()!; s.endName(keep: Bool.random()) }
                    case 10: did = "delete"; s.removePicked()
                    case 11: did = "undo"; s.undo()
                    case 12: did = "redo"; s.redo()
                    case 13: did = "add"; s.add()
                    case 14: did = "nudge"; s.nudge(10, -10)
                    default: did = "tidy"; if Bool.random() { s.tidy() } else { s.resize(CGSize(width: .random(in: 660...1500), height: .random(in: 250...900)), 1) }
                    }
                    let n = s.pipeline.names.count, view = CGRect(origin: .zero, size: s.area).insetBy(dx: -1, dy: -1)
                    if s.loose.contains(where: { $0.box >= n || !$0.at.x.isFinite }) || (!s.loose.isEmpty && !s.free) || (s.pull.map { $0.box >= n || ($0.arrow ?? 0) >= max(1, s.arrows.count) } ?? false) { broken.append(did + " loose") }
                    if s.spots.count != n || Set(s.pipeline.names).count != n || s.pipeline.names.contains("") { broken.append(did + " names") }
                    else if s.pipeline.links.contains(where: { $0.from >= n || $0.to >= n || $0.from == $0.to }) || Set(s.pipeline.links).count != s.pipeline.links.count { broken.append(did + " links") }
                    else if Layout.spread(s.spots, s.box) != 1 { broken.append(did + " covered") }
                    else if s.scale > 0.2, s.spots.contains(where: { !view.contains(s.at($0)) }) { broken.append(did + " out of view") }
                    else if (s.picked ?? 0) > max(0, n - 1) || (s.arrow ?? 0) > max(0, s.arrows.count - 1) || (s.naming ?? 0) > max(0, n - 1) { broken.append(did + " picked") }
                    else if s.busy && s.pull?.follows != true { broken.append(did + " stuck") }
                    else if !same(Pipeline(s.pipeline.text), s.pipeline) { broken.append(did + " text") }
                }
                while s.canUndo { s.undo() }
                if s.pipeline != began { broken.append("undo to the start") }
            }
            print("size", broken.count, Set(broken)); check("3000 random clicks and drags never break it", broken.isEmpty)
        },
        "draw": {
            func shoot(_ name: String) { let task = Process(); task.launchPath = "/usr/sbin/screencapture"; task.arguments = ["-x", "-o", "-l\(panel.windowNumber)", pictures + "/" + name + ".png"]; try? task.run(); task.waitUntilExit() }
            func send(_ kind: NSEvent.EventType, _ at: NSPoint, _ clicks: Int = 1) {
                panel.sendEvent(NSEvent.mouseEvent(with: kind, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!); wait(0.04)
            }
            var sk: Sketch { model.sketch! }
            func win(_ p: CGPoint) -> NSPoint { let at = sk.at(p); return NSPoint(x: boardAt.x + at.x, y: panel.frame.height - (boardAt.y + at.y)) }
            func spot(_ box: Int, _ dx: CGFloat = 0, _ dy: CGFloat = 0) -> NSPoint { let p = win(sk.spots[box]); return NSPoint(x: p.x + dx, y: p.y - dy) }
            func far(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
            var corner: NSPoint { NSPoint(x: boardAt.x + 9, y: panel.frame.height - boardAt.y - sk.area.height + 9) }  // an empty place
            func taller() { let f = panel.frame; panel.setFrame(NSRect(x: f.minX, y: f.maxY - 700, width: f.width, height: 700), display: true); wait(0.4) }
            func drag(_ from: NSPoint, _ to: NSPoint) {
                send(.leftMouseDown, from); for i in 1...4 { send(.leftMouseDragged, NSPoint(x: from.x + (to.x - from.x) * CGFloat(i) / 4, y: from.y + (to.y - from.y) * CGFloat(i) / 4)) }
                send(.leftMouseUp, to); wait(0.35)
            }
            func tap(_ at: NSPoint, _ times: Int = 1) { for n in 1...times { send(.leftMouseDown, at, n); send(.leftMouseUp, at, n) }; wait(0.35) }
            bar.set(open: true); wait(0.7); taller()
            type("sales project"); enter(); type("/pipeline"); enter(); wait(0.5)
            check("/pipeline opens the drawing with a first box to name", model.sketch?.naming == 0 && panel.firstResponder is NSTextView && panel.firstResponder !== page)
            type("Extract"); key("\t", 48); wait(0.35); type("Clean"); key("\t", 48); wait(0.35); type("Load"); key("\r", 36); wait(0.4); shoot("draw-three")
            check("Tab makes the next step", model.sketch?.pipeline.names == ["Extract", "Clean", "Load"] && model.sketch?.pipeline.links.count == 2)
            check("it lies in the page, not over it", page.board?.superview === page && sk.area.width < page.frame.width)
            wait(1); check("it is saved while you draw", read(".draft").contains("Extract -> Clean -> Load") && model.sketch != nil)
            tap(corner)  // the first simulated click in a new window can get lost
            sk.start(0); wait(0.35); key("\r", 36); wait(0.35)
            tap(spot(1)); shoot("draw-picked"); check("a click picks a box", sk.picked == 1)
            func point(_ at: NSPoint) { Mouse.Spot.last?.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: at, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!) }
            point(spot(2)); check("pointing at a box shows its +", sk.near == 2); point(win(sk.dot(2, .top))); check("and it stays while you go to it", sk.near == 2); point(corner); check("and goes away", sk.near == nil)
            let first = win(sk.wire(0).middle); point(first); wait(0.2); shoot("draw-cross"); check("pointing at an arrow shows its x", sk.crossed == [0] && sk.near == nil)
            point(win(sk.cross(0))); check("the x stays while you go to it", sk.crossed == [0]); tap(win(sk.cross(0)))
            check("a click on x deletes only that arrow", sk.pipeline.links == [.init(from: 1, to: 2)] && sk.pipeline.names.count == 3 && sk.crossed.isEmpty)
            sk.undo(); check("undo brings the arrow back", sk.pipeline.links.count == 2); point(corner); check("the x goes away", sk.crossed.isEmpty)
            let before = sk.spots, seen = spot(1)
            drag(spot(1), spot(1, 40, 90)); shoot("draw-moved")
            check("dragging a box moves it, and nothing else", far(sk.spots[1], before[1]) > 60 && far(sk.spots[0], before[0]) < 0.1 && far(sk.spots[2], before[2]) < 0.1 && sk.pipeline.names.count == 3)
            check("it is where you let go", abs(spot(1).x - seen.x - 40) < 8 && abs(seen.y - spot(1).y - 90) < 8)
            command("z"); check("undo puts it back", far(sk.spots[1], before[1]) < 0.1 && !sk.free)
            sk.add(); sk.name = "Report"; sk.endName(); check("Add box moves no other box", (0..<3).allSatisfy { far(sk.spots[$0], before[$0]) < 0.1 } && sk.pipeline.names.count == 4 && sk.pipeline.links.count == 2)
            tap(spot(1)); tap(win(sk.dot(1, .bottom))); shoot("draw-arrow"); check("a click on + shows an arrow, not a box", sk.pull?.follows == true && sk.pipeline.names.count == 4 && sk.naming == nil && sk.pullWire != nil)
            point(spot(3)); shoot("draw-arrow-over"); check("it follows the mouse and shows the box it will go to", sk.target == 3)
            tap(spot(3)); check("a click on a box connects it", sk.pull == nil && sk.pipeline.links.contains(.init(from: 1, to: 3)) && sk.pipeline.names.count == 4 && (0..<3).allSatisfy { far(sk.spots[$0], before[$0]) < 0.1 })
            drag(win(sk.dot(3, sk.sides(3)[0])), spot(2)); check("dragging + onto a box connects them", sk.pipeline.links.contains(.init(from: 3, to: 2)))
            let link = sk.pipeline.links.firstIndex(of: .init(from: 3, to: 2)) ?? 0, middle = sk.wire(link).middle
            drag(win(middle), NSPoint(x: win(middle).x + 50, y: win(middle).y - 40)); shoot("draw-bent")
            check("an arrow bends where you pull it", far(sk.wire(link).middle, CGPoint(x: middle.x + 50 / sk.scale, y: middle.y + 40 / sk.scale)) < 6)
            tap(win(sk.wire(link).middle)); drag(win(sk.wire(link).end), spot(0)); check("its end moves to another box", sk.pipeline.links.contains(.init(from: 3, to: 0)) && !sk.pipeline.links.contains(.init(from: 3, to: 2)))
            sk.undo(); wait(0.2)
            tap(win(sk.wire(sk.pipeline.links.firstIndex(of: .init(from: 3, to: 2))!).middle)); check("a click picks an arrow", sk.arrow != nil && sk.picked == nil)
            key("\u{7f}", 51); wait(0.2); check("Delete removes it", sk.pipeline.links.count == 3 && sk.pipeline.names.count == 4)
            let empty = NSPoint(x: boardAt.x + 60, y: panel.frame.height - boardAt.y - sk.area.height + 30)
            tap(empty, 2); check("a double click on empty space makes nothing", sk.pipeline.names.count == 4 && sk.naming == nil)
            tap(spot(2), 2); check("a double click renames", sk.naming == 2); type("Clean"); key("\r", 36); wait(0.3)
            check("two boxes never get the same name", sk.pipeline.names[2] == "Clean 2"); sk.undo(); wait(0.2)
            drag(spot(0), NSPoint(x: boardAt.x + 5, y: spot(0).y)); check("a box at the edge stays in view", sk.at(CGPoint(x: sk.frame(0).minX, y: 0)).x >= 0); sk.undo()
            drag(spot(2), spot(2, 60, -30)); let mine = sk.layout, drawn = sk.pipeline
            tap(spot(3)); wait(0.5); tap(spot(3)); check("a click on the picked box does not start typing", sk.naming == nil && sk.picked == 3)
            tap(spot(3)); wait(0.1); if sk.naming != nil { escape() }; key("\u{F702}", 123); command("z")
            drag(spot(3), spot(0)); check("a box never lands on another", Layout.spread(sk.spots, sk.box) == 1 && far(sk.spots[3], sk.spots[0]) > 20); sk.undo()
            sk.redo(); check("redo", far(sk.spots[3], mine.spots[3]) > 20); sk.undo()
            tap(spot(1)); sk.add(); check("Add box makes a box on its own, also when one is picked", sk.pipeline.names.count == 5 && sk.pipeline.links.count == 3 && sk.naming == 4 && Layout.spread(sk.spots, sk.box) == 1); sk.endName(keep: false); sk.undo()
            sk.picked = nil; sk.arrow = 0; sk.add(); check("Add puts a box in the middle of the picked arrow", sk.pipeline.links.contains(.init(from: 0, to: 4)) && sk.pipeline.links.contains(.init(from: 4, to: 1)) && !sk.pipeline.links.contains(.init(from: 0, to: 1))); escape(); if model.sketch != nil { sk.undo() }
            check("the names and arrows are right", drawn.names == ["Extract", "Clean", "Load", "Report"] && drawn.links.count == 3)
            model.endSketch(); settle(); wait(0.3); shoot("draw-rough")
            check("it is in the rough note as text", page.string.hasPrefix("sales project\nExtract -> Clean -> Load\nClean -> Report\n") && read(".draft").contains("Clean -> Report"))
            let view = page.bitmapImageRepForCachingDisplay(in: page.bounds)!; page.cacheDisplay(in: page.bounds, to: view)
            var dark = 0; for x in 60..<300 { for y in 8..<44 { if let c = view.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.brightnessComponent < 0.4 { dark += 1 } } }
            check("the words above it are still there", dark > 60 && page.textLayoutManager == nil)
            check("your places are saved, without any words", !read(".drawings").contains("Clean") && read(".drawings").contains(Layout.key(drawn)))
            check("the page shows it the way you put it", Layout.of(drawn).map { l in l.spots.indices.allSatisfy { far(l.spots[$0], mine.spots[$0]) < 0.2 } } == true)
            check("and you see it as a drawing", page.drawn.count == 1 && panel.firstResponder === page)
            type("after it"); enter(); check("writing goes on below", page.string.hasSuffix("Clean -> Report\nafter it\n") && page.drawn.count == 1)
            let card = page.drawn[0].area; tap(page.convert(NSPoint(x: card.midX, y: card.midY), to: nil)); wait(0.2)
            check("a click on it opens it again", model.sketch?.pipeline.names == ["Extract", "Clean", "Load", "Report"])
            check("with every box where you left it", sk.free && sk.spots.indices.allSatisfy { far(sk.spots[$0], mine.spots[$0]) < 0.2 })
            sk.tidy(); check("Tidy up puts them in neat rows", !sk.free && sk.canUndo); sk.undo()
            do { let links = sk.pipeline.links; sk.remove(1); check("deleting a box makes no new arrows", sk.pipeline.links.allSatisfy { l in links.contains { $0.from == (l.from > 0 ? l.from + 1 : 0) && $0.to == (l.to > 0 ? l.to + 1 : 0) } }) }
            while sk.canUndo { sk.undo() }; model.endSketch(); wait(0.3); check("Undo brings everything back", page.string.contains("Extract -> Clean -> Load"))
            let whole = page.string, where_ = Layout.saved
            model.draw(NSRange(location: 16, length: 0)); wait(0.3); sk.add(after: 3); sk.endName(); sk.nudge(0, 40); wait(1.2)
            check("a change is written by itself", page.string.contains("Report -> Step 5")); while sk.canUndo { sk.undo() }; model.endSketch(); settle()
            check("and Undo still brings everything back", page.string == whole && Layout.saved == where_ && read(".draft").contains("Clean -> Report") && !read(".draft").contains("Step 5"))
            if let r = page.string.range(of: "Load") { page.put("Store", NSRange(r, in: page.string)) }; wait(0.3)
            let shown = Pipeline("Extract -> Clean -> Store\nClean -> Report"); check("a renamed box does not move the others", Layout.of(shown).map { far($0.spots[1], mine.spots[1]) < 1 && far($0.spots[0], mine.spots[0]) < 1 } == true)
            if let r = page.string.range(of: "Store") { page.put("Load", NSRange(r, in: page.string)) }; caretToEnd(); settle()
        },
        "ask": {  // the AI draws, and improves
            func shoot(_ name: String) { let task = Process(); task.launchPath = "/usr/sbin/screencapture"; task.arguments = ["-x", "-o", "-l\(panel.windowNumber)", pictures + "/" + name + ".png"]; try? task.run(); task.waitUntilExit() }
            func send(_ kind: NSEvent.EventType, _ at: NSPoint, _ clicks: Int = 1) {
                panel.sendEvent(NSEvent.mouseEvent(with: kind, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!); wait(0.04)
            }
            var sk: Sketch { model.sketch! }
            func win(_ p: CGPoint) -> NSPoint { let at = sk.at(p); return NSPoint(x: boardAt.x + at.x, y: panel.frame.height - (boardAt.y + at.y)) }
            func spot(_ box: Int, _ dx: CGFloat = 0, _ dy: CGFloat = 0) -> NSPoint { let p = win(sk.spots[box]); return NSPoint(x: p.x + dx, y: p.y - dy) }
            func far(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
            var corner: NSPoint { NSPoint(x: boardAt.x + 9, y: panel.frame.height - boardAt.y - sk.area.height + 9) }  // an empty place
            func taller() { let f = panel.frame; panel.setFrame(NSRect(x: f.minX, y: f.maxY - 700, width: f.width, height: 700), display: true); wait(0.4) }
            func drag(_ from: NSPoint, _ to: NSPoint) {
                send(.leftMouseDown, from); for i in 1...4 { send(.leftMouseDragged, NSPoint(x: from.x + (to.x - from.x) * CGFloat(i) / 4, y: from.y + (to.y - from.y) * CGFloat(i) / 4)) }
                send(.leftMouseUp, to); wait(0.35)
            }
            func tap(_ at: NSPoint, _ times: Int = 1) { for n in 1...times { send(.leftMouseDown, at, n); send(.leftMouseUp, at, n) }; wait(0.35) }
            func point(_ at: NSPoint) { Mouse.Spot.last?.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: at, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!) }
            bar.set(open: true); wait(0.7); type("sales"); enter(); model.draw(); wait(0.5); shoot("ask-new")
            sk.want = "how an order works"; model.askForDrawing(); wait(0.4); shoot("ask-busy"); check("it shows that the AI is working", sk.thinking != nil && panel.drawing() == nil)
            for _ in 0..<30 where model.sketch?.thinking != nil { wait(0.1) }; wait(0.3); shoot("ask-drawn")
            check("the AI draws what you say", sk.pipeline.names == ["Order", "Pay", "Pack", "Cancel", "Ship"] && sk.pipeline.links.count == 4 && sk.want.isEmpty && sk.asks)
            panel.makeFirstResponder(nil); drag(spot(0), spot(0, -10, 40)); let mine = sk.spots, was = sk.pipeline; check("you can go on yourself", sk.free)
            model.askForDrawing(); for _ in 0..<30 where model.sketch?.thinking != nil { wait(0.1) }; wait(1.3); shoot("ask-better")
            check("the page stands still when it saves", page.enclosingScrollView!.documentVisibleRect.insetBy(dx: 0, dy: -2).contains(page.board!.frame) && read(".draft").contains("Check stock"))
            check("with no words it improves it", sk.pipeline.names.contains("Check stock") && sk.pipeline.links.count == 5 && !sk.news.isEmpty)
            check("your boxes stay where you put them", was.names.indices.allSatisfy { i in sk.pipeline.names.firstIndex(of: was.names[i]).map { far(sk.spots[$0], mine[i]) < 1 } ?? false } && Layout.spread(sk.spots, sk.box) == 1)
            sk.undo(); check("one Undo brings yours back", sk.pipeline == was && sk.spots == mine)
            sk.want = "nonsense"; model.askForDrawing(); for _ in 0..<30 where model.sketch?.thinking != nil { wait(0.1) }; check("no drawing changes nothing, and it says so", sk.pipeline == was && sk.news.contains("Try other words") && sk.want == "nonsense")
            sk.want = "more"; model.askForDrawing(); wait(0.2); page.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: page.convert(NSPoint(x: 60, y: 8), to: nil), modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!); check("a click on the page does not lose the AI's work", model.sketch === sk && sk.thinking != nil); escape(); check("Esc stops it, and the drawing stays open", model.sketch != nil && sk.thinking == nil); wait(1.4); check("a late answer changes nothing", sk.pipeline == was)
            escape(); check("Esc closes the line first", model.sketch != nil && !sk.asks); model.askForDrawing(); wait(0.1); model.endSketch(); wait(1.4); settle(); check("closing it while the AI works keeps yours", model.sketch == nil && read(".draft").contains("Order -> Pay") && !read(".draft").contains("Check stock"))
        },
        "inline": {  // the drawing is changed in the note itself
            func shoot(_ name: String) { let task = Process(); task.launchPath = "/usr/sbin/screencapture"; task.arguments = ["-x", "-o", "-l\(panel.windowNumber)", pictures + "/" + name + ".png"]; try? task.run(); task.waitUntilExit() }
            func send(_ kind: NSEvent.EventType, _ at: NSPoint, _ clicks: Int = 1) {
                panel.sendEvent(NSEvent.mouseEvent(with: kind, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!); wait(0.04)
            }
            var sk: Sketch { model.sketch! }
            func win(_ p: CGPoint) -> NSPoint { let at = sk.at(p); return NSPoint(x: boardAt.x + at.x, y: panel.frame.height - (boardAt.y + at.y)) }
            func spot(_ box: Int, _ dx: CGFloat = 0, _ dy: CGFloat = 0) -> NSPoint { let p = win(sk.spots[box]); return NSPoint(x: p.x + dx, y: p.y - dy) }
            func far(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
            var corner: NSPoint { NSPoint(x: boardAt.x + 9, y: panel.frame.height - boardAt.y - sk.area.height + 9) }  // an empty place
            func taller() { let f = panel.frame; panel.setFrame(NSRect(x: f.minX, y: f.maxY - 700, width: f.width, height: 700), display: true); wait(0.4) }
            func drag(_ from: NSPoint, _ to: NSPoint) {
                send(.leftMouseDown, from); for i in 1...4 { send(.leftMouseDragged, NSPoint(x: from.x + (to.x - from.x) * CGFloat(i) / 4, y: from.y + (to.y - from.y) * CGFloat(i) / 4)) }
                send(.leftMouseUp, to); wait(0.35)
            }
            func tap(_ at: NSPoint, _ times: Int = 1) { for n in 1...times { send(.leftMouseDown, at, n); send(.leftMouseUp, at, n) }; wait(0.35) }
            func point(_ at: NSPoint) { Mouse.Spot.last?.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: at, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!) }
            bar.set(open: true); wait(0.7); type("sales"); enter(); type("Extract -> Clean -> Load"); enter(); type("after"); settle()
            func onPage(_ box: Int, _ dx: CGFloat = 0, _ dy: CGFloat = 0) -> NSPoint { page.displayIfNeeded(); let b = page.drawn[0].boxes[box]; return page.convert(NSPoint(x: b.midX + dx, y: b.midY + dy), to: nil) }
            wait(0.2); let from = onPage(1); drag(from, NSPoint(x: from.x + 20, y: from.y - 50)); shoot("inline-open")
            check("one press on a box in the note moves it", model.sketch != nil && sk.free && sk.spots[1].y - sk.spots[0].y > 35 && abs(sk.spots[0].y - sk.spots[2].y) < 1)
            check("the words around it stay", page.string.hasPrefix("sales\n") && page.string.hasSuffix("\nafter"))
            let card = page.board!.frame, visible = page.enclosingScrollView!.documentVisibleRect; check("you see all of it", visible.insetBy(dx: 0, dy: -2).contains(card))
            sk.name = ""; page.window?.makeFirstResponder(nil); sk.picked = 1; key("\u{7f}", 51); check("Delete deletes the picked box", sk.pipeline.names.count == 2); sk.undo()
            do { let field = NSTextView(frame: .zero); page.superview!.addSubview(field); panel.makeFirstResponder(field); sk.picked = 1; key("\u{7f}", 51); check("but not while you type somewhere else", sk.pipeline.names.count == 3); field.removeFromSuperview(); panel.makeFirstResponder(nil) }
            let line = (page.string as NSString).range(of: "after"), l = page.layoutManager!
            let spotAfter: NSPoint = { let r = l.boundingRect(forGlyphRange: l.glyphRange(forCharacterRange: line, actualCharacterRange: nil), in: page.textContainer!); return NSPoint(x: r.maxX + 40, y: r.midY + page.textContainerInset.height) }()
            page.scrollToVisible(NSRect(x: 0, y: spotAfter.y - 10, width: 10, height: 20)); wait(0.1)
            send(.leftMouseDown, page.convert(spotAfter, to: nil)); wait(0.3); shoot("inline-done")
            check("a click beside it ends it, with the cursor there", model.sketch == nil && page.board == nil && panel.firstResponder === page && page.selectedRange().location == (page.string as NSString).length)
            type("!"); check("and you write on", page.string.hasSuffix("after!")); settle()
            page.scroll(.zero); wait(0.2); tap(onPage(0), 2); check("a double click on a box in the note renames it", model.sketch?.naming == 0)
            type("Get"); key("\r", 36); wait(0.3); model.endSketch(); settle(); check("the new name is saved", read(".draft").contains("Get -> Clean -> Load"))
            let whole = page.string; page.setSelectedRange(NSRange(location: 5, length: 0)); model.draw(); wait(0.4); shoot("inline-new"); check("a new one opens in the page", model.sketch?.fresh == true && page.board != nil && page.drawn.count == 1)
            model.endSketch(); settle(); check("drawing nothing leaves nothing", page.string == whole && page.board == nil)
            page.setSelectedRange(NSRange(location: 5, length: 0)); model.draw(); wait(0.3); sk.use("X -> Y -> Z"); model.endSketch(); settle(); page.display(); check("two drawings stay two", page.drawn.count == 2 && page.string.contains("X -> Y -> Z\n\nGet"))
            page.setSelectedRange(NSRange(location: 5, length: 0)); let f = panel.frame; panel.setFrame(NSRect(x: f.minX, y: f.minY, width: 700, height: 400), display: true); wait(0.4)
            page.scrollToVisible(page.drawn[0].area); wait(0.2); model.draw(page.drawn[0].range); wait(0.4); sk.picked = 1; wait(0.2); shoot("inline-small"); check("it fits the smallest window", sk.spots.indices.allSatisfy { let r = sk.at(sk.frame($0).origin); return r.x >= 0 && r.y >= 0 } && sk.area.height > 100)
            let old = sk.pipeline; panel.setFrame(f, display: true); wait(0.4); check("and grows with it", abs(page.board!.frame.width - page.frame.width) < 100 && sk.pipeline == old)
            do { page.setSelectedRange(NSRange(location: 0, length: 0)); while sk.pipeline.names.count > 1 { sk.picked = 0; key("\u{7f}", 51) }; sk.picked = 0; key("\u{7f}", 51); key("\u{7f}", 51); check("Delete never deletes the last box", sk.pipeline.names.count == 1 && sk.news.contains("red x")); while sk.canUndo { sk.undo() }
                let left = page.string; model.deleteSketch(); settle(); page.display(); check("the red x of an open drawing deletes it", model.sketch == nil && page.drawn.count == 1 && page.string != left && page.string.contains("Get")); model.draw(page.drawn[0].range); wait(0.3) }
            model.showSettings(true); check("Settings end it", model.sketch == nil && page.board == nil); model.showSettings(false)
        },
        "loose": {  // pulling arrows from the +
            func shoot(_ name: String) { let task = Process(); task.launchPath = "/usr/sbin/screencapture"; task.arguments = ["-x", "-o", "-l\(panel.windowNumber)", pictures + "/" + name + ".png"]; try? task.run(); task.waitUntilExit() }
            func send(_ kind: NSEvent.EventType, _ at: NSPoint, _ clicks: Int = 1) {
                panel.sendEvent(NSEvent.mouseEvent(with: kind, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!); wait(0.04)
            }
            var sk: Sketch { model.sketch! }
            func win(_ p: CGPoint) -> NSPoint { let at = sk.at(p); return NSPoint(x: boardAt.x + at.x, y: panel.frame.height - (boardAt.y + at.y)) }
            func spot(_ box: Int, _ dx: CGFloat = 0, _ dy: CGFloat = 0) -> NSPoint { let p = win(sk.spots[box]); return NSPoint(x: p.x + dx, y: p.y - dy) }
            func far(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
            var corner: NSPoint { NSPoint(x: boardAt.x + 9, y: panel.frame.height - boardAt.y - sk.area.height + 9) }  // an empty place
            func taller() { let f = panel.frame; panel.setFrame(NSRect(x: f.minX, y: f.maxY - 700, width: f.width, height: 700), display: true); wait(0.4) }
            func drag(_ from: NSPoint, _ to: NSPoint) {
                send(.leftMouseDown, from); for i in 1...4 { send(.leftMouseDragged, NSPoint(x: from.x + (to.x - from.x) * CGFloat(i) / 4, y: from.y + (to.y - from.y) * CGFloat(i) / 4)) }
                send(.leftMouseUp, to); wait(0.35)
            }
            func tap(_ at: NSPoint, _ times: Int = 1) { for n in 1...times { send(.leftMouseDown, at, n); send(.leftMouseUp, at, n) }; wait(0.35) }
            func point(_ at: NSPoint) { Mouse.Spot.last?.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: at, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!) }
            bar.set(open: true); wait(0.7); taller(); type("sales"); enter(); type("Extract -> Clean -> Load"); enter(); type("Clean -> Report"); enter(); settle()
            model.draw(NSRange(location: 6, length: 0)); wait(0.5); tap(corner); sk.nudge(0, 0)
            sk.picked = 0; sk.nudge(0, 10); sk.nudge(0, -10); sk.picked = nil  // arranged by hand from here
            do {
                let steps = sk.pipeline, places = sk.spots
                tap(spot(0)); tap(win(sk.dot(0, sk.sides(0)[0]))); escape(); check("Esc stops an arrow, and the drawing stays open", model.sketch != nil && sk.pull == nil && sk.pipeline == steps && sk.loose.isEmpty)
                tap(spot(0)); tap(win(sk.dot(0, sk.sides(0)[0])), 2); check("a double click on + is one click", sk.pull != nil && sk.loose.isEmpty)
                let free = NSPoint(x: spot(0).x + 10, y: spot(0).y + 90); tap(free); shoot("draw-loose")
                check("a click on an empty place leaves the arrow there", sk.loose.count == 1 && far(sk.at(sk.loose[0].at), CGPoint(x: free.x - boardAt.x, y: panel.frame.height - free.y - boardAt.y)) < 2 && sk.pipeline == steps && sk.spots == places)
                drag(spot(0), spot(0, -10, -40)); check("its free end stays when the box moves", sk.loose.count == 1 && far(win(sk.loose[0].at), free) < 2); sk.undo()
                let kept = sk.layout; wait(1); check("a loose arrow is saved", Layout.of(sk.pipeline)?.loose.count == 1 && read(".drawings").contains("loose") && kept.loose.count == 1)
                drag(win(sk.loose[0].at), spot(3)); check("its end goes to a box later", sk.loose.isEmpty && sk.pipeline.links.contains(.init(from: 0, to: 3))); sk.undo()
                point(corner); point(win(sk.wire(sk.pipeline.links.count).middle)); tap(win(sk.cross(sk.pipeline.links.count))); check("and x deletes it", sk.loose.isEmpty && sk.pipeline == steps)
                tap(spot(0)); drag(win(sk.dot(0, sk.sides(0)[0])), NSPoint(x: spot(0).x, y: spot(0).y + 100)); check("dropping + on empty space leaves an arrow, not a box", sk.loose.count == 1 && sk.pipeline.names.count == 4); sk.undo()
                sk.start(0); wait(0.35); let was = sk.spots[0]; drag(spot(0), spot(0, 20, 50)); check("a box moves also while you name it", far(sk.spots[0], was) > 20 && sk.naming == nil); sk.undo(); wait(0.2)
                check("all of it can be undone", sk.pipeline == steps && sk.loose.isEmpty && sk.spots.indices.allSatisfy { far(sk.spots[$0], places[$0]) < 0.1 })
            }
            model.endSketch(); settle()
        },
        "starts": {  // a new drawing, and one that was deleted
            func shoot(_ name: String) { let task = Process(); task.launchPath = "/usr/sbin/screencapture"; task.arguments = ["-x", "-o", "-l\(panel.windowNumber)", pictures + "/" + name + ".png"]; try? task.run(); task.waitUntilExit() }
            var sk: Sketch { model.sketch! }
            bar.set(open: true); wait(0.7); type("sales"); enter(); wait(0.2)
            model.draw(NSRange(location: (page.string as NSString).length, length: 0)); wait(0.4); shoot("draw-start"); check("ready starts are offered", sk.fresh)
            sk.use(SketchView.starts[1].text); wait(0.3); shoot("draw-ready"); check("one click makes a whole pipeline", sk.pipeline.names.count == 5); sk.undo()
            sk.start(0); sk.name = "One -> Two -> Three"; sk.endName(); check("a typed list becomes boxes", sk.pipeline.names == ["One", "Two", "Three"]); model.endSketch(); settle(); wait(0.2)
            let gone = page.string as NSString; _ = gone; page.display(); model.deleteDrawing(page.drawn[0].range); wait(0.2)
            page.undoManager?.removeAllActions(); settle(); check("a deleted drawing is kept", model.removed?.text.isEmpty == false && !read(".removed_drawing").isEmpty)
            guard let last = model.removed else { check("there is one to bring back", false); return }; model.draw(); wait(0.4); shoot("draw-back"); sk.use(last.text, last.layout); model.endSketch(); settle(); check("and one click brings it back", page.string.contains(last.text.components(separatedBy: "\n")[0]) && page.drawn.count == 1)
        },
        "hidden": {  // the words of a drawing
            func shoot(_ name: String) { let task = Process(); task.launchPath = "/usr/sbin/screencapture"; task.arguments = ["-x", "-o", "-l\(panel.windowNumber)", pictures + "/" + name + ".png"]; try? task.run(); task.waitUntilExit() }
            func hiddenAll(_ text: String) -> Bool {
                let l = page.layoutManager!, r = (page.string as NSString).range(of: text), g = l.glyphIndexForCharacter(at: r.location)
                return r.location != NSNotFound && page.textStorage!.attribute(.foregroundColor, at: r.location, effectiveRange: nil) as? NSColor == .clear && l.lineFragmentUsedRect(forGlyphAt: g, effectiveRange: nil).height < 1
            }
            func back() { key("\u{7f}", 51); wait(0.15) }
            let flow = "A -> B -> C\nB -> D"
            bar.set(open: true); wait(0.7); steps = true
            type("title"); enter(); type("A -> B -> C"); wait(0.2); check("while you type it you see it", !hiddenAll("A -> B") && page.drawn.isEmpty)
            enter(); type("B -> D"); enter(); type("end"); wait(0.3); shoot("hidden-rough")
            check("then only the drawing shows", hiddenAll("A -> B") && hiddenAll("B -> D") && page.drawn.count == 1 && page.string == "title\n" + flow + "\nend")
            let l = page.layoutManager!, endAt = (page.string as NSString).range(of: "end").location, y = l.lineFragmentRect(forGlyphAt: l.glyphIndexForCharacter(at: endAt), effectiveRange: nil).minY + page.textContainerInset.height
            check("the text goes on right below it, on its line", y >= page.drawn[0].area.maxY - 3 && y - page.drawn[0].area.maxY < page.line && abs((y - page.textContainerInset.height).truncatingRemainder(dividingBy: page.line)) < 0.5)
            step { page.moveUp(nil) }; check("Up goes past it", page.selectedRange().location <= 5); page.moveDown(nil); check("Down too", page.selectedRange().location >= endAt)
            let full = page.string
            page.setSelectedRange(NSRange(location: endAt, length: 0)); for _ in 0..<5 { back() }; check("Backspace under it never deletes it", page.string == full)
            page.setSelectedRange(NSRange(location: 5, length: 0)); for _ in 0..<5 { step { page.deleteForward(nil) } }; check("Delete above it does not either", page.string == full)
            page.setSelectedRange(NSRange(location: endAt, length: 0)); step { page.deleteWordBackward(nil) }; step { page.deleteToBeginningOfLine(nil) }; check("nor the other delete keys", page.string == full)
            page.selectAll(nil); wait(0.1); shoot("hidden-all"); back(); wait(0.2); check("Select all and Delete keeps the drawing", page.string == flow + "\n" && page.drawn.count == 1); command("z"); wait(0.2); check("undo brings the words back", page.string == full)
            page.selectAll(nil); type("new"); wait(0.2); check("typing over everything keeps it too", page.string == "new\n" + flow + "\n"); for _ in 0..<3 { command("z") }; wait(0.2); check("and undo", page.string == full)
            page.display(); let x = page.drawn[0].cross; shoot("hidden-cross"); step { panel.sendEvent(NSEvent.mouseEvent(with: .leftMouseDown, location: page.convert(NSPoint(x: x.midX, y: x.midY), to: nil), modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }; wait(0.3)
            check("its x deletes it", page.string == "title\nend" && page.drawn.isEmpty && model.sketch == nil); steps = true
            command("z"); wait(0.2); check("undo brings it back", page.string == full)
            page.setSelectedRange(NSRange(location: 5, length: 0)); type("s"); step { page.deleteForward(nil) }; check("Delete above it does not break it", page.string.contains("titles\n" + flow + "\n"))
            page.setSelectedRange(NSRange(location: 0, length: 0)); step { page.insertText("", replacementRange: NSRange(location: 0, length: 7)) }; wait(0.2)
            check("it can come first", page.string == flow + "\nend" && page.drawn.count == 1)
            page.setSelectedRange(NSRange(location: (flow as NSString).length + 1, length: 0)); step { page.moveUp(nil) }; type("top"); wait(0.2); check("Up makes a line above it", page.string == "top\n" + flow + "\nend"); shoot("hidden-top")
            let all = page.string as NSString; step { page.insertText("", replacementRange: NSRange(location: all.length - 4, length: 4)) }; wait(0.2)
            page.setSelectedRange(NSRange(location: (page.string as NSString).length, length: 0)); type("after"); check("words after it get their own line", page.string == "top\n" + flow + "\nafter")
            var broken = 0  // typing and deleting everywhere, like somebody in a hurry
            for _ in 0..<300 {
                let n = (page.string as NSString).length; page.setSelectedRange(NSRange(location: Int.random(in: 0...n), length: 0))
                switch Int.random(in: 0...4) { case 0: step { page.deleteForward(nil) }; case 1, 2: step { page.insertText("k", replacementRange: page.selectedRange()) }; case 3: step { page.insertText("\n", replacementRange: page.selectedRange()) }; default: if page.selectedRange().length == 0 { step { page.deleteBackward(nil) } } }
                page.setSelectedRange(NSRange(location: 0, length: 0))
                if !("\n" + page.string + "\n").contains("\n" + flow + "\n") { broken += 1 }
            }
            check("300 random keys around it never break it", broken == 0); settle()
        },
        "pen": {  // writing by hand, on the same paper a phone gets
            func ask(_ script: String) -> Any? {
                var out: Any?, back = false
                model.ink?.web.evaluateJavaScript(script) { value, _ in out = value; back = true }
                let end = Date().addingTimeInterval(4)
                while !back && Date() < end { wait(0.03) }
                return out
            }
            func until(_ test: () -> Bool) -> Bool {
                let end = Date().addingTimeInterval(8)
                while !test() && Date() < end { wait(0.05) }
                return test()
            }
            let lines = "for (const y of [120, 240]) { const e = (t, x, p) => L.dispatchEvent(new PointerEvent(t, {pointerId: 1, pointerType: 'pen', pressure: p, clientX: x, clientY: 120 + y + x / 9, buttons: 1, bubbles: true})); e('pointerdown', 90, .2); for (let i = 1; i < 30; i++) e('pointermove', 90 + i * 12, .2 + i / 40); e('pointerup', 440, 0) } strokes.size"
            type("before"); enter()
            press("Write or draw with a pen")
            check("the pen button opens a paper", model.ink != nil && until { ask("strokes.size") as? Int == 0 && ask("rev > 0") as? Bool == true })
            check("its place is in the note", page.string.contains("[pen:"))
            press("Back (⌘[)")
            check("Back leaves it, and an empty paper goes again", model.ink == nil && !page.string.contains("[pen:") && page.string.hasPrefix("before"))
            settle()
            type("/draw"); enter()
            check("/draw opens one too", model.ink != nil && until { ask("rev > 0") as? Bool == true })
            check("a pen writes", ask(lines) as? Int == 2)
            check("⌘Z is for the paper", { command("z"); return until { ask("strokes.size") as? Int == 1 } }())
            panel.makeFirstResponder(model.ink?.web)
            _ = ask("redo(); 1")
            let id = model.ink!.id
            check("its lines are counted", until { model.ink?.count == 2 })
            wait(0.3); let task = Process(); task.launchPath = "/usr/sbin/screencapture"; task.arguments = ["-x", "-o", "-l\(panel.windowNumber)", pictures + "/pen-paper.png"]; try? task.run(); task.waitUntilExit()
            _ = ask("finish(); 1")
            check("Done goes back to the note", until { model.ink == nil } && page.string.contains("[pen:\(id)]"))
            check("and the note shows it", until { (page.inks[id]?.size.width ?? 0) > 0 })
            settle()
            check("it is in the draft", model.draft.contains("[pen:\(id)]"))
            type("after"); enter()
            check("you write on below it", page.string.contains("[pen:\(id)]\n") && page.string.contains("after"))
            picture("pen-note")
            if let area = page.drawn.first?.area {
                let at = page.convert(NSPoint(x: area.midX, y: area.midY), to: nil)
                for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    panel.sendEvent(NSEvent.mouseEvent(with: kind, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!); wait(0.05)
                }
            }
            check("a click opens it again", until { ask("strokes.size") as? Int == 2 })
            escape()
            check("Esc goes back to the note", model.ink == nil && model.open)
            page.undoManager?.removeAllActions(); steps = true
            if let cross = page.drawn.first { step { page.deleteDrawing(cross.range) } }
            steps = false
            check("the x takes it out", !page.string.contains("[pen:"))
            command("z")
            check("⌘Z brings it back", page.string.contains("[pen:\(id)]"))
        },
        "drawnote": {
            func shoot(_ name: String) { let task = Process(); task.launchPath = "/usr/sbin/screencapture"; task.arguments = ["-x", "-o", "-l\(panel.windowNumber)", pictures + "/" + name + ".png"]; try? task.run(); task.waitUntilExit() }
            func send(_ kind: NSEvent.EventType, _ at: NSPoint, _ clicks: Int = 1) {
                panel.sendEvent(NSEvent.mouseEvent(with: kind, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!); wait(0.04)
            }
            func tap(_ at: NSPoint, _ times: Int = 1) { for n in 1...times { send(.leftMouseDown, at, n); send(.leftMouseUp, at, n) }; wait(0.35) }
            bar.set(open: true); wait(0.7)
            openTitled("Khmer OCR Model Development"); wait(0.4); shoot("draw-note"); check("the flow of a finished note is drawn", page.drawn.count == 1)
            let there = page.drawn[0].area; page.scrollToVisible(there); wait(0.2); tap(page.convert(NSPoint(x: there.midX, y: there.midY), to: nil)); wait(0.2)
            model.sketch?.add(after: 1); model.sketch?.name = "Check"; escape(); wait(0.3)
            if model.sketch != nil { model.sketch?.start(4); model.sketch?.name = "Check"; model.endSketch() }
            settle(); check("a change is saved in the note", read("Notes/Computer Vision/Khmer OCR Model Development/Khmer OCR Model Development.txt").contains("Image -> CRNN -> CTC -> Text\nCRNN -> Check"))
            panel.setFrame(NSRect(x: panel.frame.minX, y: panel.frame.minY - 200, width: 700, height: 640), display: true); wait(0.5)
            page.scrollToVisible(page.drawn[0].area); wait(0.3); shoot("draw-narrow"); check("on a narrow page it still fits", page.drawn[0].area.width < page.frame.width)
            let began = Date(); var least = 1.0, calm = true
            for w in stride(from: 700, through: 1300, by: 25) {
                panel.setFrame(NSRect(x: panel.frame.minX, y: panel.frame.minY, width: CGFloat(w), height: 400 + CGFloat(w % 7) * 40), display: true); wait(0.06)
                let tall = page.frame.height, one = page.drawn.first?.area ?? .zero; wait(0.06)
                calm = calm && abs(page.frame.height - tall) < 1 && page.drawn.first?.area == one; least = min(least, Double(one.width))
            }
            check("25 window sizes: the drawing is there and stands still", calm && least > 0.9 && Date().timeIntervalSince(began) < 8)
        },
        "suggest": {
            func shoot(_ name: String) { let task = Process(); task.launchPath = "/usr/sbin/screencapture"; task.arguments = ["-x", "-o", "-l\(panel.windowNumber)", pictures + "/" + name + ".png"]; try? task.run(); task.waitUntilExit() }
            let player = model.player
            func found() { let end = Date().addingTimeInterval(9); wait(0.3); while (player.looking || !model.idle) && Date() < end { wait(0.05) }; wait(0.2) }
            func about(_ word: String) -> Bool { player.heading == Player.note && !player.videos.isEmpty && player.videos.allSatisfy { $0.title.contains(word) } }
            bar.set(open: true); wait(0.7)
            check("it is off until you turn it on", !model.autoSuggest)
            openTitled("Upcoming IR and ML Exams"); _ = bar.shortcut("3"); found()
            check("off: songs, not your note", player.heading == Player.songs)
            model.show(.notes); wait(0.3); model.suggest(); wait(0.5); shoot("suggest-reading"); found(); shoot("suggest-found")
            check("the button finds videos about the note", model.tab == .youtube && about("ranking"))
            player.find(["do": "songs"], Player.songs); found(); openTitled("Khmer OCR Model Development"); found()
            check("off: another note changes nothing", player.heading == Player.songs)
            model.autoSuggest = true; found(); check("turned on, it starts with this note", about("OCR") && UserDefaults.standard.bool(forKey: "autoSuggest"))
            openTitled("Upcoming IR and ML Exams"); found(); check("another note, other videos", about("ranking"))
            model.show(.notes); openTitled("Khmer OCR Model Development"); found(); check("not while the tab is closed", about("ranking"))
            model.show(.youtube); found(); check("but when you come back", about("OCR"))
            model.write(); settle(); type("airflow pipeline for the sales data"); wait(0.5); check("not in the middle of a line", about("OCR")); enter(); wait(5.4); found(); shoot("suggest-rough")
            check("also for a rough note, after a pause", about("airflow") && page.string.hasPrefix("airflow"))
            model.showSettings(true); wait(0.5); picture("settings"); model.showSettings(false); wait(0.3)
        },
        "list": {
            func shoot(_ name: String) { let task = Process(); task.launchPath = "/usr/sbin/screencapture"; task.arguments = ["-x", "-o", "-l\(panel.windowNumber)", pictures + "/" + name + ".png"]; try? task.run(); task.waitUntilExit() }
            bar.set(open: true); wait(0.7); shoot("list-shown")
            let narrow = model.page.frame.width; press("Hide your notes (⌘\\)"); wait(0.3); shoot("list-hidden")
            check("one click hides search and notes", model.listHidden && model.page.frame.width > narrow + 250)
            check("the cursor is on the page", panel.firstResponder === model.page)
            _ = bar.shortcut("f"); wait(0.6)
            check("search opens over the page with the cursor in it", model.finding && panel.firstResponder is NSTextView && panel.firstResponder !== model.page)
            escape(); shoot("list-hidden-page"); press("Show your notes (⌘\\)"); wait(0.3)
            check("the same button shows it again", !model.listHidden && abs(model.page.frame.width - narrow) < 2)
            _ = bar.shortcut("\\"); wait(0.5); _ = bar.shortcut(","); wait(0.4)
            check("settings still open without the list", model.settings); shoot("list-settings"); model.showSettings(false)
            press("Close (Esc)"); wait(0.6); check("close still works without the list", !model.open); model.listHidden = false
        },
        "motion": {
            let sheet = panel.frame
            func run(_ open: Bool) -> [Double] {
                frameTimes = []
                let asked = CACurrentMediaTime()
                if open { bar.set(open: true) } else { model.close() }
                wait(0.6)
                let times = Array(Set(frameTimes)).sorted().filter { $0 >= asked }
                var steps: [Double] = [], last = asked
                for time in times where time - last > 0.002 { steps.append((time - last) * 1000); last = time }
                print("time ", open ? "open " : "close", steps.count, "frames, first", Int(steps.first ?? -1), "ms, slowest after that", Int(steps.dropFirst().max() ?? -1), "ms")
                return steps
            }
            for _ in 1...3 {
                let closed = run(false); check("closing moves in steps and ends as the small bar", closed.count > 6 && panel.frame.height < 40)
                let opened = run(true); check("opening moves in steps and ends where it was", opened.count > 8 && panel.frame == sheet)
            }
            for _ in 1...3 { model.close(); wait(0.09); bar.set(open: true); wait(0.12) }
            wait(0.6); check("quick presses end open", model.open && panel.frame == sheet && page.window != nil)
            model.close(); wait(0.1); bar.set(open: true); wait(0.1); model.close(); wait(0.7)
            check("quick presses end closed", !model.open && panel.frame.height < 40 && model.pillFrame.origin == .zero)
            let logo = bar.logo
            check("the logo stands left of the black bar", logo.isVisible && logo.frame.maxX <= panel.frame.minX + 1 && abs(logo.frame.midY - panel.frame.midY) < 1.5)
            func shoot(_ name: String) { let task = Process(); task.launchPath = "/usr/sbin/screencapture"; task.arguments = ["-x", "-o", "-l\(logo.windowNumber)", pictures + "/" + name + ".png"]; try? task.run(); task.waitUntilExit() }
            shoot("logo-still"); model.open.toggle(); model.open.toggle()
            bar.set(open: true); for i in 1...8 { shoot("logo-write-\(i)") }; wait(0.8); model.close(); wait(1)
            check("the bar is wide", panel.frame.width == 240)

            check("the name fits in the bar", Logo.name.size.width / Logo.name.size.height * 15 < 200)
            let draft = model.draft; model.draft = ""; wait(1.6); shoot("name-resting"); model.draft = "one\ntwo"; wait(0.4); shoot("name-news"); model.draft = ""
            wait(1.6); bar.set(open: true); wait(0.6); model.close(); wait(0.5)
            for i in 1...12 { shoot("wave-\(i)") }; model.draft = draft
            let box = CGRect(x: 0, y: 0, width: 15 * Logo.name.size.width / Logo.name.size.height, height: 15), flat = Wave(passed: 1).path(in: box).boundingRect
            let tops = stride(from: 0.0, through: 1, by: 0.02).map { Wave(passed: $0).path(in: box).boundingRect }
            check("the wave moves the name", tops.contains { abs($0.minY - flat.minY) > 1.5 } && tops.first! == flat && tops.last! == flat)
            check("the wave stays inside the bar", tops.allSatisfy { $0.minY > -5.5 && $0.maxY < 20.5 })
            panel.setFrameOrigin(NSPoint(x: panel.frame.minX - 40, y: panel.frame.minY - 30)); wait(0.1)
            check("the logo follows when you move it", logo.frame.maxX <= panel.frame.minX + 1 && logo.frame.maxX > panel.frame.minX - 4 && abs(logo.frame.midY - panel.frame.midY) < 1.5)
            bar.anchor = NSPoint(x: panel.screen!.visibleFrame.minX, y: panel.frame.maxY); bar.layout()
            check("there is room for it at the edge of the screen", logo.frame.minX >= panel.screen!.visibleFrame.minX); bar.resetPosition()
            bar.set(open: true); wait(0.6); check("the open window has no logo beside it", logo.alphaValue < 0.01 && logo.ignoresMouseEvents); type("still works"); check("you can type after it", page.string == "still works" && page.window?.firstResponder === page)
            model.close(); wait(0.6); slowly = 12
            bar.set(open: true)
            for i in 1...5 { wait(0.42); let task = Process(); task.launchPath = "/usr/sbin/screencapture"
                task.arguments = ["-x", "-o", "-l\(panel.windowNumber)", "\(pictures)/motion-\(i).png"]; try? task.run(); task.waitUntilExit() }
            wait(3); slowly = 1
        }]

    Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { _ in  // not the main queue: replies arrive there
        settle()
        bar.set(open: true)
        wait(0.4)
        cases[name]!()
        UserDefaults.standard.removePersistentDomain(forName: ProcessInfo.processInfo.processName)
        print("done ", name)
        fflush(stdout)
        exit(0)
    }
}
