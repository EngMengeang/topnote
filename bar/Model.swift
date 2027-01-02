// What the bar knows and does. The screens in Views.swift only show this.
import ServiceManagement
import AppKit
import Combine

struct Note: Identifiable, Equatable {
    let key, title, topic: String
    let when: Date
    let color: NSColor
    let hasPDF: Bool
    var star = false  // in Favorites
    var id: String { key }
}

struct Command: Identifiable {
    let name, detail, symbol: String
    var block: String?  // it writes this, and is no command
    var words = ""      // other names for it
    var needsWords = false  // the menu writes it for you, and you finish the line
    var id: String { name }
}

struct Message {
    var text: String
    var buttons: [(String, () -> Void)] = []
    var good = false  // good news, not a problem
    var title = "PDF ready"  // shown with good news
}

struct Todo: Identifiable, Equatable {
    let key, text, note, id: String
}

let blocks = [
    Command(name: "/todo", detail: "To-do list, with a box to tick", symbol: "checkmark.square", block: "[ ] ", words: "check task box"),
    Command(name: "/h1", detail: "Big heading", symbol: "textformat.size.larger", block: "# ", words: "heading title"),
    Command(name: "/h2", detail: "Small heading", symbol: "textformat.size.smaller", block: "## ", words: "heading title"),
    Command(name: "/bullet", detail: "List with points", symbol: "list.bullet", block: "- ", words: "list point"),
    Command(name: "/num", detail: "List with numbers", symbol: "list.number", block: "1. ", words: "list number"),
    Command(name: "/div", detail: "Line between two parts", symbol: "minus", block: "---\n", words: "line divider")]
let draftCommands = blocks + [    Command(name: "/end", detail: "Organize this into a finished note", symbol: "sparkles"),
    Command(name: "/account", detail: "Keep a login private, away from the AI", symbol: "key", needsWords: true),
    Command(name: "/private", detail: "Folder: text, saved without AI", symbol: "lock", needsWords: true),
    Command(name: "/find", detail: "Search inside your notes", symbol: "magnifyingglass", needsWords: true),
    Command(name: "/pdf", detail: "Make a PDF, found by its words", symbol: "doc.richtext", needsWords: true),
    Command(name: "/folders", detail: "List your notes by folder", symbol: "folder"),
    Command(name: "/draw", detail: "Write or draw with a pen, also from a phone or iPad", symbol: "scribble.variable"),
    Command(name: "/pipeline", detail: "Draw a pipeline, or let the AI draw it", symbol: "flowchart"),
    Command(name: "/cancel", detail: "Throw this rough note away", symbol: "trash"),
    Command(name: "/help", detail: "All commands and shortcuts", symbol: "questionmark.circle")]
let noteCommands = draftCommands.filter { $0.block != nil || ["/account", "/find", "/folders", "/draw", "/pipeline", "/help"].contains($0.name) }
    + [Command(name: "/pdf", detail: "Make a PDF of this note", symbol: "doc.richtext")]

enum Tab: String, CaseIterable {
    case notes = "Home", chat = "Chat", youtube = "YouTube"
    var symbol: String { self == .notes ? "house" : self == .chat ? "bubble.left" : "play.rectangle" }
}

final class Model: NSObject, ObservableObject, NSTextViewDelegate {
    @Published var open = false {
        didSet {
            guard open, !oldValue, answered || !chatNotice.isEmpty else { return }
            show(.chat)  // you opened it to read the answer
        }
    }
    @Published private(set) var tab = Tab.notes
    let player = Player()
    @Published var talk: [Said] = []
    @Published var question = ""
    @Published private(set) var asking = false
    @Published private(set) var chatNotice = ""
    @Published private(set) var answered = false  // an answer nobody has seen yet
    @Published var chatFocus = 0
    var chatting = false  // the cursor is in the chat
    @Published var useNotes = UserDefaults.standard.object(forKey: "useNotes") as? Bool ?? true {
        didSet { UserDefaults.standard.set(useNotes, forKey: "useNotes") }
    }
    @Published var pillFrame = CGRect.zero  // where the small bar is inside the window
    @Published var notes: [Note] = []
    @Published var current: String?  // the saved note on the page; nil means the rough one
    @Published var draft = ""  // the rough note, as last saved
    @Published var empty = true
    @Published var dirty = false
    @Published var status = ""
    @Published var working: String?  // a long job, e.g. organizing
    @Published var notice = ""  // something the user must do, e.g. the robot check
    @Published var message: Message?
    @Published var help = false
    @Published private(set) var settings = false
    @Published var gallery = false  // all the looks, inside the settings
    @Published private(set) var folder = ""
    @Published private(set) var pdfLogins = true
    @Published private(set) var version = ""
    let style = Style()
    @Published var ready: String?  // a new note nobody has looked at yet
    @Published var passFiles: [String] = []
    @Published var query = "" { didSet { if query != oldValue { if !query.isEmpty { finding = true }; search() } } }
    @Published var found: [String]?
    @Published var titleHeight: CGFloat = 34
    @Published var finding = false  // the search lies over the page
    func endFind() { finding = false; query = ""; focusPage() }
    // What the search shows: what it found, or the notes you used last.
    var results: [Note] { found == nil ? Array(notes.prefix(8)) : listed }
    func setStar(_ note: Note) {
        send(["star": note.key, "on": !note.star]) { [unowned self] reply in update(reply); status = note.star ? "Removed from Favorites" : "Added to Favorites" }
    }
    // Folders you closed in the list.
    @Published var folded = Set(UserDefaults.standard.stringArray(forKey: "folded") ?? []) { didSet { UserDefaults.standard.set(Array(folded), forKey: "folded") } }
    // MARK: back and forward. Every note, page and tab you come to is remembered.
    struct Place: Equatable { var page: String, key: String?, tab: Tab, list: Player.Asked? }
    @Published private(set) var trail: [Place] = []
    @Published private(set) var ahead: [Place] = []
    private var at: Place?, going: (to: Place, until: Date)?
    var place: Place { Place(page: gallery ? "gallery" : settings ? "settings" : help ? "help" : "note", key: current, tab: tab, list: tab == .youtube ? player.list : nil) }
    var canGoBack: Bool { working == nil && (!trail.isEmpty || settings || help || ink != nil) }
    func track() {  // called after every change
        guard open, page.isEditable, working == nil, renaming == nil else { return }
        let now = place
        if let way = going {
            if now != way.to && Date() < way.until { return }
            going = nil
            at = now
        }
        if let at, at != now { trail = (trail + [at]).suffix(60); ahead = [] }
        at = now
    }
    func goBack() {
        guard working == nil else { return }
        if finding { return endFind() }
        if ink != nil { return endInk() }
        if message != nil { message = nil; return focusPage() }
        if player.big { return watch(false) }
        if let to = next(&trail) { if let at { ahead.append(at) }; go(to) } else if help { help = false; focusPage() } else if settings { showSettings(false) }
    }
    func goAhead() {
        guard working == nil, let to = next(&ahead) else { return }
        if let at { trail.append(at) }
        go(to)
    }
    private func next(_ places: inout [Place]) -> Place? {
        while let one = places.popLast() { if one.key == nil || notes.contains(where: { $0.key == one.key }) { return one } }
        return nil
    }
    private func go(_ to: Place) {
        endRename()
        going = (to, Date().addingTimeInterval(4))
        if to.key != current { if let key = to.key { openNote(key) } else { write() } }
        if to.page == "note" || to.page == "help" { if settings { showSettings(false) }; help = to.page == "help" }
        else { if !settings || gallery { showSettings(true) }; gallery = to.page == "gallery" }
        if to.tab != tab { show(to.tab) }
        if let list = to.list, list != player.list { player.find(list.body, list.name) }
        track()
    }

    func fold(_ name: String) { if folded.contains(name) { folded.remove(name) } else { folded.insert(name) } }
    @Published var highlighted: String?
    // The folder you picked for the rough note. None: the AI chooses one.
    @Published var into = UserDefaults.standard.string(forKey: "into") {
        didSet { UserDefaults.standard.set(into, forKey: "into") }
    }
    // The name you gave the rough note. None: "Untitled", and the AI writes the title.
    @Published var draftName = UserDefaults.standard.string(forKey: "draftName") {
        didSet { UserDefaults.standard.set(draftName, forKey: "draftName") }
    }
    var untitled: Bool { into != nil && (current == nil || !draft.isEmpty) }  // shown in its folder
    @Published private(set) var renaming: String?  // "draft", "note:" and its key, or "folder:" and its name
    @Published var newName = ""
    @Published private(set) var onPage = false  // the name is typed in the title, not in the list
    private var renamed: [String: String] = [:]  // what the last rename changed
    var folders: [String] { Set(notes.map(\.topic)).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
    func write(in folder: String) {
        guard working == nil else { return }
        if renaming != nil { return endRename { [unowned self] in write(in: renamed["folder:" + folder] ?? folder) } }
        into = folder
        byFolder = true
        write()
        if !empty { status = "This rough note will go to \(folder)" }
    }
    @Published var byFolder = UserDefaults.standard.object(forKey: "byFolder") as? Bool ?? true {
        didSet { UserDefaults.standard.set(byFolder, forKey: "byFolder") }
    }
    @Published var searchFocus = 0 { didSet { slash = []; highlighted = results.first?.key; finding = true } }  // goes up by one to ask for the cursor
    // Without the search and the notes list, the page has the whole window.
    @Published var listHidden = UserDefaults.standard.bool(forKey: "listHidden") {
        didSet { UserDefaults.standard.set(listHidden, forKey: "listHidden") }
    }
    // How wide the side with Notes, Chat and YouTube is, at normal text size. You drag its edge.
    static let usualSide: CGFloat = 264
    @Published var side = UserDefaults.standard.object(forKey: "side") as? CGFloat ?? Model.usualSide
    func keepSide() { UserDefaults.standard.set(side, forKey: "side") }
    func sideWidth(in all: CGFloat) -> CGFloat { max(248 * zoom, min(side * zoom, all - 330 * zoom)) }  // the page keeps its room
    @Published var full = UserDefaults.standard.bool(forKey: "full") {  // the open page fills the screen
        didSet { UserDefaults.standard.set(full, forKey: "full") }
    }
    var fill: () -> Void = {}
    @Published var autoSuggest = UserDefaults.standard.bool(forKey: "autoSuggest") {
        didSet {
            UserDefaults.standard.set(autoSuggest, forKey: "autoSuggest")
            if autoSuggest { suggested = nil; suggestByItself() }
        }
    }
    private var suggested: (key: String, text: String)?, pause: Timer?
    func toggleList() {
        listHidden.toggle()
        if listHidden { focusPage() }
    }
    @Published var slash: [Command] = []
    @Published var slashIndex = 0
    @Published var slashPoint = CGPoint.zero
    @Published var zoom: CGFloat = 1

    let page = Page(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    var changeZoom: (CGFloat) -> Void = { _ in }
    var resetZoom: () -> Void = {}
    var ask: (_ folders: Bool, @escaping (URL) -> Void) -> Void = { _, _ in }  // the Mac's own choose window
    var menu: () -> NSMenu? = { nil }  // for a right click on the small bar
    var setOpen: (Bool) -> Void = { _ in }
    var openFile: (String) -> Void = { NSWorkspace.shared.open(URL(fileURLWithPath: $0)) }

    private let base: String, token: String
    private var busy = false, queue: [(run: () -> Void, failed: () -> Void)] = [], timer: Timer?
    private var caretLine = 0
    private var editedSinceOpen = false

    init(base: String, token: String) {
        self.base = base
        self.token = token
        super.init()
        page.delegate = self
        page.lost = { [weak self] in self?.lost($0, $1) }
        page.layoutManager?.delegate = page  // the drawings need this text engine; changing to it later leaves the page blank for a moment
        Layout.note = { [weak self] in self?.current ?? "" }
        page.ticked = { [unowned self] in save() }
        page.openDrawing = { [unowned self] range in
            if let id = Ink.id((page.string as NSString).substring(with: range)) { openInk(id) } else { draw(range) }
        }
        page.needInk = { [unowned self] in seeInk($0) }
        page.deleteDrawing = { [unowned self] in deleteDrawing($0) }
        page.leaveDrawing = { [unowned self] in
            if sketch?.thinking != nil { status = "The AI is drawing. Wait a moment, or press Stop."; return false }
            endSketch()
            return true
        }
        player.send = { [unowned self] body, done in call(["youtube": body], done: done) }
        page.isRichText = false
        page.allowsUndo = true
        page.isAutomaticQuoteSubstitutionEnabled = false  // passwords and "->" must stay as typed
        page.isAutomaticDashSubstitutionEnabled = false
        page.isAutomaticTextReplacementEnabled = false
        page.isAutomaticSpellingCorrectionEnabled = false
    }

    // Something the user should see, even when the small bar is hidden.
    // What the small bar says. Nothing while it rests: then it is only the T.
    var pillWords: String? {
        if !notice.isEmpty || !chatNotice.isEmpty { return "Google needs you" }
        if let job = working { return job + "…" }
        if let message { return message.good ? message.title : "Needs a look" }
        if ready != nil { return "Your note is ready" }
        if asking { return "Thinking…" }
        if answered { return "Your answer is ready" }
        if draftLines > 0 { return draftLines == 1 ? "1 rough line" : "\(draftLines) rough lines" }
        return nil
    }

    var news: Bool { working != nil || !notice.isEmpty || message != nil || ready != nil || asking || answered }

    var note: Note? { notes.first { $0.key == current } }
    // The first words of the rough note for the list. A drawing has no words to show.
    var draftStart: String? {
        let lines = draft.components(separatedBy: "\n"), drawn = Pipeline.find(lines)
        return lines.indices.first { i in !lines[i].isEmpty && !drawn.contains { $0.contains(i) } }.map { Ink.named(lines[$0], "Handwriting") } ?? (drawn.isEmpty ? nil : "Pipeline")
    }
    var draftLines: Int { draft.split(separator: "\n").count }

    var listed: [Note] {
        guard let found = found else { return notes }
        return notes.filter { found.contains($0.key) }
    }

    // The list, in the order it is shown.
    var groups: [(name: String, notes: [Note])] {
        var result: [(name: String, notes: [Note])] = []
        for note in notes {
            let name = byFolder ? note.topic : Model.period(note.when)
            if let i = result.firstIndex(where: { $0.name == name }) { result[i].notes.append(note) }
            else { result.append((name, [note])) }
        }
        return byFolder ? result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } : result
    }

    static func period(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return "Today" }
        if days == 1 { return "Yesterday" }
        if days < 7 { return "Last 7 days" }
        let sameYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        return date.formatted(sameYear ? .dateTime.month(.wide) : .dateTime.month(.wide).year())
    }

    // MARK: starting, closing, moving between notes

    // MARK: signing in to Google
    @Published private(set) var login = ""
    @Published private(set) var loginSaid = ""
    @Published var welcoming = false { didSet { if welcoming { page.window?.makeFirstResponder(nil) } } }  // keys never reach the page behind it
    private var googleWindow: pid_t = 0, looking: Timer?
    func signIn(_ wanted: String) {
        call(["login": wanted]) { [unowned self] reply in
            guard let reply, let now = reply["login"] as? String else { return }
            let was = login, waiting = now == "open" || now == "checking"
            if login != now { login = now }
            let words = now == "in" ? "" : reply["said"] as? String ?? ""
            if loginSaid != words { loginSaid = words }
            googleWindow = pid_t(reply["pid"] as? Int ?? 0)
            if waiting && looking == nil { looking = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [unowned self] _ in signIn("state") } }
            if !waiting { looking?.invalidate(); looking = nil }
            if now == "open" && was != "open" { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [unowned self] in raise() } }
            if waiting || now == "out" { if wanted != "cancel" && !welcoming { welcoming = true } }
            if (was == "open" || was == "checking") && !waiting { comeUp() }
        }
    }
    func raise() {  // Google's page comes to the front
        guard login == "open", let app = NSRunningApplication(processIdentifier: googleWindow) else { return }
        #if !UITEST
        NSApp.yieldActivation(to: app)
        app.activate()
        #endif
    }
    var comeUp: () -> Void = {}
    func leaveWelcome() { welcoming = false; loginSaid = ""; focusPage() }
    func needsGoogle(_ words: String?) -> Bool {
        guard words?.contains("Sign in to Google first") == true else { return false }
        signIn("state")
        return true
    }

    func start() {
        signIn("state")
        send(["text": "", "drawings": true]) { [unowned self] reply in
            update(reply)
            if current == nil && page.string.isEmpty { showDraft() }
        }
    }

    func focusPage() {
        guard renaming == nil, sketch == nil, ink == nil, !finding, !welcoming else { return }  // you are typing a name
        page.window?.makeFirstResponder(settings || player.big ? nil : page)
    }

    func watch(_ big: Bool) {  // the video, big on the page
        if big { endSketch(); save(); settings = false; help = false }
        player.big = big
        focusPage()
    }

    // MARK: settings

    func showSettings(_ on: Bool) {
        slash = []
        help = false
        settings = on
        gallery = false
        endSketch()
        focusPage()  // keys never reach the page behind the settings
        guard on else { return }
        save()
        send(["settings": [String: Any]()]) { [unowned self] reply in choices(reply) }
    }

    private func choices(_ reply: [String: Any]) {
        update(reply)
        guard let values = reply["settings"] as? [String: Any] else { return }
        folder = values["folder"] as? String ?? folder
        pdfLogins = values["pdf_logins"] as? Bool ?? pdfLogins
        version = values["version"] as? String ?? version
    }

    @Published private(set) var atLogin = Engine.inside && SMAppService.mainApp.status == .enabled
    func openAtLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { message = Message(text: "Your Mac did not allow that. You can set it in System Settings, General, Login Items.") }
        atLogin = SMAppService.mainApp.status == .enabled
    }

    func setPDFLogins(_ on: Bool) { send(["settings": ["pdf_logins": on]]) { [unowned self] reply in
        choices(reply)
        if pdfLogins != on { message = Message(text: "TopNote could not save that choice, so nothing was changed. Please try again.") }
    } }

    // The three buttons at the top left. They work at once, for the open page and the small bar.
    func put(_ place: Small) {
        switch place {
        case .onTop:
            style.small = .onTop
            style.noteOnTop = true
            status = "TopNote stays above your other windows"
        case .behind:
            style.small = .behind
            style.noteOnTop = false
            status = "Other windows can cover TopNote now. ⌥ Space brings it back."
        case .hidden:
            status = ""
            let known = UserDefaults.standard.bool(forKey: "knowsHiding")
            if known || working != nil { style.small = .hidden; close(); return }
            message = Message(text: "Hide TopNote? Only the small logo stays on your screen. Click it, or press ⌥ Space, to open TopNote again.", buttons: [("Hide it", { [unowned self] in
                UserDefaults.standard.set(true, forKey: "knowsHiding")
                message = nil
                style.small = .hidden
                close()
            })])
        }
    }

    func resetLook() {
        style.reset()
        resetZoom()
    }

    func choosePicture() {
        ask(false) { [unowned self] file in
            if !style.setPicture(file) { message = Message(text: "I can't open that picture. Try a JPG or PNG.") }
        }
    }

    func chooseFolder() {
        guard working == nil else { return }
        message = nil
        ask(true) { [unowned self] chosen in
            save()
            send(["folder": chosen.path]) { [unowned self] reply in
                guard let target = reply["target"] as? String else {
                    message = Message(text: reply["message"] as? String ?? "I can't use that folder.")
                    return
                }
                let count = notes.count == 1 ? "your note" : notes.isEmpty ? "everything" : "all \(notes.count) notes"
                var text = "Move \(count), with PDFs and password files, to this folder?\n\((target as NSString).abbreviatingWithTildeInPath)"
                if syncsOnline(target) { text += "\n\nThis folder is copied to the internet (iCloud, Google Drive or similar). Your password files would be copied there too." }
                message = Message(text: text, buttons: [("Move them", { [unowned self] in moveNotes(chosen.path) })])
            }
        }
    }

    private func moveNotes(_ chosen: String) {
        begin("Moving your notes")
        send(["folder": chosen, "move": true]) { [unowned self] reply in
            finish()
            choices(reply)
            let said = reply["message"] as? String ?? ""
            guard reply["moved"] != nil else {
                message = Message(text: said.isEmpty ? "Your notes were not moved." : said)
                return
            }
            if let key = current { load(key) }  // its links to the password file have changed
            message = Message(text: "New notes will be saved here too.\n\((folder as NSString).abbreviatingWithTildeInPath)" + (said.isEmpty ? "" : "\n\n" + said),
                              buttons: [("Show in Finder", { [unowned self] in openFile(folder) })], good: true, title: "Everything was moved")
        }
    }

    func close() {
        endSketch()
        endRename()
        slash = []
        help = false
        settings = false
        ready = nil
        if message?.good == true { message = nil }  // already seen
        save(done: true)
        setOpen(false)
    }

    private func place(_ text: String, ruled: Bool, caret: Int) {
        if open, page.string != text, let layer = page.enclosingScrollView?.layer {  // one note fades into the next
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.16
            layer.add(fade, forKey: "fade")
        }
        page.ruled = ruled
        page.accent = note?.color ?? Theme.ink
        page.zoom = zoom
        page.show(text, caret: caret)
        page.isEditable = working == nil
        caretLine = lineNumber()
        dirty = false
        editedSinceOpen = false
        empty = text.isEmpty
        slash = []
    }

    private func showDraft() {
        current = nil
        passFiles = []
        let text = draft.isEmpty ? "" : draft + "\n"
        place(text, ruled: true, caret: (text as NSString).length)
        page.scrollRangeToVisible(page.selectedRange())
    }

    // Back to the rough note. There is one at a time.
    func write() {
        guard working == nil else { return }
        endSketch()
        if renaming != nil { return endRename { [unowned self] in write() } }
        message = nil
        help = false
        settings = false
        player.big = false
        ready = nil
        if current != nil {
            save(done: true)
            status = ""
            showDraft()
        } else if !empty {
            status = "Organize this one first, or throw it away"
        }
        focusPage()
    }

    func openNote(_ key: String) {
        guard working == nil else { return }
        if finding { endFind() }
        endSketch()
        if renaming != nil { return endRename { [unowned self] in openNote(renamed[key] ?? key) } }
        help = false
        settings = false
        player.big = false
        if key == current { focusPage(); return }
        if current == nil ? empty : draft.isEmpty { into = nil; draftName = nil }  // nothing written: the next note is automatic again
        ready = nil
        message = nil
        save(done: true)
        load(key)
    }

    private func load(_ key: String) {
        page.isEditable = false  // until the note has arrived
        send(["action": "open:" + key]) { [unowned self] reply in
            page.isEditable = true
            update(reply)
            guard let opened = reply["note"] as? [String: String] else {
                message = Message(text: reply["message"] as? String ?? "I can't open that note.")
                return
            }
            current = opened["key"]
            files(reply)
            place(opened["body"] ?? "", ruled: false, caret: 0)
            page.scroll(.zero)
            status = ""
            focusPage()
            showWanted()
            suggestByItself()
        }
    }

    // MARK: saving. It happens by itself: when you leave a line, a note or the bar.
    // A line you are still typing is not sent, or half a password could end up in the note.

    private func lineNumber() -> Int {
        (page.string as NSString).substring(to: page.selectedRange().location).utf16.reduce(0) { $0 + ($1 == 10 ? 1 : 0) }
    }

    func save(done: Bool = false) {
        guard dirty || (done && editedSinceOpen && current != nil) else { return }
        let sent = page.string
        dirty = false
        if let key = current {
            if done { editedSinceOpen = false }
            let title = note?.title ?? "your note"
            send(["note": key, "body": sent, "done": done], failed: { [unowned self] in
                if current == key { dirty = true; editedSinceOpen = true } else { rescue(sent, title) }
            }) { [unowned self] reply in
                update(reply)
                guard let body = reply["body"] as? String else { return rescue(sent, title) }
                report(reply)
                guard current == key else { return }
                files(reply)
                if body != sent { replace(sent, with: body) }  // a password became the place to find it
            }
        } else {
            draft = sent.trimmingCharacters(in: .whitespacesAndNewlines)
            send(["page": sent], failed: { [unowned self] in dirty = true }) { [unowned self] reply in
                update(reply)
                report(reply)
                if current == nil { replace(sent, with: merged(sent, draft)); suggestSoon() }
            }
        }
    }

    // The note could not be saved and the page may already show another one: never lose the text.
    private func rescue(_ text: String, _ title: String) {
        message = Message(text: "“\(title)” could not be saved. Copy your text so it is not lost.", buttons: [("Copy my text", {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        })])
    }

    // The server answers with your lines, passwords hidden. Put them back where they were,
    // so blank lines and unfinished commands stay.
    private func merged(_ sent: String, _ saved: String) -> String {
        var fresh = saved.isEmpty ? [] : saved.components(separatedBy: "\n")
        var lines = sent.components(separatedBy: "\n")
        let places = lines.indices.filter {
            let line = lines[$0].trimmingCharacters(in: .whitespaces)
            return !line.isEmpty && !isCommand(line)
        }
        guard places.count == fresh.count else { return fresh.isEmpty ? "" : saved + "\n" }
        for i in places {
            let line = fresh.removeFirst()
            if lines[i].trimmingCharacters(in: .whitespaces) != line { lines[i] = line }
        }
        return lines.joined(separator: "\n")
    }

    private func replace(_ sent: String, with text: String) {
        guard text != sent, page.string.hasPrefix(sent) else { return }
        let old = page.string as NSString
        let new = text + (old.substring(from: (sent as NSString).length))
        let caret = page.selectedRange().location, length = (new as NSString).length
        let same = (old.commonPrefix(with: new, options: .literal) as NSString).length
        let wasDirty = dirty
        page.show(new, caret: caret <= same ? caret : length - (old.length - caret))
        caretLine = lineNumber()
        dirty = wasDirty
        empty = new.isEmpty
    }

    private func report(_ reply: [String: Any]) {
        let text = (reply["message"] as? String ?? "").replacingOccurrences(of: "\n", with: " ")
        status = text.isEmpty || text == "Saved." ? "Saved"
            : text.hasPrefix("I spotted a password") ? "I hid a password. Check that line, I may have removed too much." : text
    }

    private func files(_ reply: [String: Any]) {
        let choices = reply["choices"] as? [[String: String]] ?? []
        guard choices.contains(where: { $0["action"]?.hasPrefix("pdf:") == true }) else { return }
        passFiles = choices.compactMap { $0["path"] }.filter { $0.hasSuffix("_pass.txt") }
    }

    private func update(_ reply: [String: Any]) {
        if let text = reply["page"] as? String { draft = text }
        if let all = reply["todos"] as? [[String: String]] {
            var same: [String: Int] = [:]
            let fresh = all.map { one in
                let key = one["key"] ?? "", text = one["text"] ?? "", name = key + " " + text
                same[name, default: 0] += 1
                return Todo(key: key, text: text, note: one["note"] ?? "", id: "\(name) \(same[name]!)")
            }
            if fresh != todos { todos = fresh }
        }
        if let all = reply["drawings"] as? [String: Any] {
            Layout.saved = all.compactMapValues { Layout(json: $0) }
            bringBack(reply["removed"])
            DispatchQueue.main.async { [weak self] in self?.page.restyle() }
        }
        guard let rows = reply["notes"] as? [[String: String]] else { return }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let fresh = rows.map {
            Note(key: $0["key"] ?? "", title: $0["title"] ?? "", topic: $0["topic"] ?? "",
                 when: format.date(from: $0["when"] ?? "") ?? Date(), color: Theme.folder($0["color"] ?? ""),
                 hasPDF: !($0["pdf"] ?? "").isEmpty, star: !($0["star"] ?? "").isEmpty)
        }
        notes = fresh
        if let folder = into, !folders.contains(folder) { into = nil }  // it was moved or deleted
    }

    // MARK: to-dos that are still open, from all your notes

    @Published private(set) var todos: [Todo] = []
    @Published var allTodos = false
    private func find(_ todo: Todo) -> (sign: Int, end: Int)? {
        var start = 0
        for raw in page.string.components(separatedBy: "\n") {
            let length = (raw as NSString).length
            if let it = readTodo(raw), !it.done, String(it.words.prefix(300)) == todo.text { return (start + it.mark, start + length) }
            start += length + 1
        }
        return nil
    }
    func tick(_ todo: Todo) {
        guard working == nil else { return }
        if todo.key == current ?? "", let at = find(todo) {
            page.tick(at.sign)
            status = "Done: " + todo.text
            return
        }
        send(["tick": ["key": todo.key, "text": todo.text]]) { [unowned self] reply in
            update(reply)
            status = reply["ticked"] != nil ? "Done: " + todo.text : reply["message"] as? String ?? ""
        }
    }
    func see(_ todo: Todo) {  // the note it is in, at its place
        if todo.key.isEmpty { write() } else { openNote(todo.key) }
        wanted = todo
        if todo.key == current ?? "" { showWanted() }
    }
    private var wanted: Todo?
    private func showWanted() {
        guard let todo = wanted, todo.key == current ?? "" else { return }
        wanted = nil
        guard let at = find(todo) else { return }
        page.setSelectedRange(NSRange(location: at.end, length: 0))
        page.scrollRangeToVisible(NSRange(location: at.end, length: 0))
        focusPage()
    }

    // MARK: the tabs, and the chat. It has its own line to the program, so you can keep writing.

    func show(_ wanted: Tab) {
        endRename()
        tab = wanted
        listHidden = false
        if wanted == .chat { answered = false; chatFocus += 1 } else { focusPage() }
    }

    var canAsk: Bool { !asking && working == nil && !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func ask(_ words: String) {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asking, working == nil, !words.isEmpty else { return }
        save()
        let history = talk.compactMap { said in said.answer.map { [said.question, $0] } }.suffix(3)
        talk.append(Said(question: words))
        question = ""
        asking = true
        let id = talk.last!.id
        let watch = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [unowned self] _ in
            call(["poll": true]) { reply in if self.asking { self.chatNotice = reply?["notice"] as? String ?? "" } }
        }
        call(["ask": ["question": words, "history": Array(history), "notes": useNotes, "open": current ?? ""] as [String: Any]]) { [unowned self] reply in
            watch.invalidate()
            asking = false
            chatNotice = ""
            guard let i = talk.firstIndex(where: { $0.id == id }) else { return }
            var said = talk[i]
            said.question = reply?["question"] as? String ?? words  // a password in it is hidden now
            said.answer = reply?["answer"] as? String
            if said.answer == nil { _ = needsGoogle(reply?["failed"] as? String); said.failed = reply?["failed"] as? String ?? "TopNote is not answering. Quit it and open it again." }
            said.sources = (reply?["sources"] as? [[String: String]] ?? []).map { Said.Source(key: $0["key"] ?? "", title: $0["title"] ?? "") }
            talk[i] = said
            answered = !open || tab != .chat || listHidden
        }
    }

    func askAgain() {
        guard !asking, let last = talk.last, last.answer == nil else { return }
        talk.removeLast()
        ask(last.question)
    }

    func clearTalk() {
        guard !asking else { return }
        talk = []
        chatFocus += 1
    }

    func keep(_ said: Said) {
        guard working == nil, let answer = said.answer else { return }
        save()
        send(["keep": ["question": said.question, "answer": answer, "source": said.sources.first?.key ?? ""]]) { [unowned self] reply in
            made(reply) { Message(text: $0) }
        }
    }

    // MARK: pipelines

    @Published private(set) var sketch: Sketch?
    @Published private(set) var ink: Ink?  // the paper you are writing on
    var leaving: [Ink] = []  // papers that still keep their last line
    func show(_ paper: Ink?) { ink = paper }
    func makeInk(_ id: String, _ fresh: Bool) -> Ink { Ink(id: id, fresh: fresh, base: base, token: token, zoom: zoom) }
    func seeInk(_ id: String) {
        call(["pen": ["id": id, "image": true] as [String: Any]]) { [weak self] reply in
            guard let self, let svg = reply?["svg"] as? String else { return }
            page.inks[id] = NSImage(data: Data(svg.utf8)).map { Model.still($0) } ?? NSImage()
            page.restyle()
        }
    }
    private static func still(_ picture: NSImage) -> NSImage {  // as dots, so a full page of writing is quick to show
        let size = picture.size, scale: CGFloat = size.height > 6000 ? 1 : 2
        guard size.width > 0, let dots = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
                                                          samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return picture }
        dots.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: dots)
        picture.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: size)
        out.addRepresentation(dots)
        return out
    }
    @Published private(set) var removed: (text: String, layout: Layout?)?  // the last drawing that left the rough note, to bring it back

    func lost(_ text: String, _ layout: Layout?) {
        guard current == nil else { return }
        removed = (text, layout)
        send(["removed": ["text": text, "layout": layout?.json(Pipeline(text)) ?? NSNull()] as [String: Any]]) { _ in }
    }
    private func bringBack(_ saved: Any?) {
        guard let saved = saved as? [String: Any], let text = saved["text"] as? String, !text.isEmpty else { return removed = nil }
        var layout = Layout(json: saved["layout"] as Any)
        let order = Layout.order(Pipeline(text))  // saved in the order of the names
        if let one = layout {
            guard one.spots.count == order.count else { return removed = (text, nil) }
            layout!.spots = order.indices.map { one.spots[order.firstIndex(of: $0)!] }
            layout!.bends = Dictionary(uniqueKeysWithValues: one.bends.map { (.init(from: order[$0.key.from], to: order[$0.key.to]), $0.value) })
            layout!.loose = one.loose.map { .init(box: order[$0.box], out: $0.out, at: $0.at) }
        }
        removed = (text, layout)
    }

    // The one under the cursor, the one you clicked, or a new one.
    func draw(_ clicked: NSRange? = nil) {
        guard working == nil, page.isEditable, sketch == nil else { return }
        endRename()
        help = false
        if player.big { player.big = false }
        let whole = page.string as NSString, lines = page.string.components(separatedBy: "\n")
        var starts = [0]
        for line in lines { starts.append(starts.last! + (line as NSString).length + 1) }
        let caret = clicked?.location ?? page.selectedRange().location
        let blocks = Pipeline.find(lines).map { NSRange(location: starts[$0.lowerBound], length: starts[$0.upperBound + 1] - 1 - starts[$0.lowerBound]) }
        let here = blocks.first { caret >= $0.location && caret <= NSMaxRange($0) }
            ?? blocks.first { NSMaxRange($0) + 1 == caret && (caret == whole.length || whole.character(at: caret) == 10) }  // the one right above the cursor
        slash = []
        let new = Sketch(here.map { whole.substring(with: $0) } ?? "", place: here?.location ?? caret)
        if new.free { new.saved = Layout.key(new.pipeline) }
        new.changed = { [weak self] in self?.writeSoon() }
        if here == nil { write(new, first: true) }  // it gets its place in the page at once
        sketch = new
        page.window?.makeFirstResponder(nil)
        page.open(board(new), new)
    }

    // The x of a drawing: the only way to delete it.
    func deleteDrawing(_ range: NSRange) {
        guard working == nil else { return }
        let whole = page.string as NSString
        var start = range.location, end = min(NSMaxRange(range) + 1, whole.length)
        if current != nil, whole.substring(to: start).hasSuffix("\nFlow\n") { start -= 5; if end < whole.length, whole.character(at: end) == 10 { end += 1 } }  // and its heading
        page.put("", NSRange(location: start, length: end - start))
        page.setSelectedRange(NSRange(location: min(start, (page.string as NSString).length), length: 0))
        page.restyle()
        save()
        focusPage()
        status = "Drawing deleted. ⌘Z brings it back."
    }
    func deleteSketch() {
        guard let sketch else { return }
        let new = sketch.fresh
        endSketch()
        if !new { deleteDrawing(NSRange(location: sketch.place, length: (sketch.written as NSString).length)) }
    }

    // The AI draws it, or works on the drawing you have. Only your words and the drawing are sent.
    func askForDrawing() {
        guard let sketch, sketch.thinking == nil else { return }
        sketch.endName(); sketch.stopPull()
        let new = sketch.fresh, want = sketch.want.trimmingCharacters(in: .whitespacesAndNewlines), id = UUID()
        guard !new || !want.isEmpty else { return }
        sketch.picked = nil; sketch.arrow = nil; sketch.news = ""
        sketch.thinking = id
        page.window?.makeFirstResponder(nil)
        let watch = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self, weak sketch] _ in
            self?.call(["poll": true]) { reply in if sketch?.thinking == id { self?.chatNotice = reply?["notice"] as? String ?? "" } }
        }
        call(["visualize": ["want": want, "now": new ? "" : sketch.pipeline.text, "open": current ?? ""]]) { [weak self, weak sketch] reply in
            watch.invalidate()
            guard let self else { return }
            if !asking { chatNotice = "" }
            guard let sketch, sketch.thinking == id else { return }  // you stopped it, or closed the drawing
            sketch.thinking = nil
            if let text = reply?["text"] as? String {
                sketch.take(text)
                sketch.want = ""; sketch.asks = true
                sketch.news = new ? "The AI drew it. Tell it what to change, or change it yourself." : "The AI changed it. Undo brings yours back."
            } else {
                sketch.asks = true
                _ = needsGoogle(reply?["failed"] as? String)
                sketch.news = reply?["failed"] as? String ?? "TopNote is not answering. Quit it and open it again."
            }
        }
    }

    private func board(_ sketch: Sketch) -> NSView {
        let view = Board(rootView: SketchView(model: self, sketch: sketch))
        view.sizingOptions = []  // the page decides the size
        #if UITEST
        lastBoard = view
        #endif
        return view
    }

    // While you draw, it is written into the note, so it is never lost.
    private var writing: Timer?
    private func writeSoon() {
        writing?.invalidate()
        writing = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { [weak self] _ in
            guard let self, let sketch else { return }
            if sketch.busy { writeSoon() } else { write(sketch) }
        }
    }

    private func keepPlaces(_ sketch: Sketch, _ p: Pipeline, _ mine: Layout?) {
        let key = Layout.key(p), old = sketch.saved.flatMap { $0 == key ? nil : $0 }
        if let old { Layout.saved[old] = nil }
        let json: [String: Any]? = p.names.isEmpty ? nil : mine?.json(p) ?? (Layout.of(p) == nil && Layout.saved[key] == nil ? nil : Layout.neat)
        let new = json.flatMap { Layout(json: $0) }
        if json == nil && old == nil || (old == nil && Layout.saved[key] == new) { return }
        Layout.saved[key] = new
        sketch.saved = json == nil ? nil : key
        send(["drawing": key, "layout": json ?? NSNull(), "old": old ?? ""]) { _ in }
    }

    private func write(_ sketch: Sketch, last: Bool = false, first: Bool = false) {
        let p = sketch.pipeline, text = p.text, whole = page.string as NSString
        guard first || !sketch.fresh, last || !text.isEmpty else { return }
        keepPlaces(sketch, p, sketch.free ? sketch.layout : nil)
        guard text != Pipeline(sketch.written).text else { return page.restyle() }
        if !sketch.written.isEmpty {
            var range = NSRange(location: sketch.place, length: (sketch.written as NSString).length)
            if NSMaxRange(range) > whole.length || whole.substring(with: range) != sketch.written { range = whole.range(of: sketch.written) }
            if range.location == NSNotFound {  // a password in it was hidden meanwhile: the drawing nearest to its place
                let lines = page.string.components(separatedBy: "\n")
                var starts = [0]
                for line in lines { starts.append(starts.last! + (line as NSString).length + 1) }
                if let near = Pipeline.find(lines).min(by: { abs(starts[$0.lowerBound] - sketch.place) < abs(starts[$1.lowerBound] - sketch.place) }) {
                    range = NSRange(location: starts[near.lowerBound], length: starts[near.upperBound + 1] - 1 - starts[near.lowerBound])
                }
            }
            if range.location != NSNotFound {
                page.put(text, range)
                sketch.written = text; sketch.place = range.location
                return written(sketch)
            }
        }
        guard !text.isEmpty else { return }
        // A new one goes below the line with the cursor.
        let line = whole.lineRange(for: NSRange(location: min(sketch.place, whole.length), length: 0))
        let empty = whole.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let at = empty ? line.location : NSMaxRange(line), before = whole.substring(to: at)
        let above = (before.isEmpty || before.hasSuffix("\n") ? "" : "\n") + (current == nil ? "" : (before.isEmpty || before.hasSuffix("\n\n") ? "" : "\n") + "Flow\n")
        let next = whole.substring(from: at)  // two drawings need a line between them
        let below = current == nil && !Pipeline.flows(next.components(separatedBy: "\n")[0]) ? "" : "\n"
        page.put(above + text + "\n" + below, NSRange(location: at, length: 0))
        sketch.written = text; sketch.place = at + (above as NSString).length
        if first { sketch.around = (above, below) } else { written(sketch) }
    }
    private func written(_ sketch: Sketch) {
        page.setSelectedRange(NSRange(location: min(sketch.place + (sketch.written as NSString).length + 1, (page.string as NSString).length), length: 0))
        page.restyle()
        save()
    }

    func endSketch() {
        endInk()
        guard let done = sketch else { return }
        done.stopPull()
        done.thinking = nil
        done.endName()
        writing?.invalidate()
        if done.fresh { takeAway(done) } else { write(done, last: true) }
        sketch = nil
        page.closeBoard()
        focusPage()
    }
    private func takeAway(_ sketch: Sketch) {  // you drew nothing
        let whole = page.string as NSString, short = NSRange(location: sketch.place, length: (sketch.written as NSString).length + 1)
        let long = NSRange(location: sketch.place - (sketch.around.above as NSString).length, length: ((sketch.around.above + sketch.written + "\n" + sketch.around.below) as NSString).length)
        if NSMaxRange(long) <= whole.length, whole.substring(with: long) == sketch.around.above + sketch.written + "\n" + sketch.around.below { page.put("", long) }
        else if NSMaxRange(short) <= whole.length, whole.substring(with: short) == sketch.written + "\n" { page.put("", short) }
        keepPlaces(sketch, Pipeline(), nil)
        save()
    }

    // MARK: deleting notes and folders. Two questions, and the second one waits, so a double click can't answer both.

    func askToDelete(_ key: String) {
        guard working == nil, let title = notes.first(where: { $0.key == key })?.title else { return }
        if renaming != nil { return endRename { [unowned self] in askToDelete(renamed[key] ?? key) } }
        askTwice("Delete “\(title)”?", "“\(title)”, its PDFs and its password file leave your notes.\nThey go") { [unowned self] in
            delete(["delete": key], [key], title)
        }
    }

    func askToDelete(folder name: String) {
        guard working == nil, notes.contains(where: { $0.topic == name }) else { return }
        if renaming != nil { return endRename { [unowned self] in askToDelete(folder: name) } }
        let inside = notes.filter { $0.topic == name }.map(\.key), many = inside.count == 1 ? "its 1 note" : "its \(inside.count) notes"
        askTwice("Delete the folder “\(name)” and \(many)?", "“\(name)”, \(many), all their PDFs and password files leave your notes.\nThey go") { [unowned self] in
            delete(["delete_folder": name], inside, name)
        }
    }

    private func askTwice(_ first: String, _ second: String, _ run: @escaping () -> Void) {
        endSketch()
        settings = false
        help = false
        player.big = false
        message = Message(text: first, buttons: [("Delete", { [unowned self] in
            let asked = Date()
            message = Message(text: "Are you sure? \(second) to the Trash.", buttons: [("Yes, delete it", {
                if Date().timeIntervalSince(asked) > 0.7 { run() }
            })])
        })])
    }

    private func delete(_ request: [String: Any], _ keys: [String], _ title: String) {
        message = nil
        save()  // your last words go with it
        send(request) { [unowned self] reply in
            guard reply["deleted"] != nil else {
                update(reply)
                message = Message(text: reply["message"] as? String ?? "I could not delete that.")
                return
            }
            if let key = ready, keys.contains(key) { ready = nil }
            for i in talk.indices { talk[i].sources.removeAll { keys.contains($0.key) } }
            let left = current.map(keys.contains) ?? false
            if left { dirty = false; editedSinceOpen = false; current = nil }
            update(reply)
            if let into, !notes.contains(where: { $0.topic == into }), empty { self.into = nil }
            if left { showDraft() }
            status = "“\(title)” is deleted"
            focusPage()
        }
    }

    // MARK: names

    func rename(_ what: String, _ name: String, onPage: Bool = false) {
        guard working == nil, renaming != what else { return }
        endSketch()
        endRename { [unowned self] in newName = name; self.onPage = onPage; renaming = what }
    }

    func renameTitle() {
        guard !settings, message == nil else { return }
        if let note { rename("note:" + note.key, note.title, onPage: true) } else { rename("draft", draftName ?? (into == nil ? "" : "Untitled"), onPage: true) }
    }

    // Return, or a click somewhere else, keeps the name. Esc does not.
    func endRename(keep: Bool = true, then: @escaping () -> Void = {}) {
        guard let what = renaming else { return then() }
        renaming = nil
        renamed = [:]
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let kind = what.split(separator: ":").first.map(String.init) ?? "", old = String(what.dropFirst(kind.count + 1))
        let now = kind == "folder" ? old : kind == "note" ? notes.first { $0.key == old }?.title ?? "" : draftName ?? "Untitled"
        guard keep, !name.isEmpty, name != now else { focusPage(); return then() }
        if kind == "draft" { draftName = name; focusPage(); return then() }
        save()
        page.isEditable = false  // the note on the page may say where its logins are
        send(["rename": [kind: old, "name": name]], failed: { [unowned self] in page.isEditable = working == nil }) { [unowned self] reply in
            page.isEditable = true
            guard let new = reply["name"] as? String, let keys = reply["keys"] as? [String: String] else {
                update(reply)
                message = Message(text: reply["message"] as? String ?? "I could not change that name.")
                return then()
            }
            renamed = keys
            if kind == "folder" {
                renamed["folder:" + old] = new
                if into == old { into = new }
            }
            if let key = ready { ready = keys[key] ?? key }
            if let last = suggested { suggested = (keys[last.key] ?? last.key, last.text) }
            for i in talk.indices { talk[i].sources = talk[i].sources.map { Said.Source(key: keys[$0.key] ?? $0.key, title: $0.title) } }
            for i in trail.indices { trail[i].key = trail[i].key.map { keys[$0] ?? $0 } }
            for i in ahead.indices { ahead[i].key = ahead[i].key.map { keys[$0] ?? $0 } }
            if let key = at?.key { at?.key = keys[key] ?? key }
            let open = current.flatMap { keys[$0] }
            if open != nil { current = open }
            update(reply)
            if let open { load(open) } else { focusPage() }
            then()
        }
    }

    // MARK: videos about your note

    func suggest() {
        guard working == nil else { return }
        if player.big { watch(false) }
        tab = .youtube
        listHidden = false
        suggested = (current ?? "", current == nil ? draft : "")
        save()
        let key = current ?? ""
        send(["poll": true]) { [unowned self] _ in  // it waits in line, so your last words are saved first
            suggested = (key, current == nil ? draft : "")
            player.find(["do": "note", "note": key], Player.note)
        }
    }

    func visitYouTube() {
        if !suggestByItself() { player.visit() }
    }

    // Only while you can see the tab, and only for something new.
    @discardableResult
    func suggestByItself() -> Bool {
        guard autoSuggest, open, tab == .youtube, !listHidden, working == nil else { return false }
        if let key = current {
            if suggested?.key != key { suggest(); return true }
        } else if draft.count >= 20 {
            if let last = suggested, last.key.isEmpty, abs(draft.count - last.text.count) < 60 || player.heading != Player.note { return false }
            suggest()
            return true
        }
        return false
    }

    private func suggestSoon() {  // you are still writing: wait for a pause
        pause?.invalidate()
        guard autoSuggest else { return }
        pause = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [unowned self] _ in if !dirty { suggestByItself() } }
    }

    // MARK: the big jobs

    @Published private(set) var stopping = false
    func stopOrganizing() {
        stopping = true
        call(["stop": true]) { _ in }
    }

    func organize() {
        guard current == nil, working == nil else { return }
        endSketch()
        guard !empty else { status = "Write something first"; return }
        if renaming != nil { return endRename { [unowned self] in organize() } }
        save()
        begin("Organizing your note")
        stopping = false
        send(["text": "/end", "into": into ?? "", "title": draftName ?? ""]) { [unowned self] reply in
            finish()
            if stopping, let said = reply["message"] as? String, said.hasPrefix("Stopped") { status = said; return focusPage() }
            made(reply) { Message(text: $0, buttons: [("Try again", { [unowned self] in message = nil; organize() })]) }
        }
    }

    // A new note was filed: show it. Otherwise say what went wrong.
    private func made(_ reply: [String: Any], otherwise: (String) -> Message) {
        update(reply)
        let action = (reply["choices"] as? [[String: String]])?.compactMap { $0["action"] }.first { $0.hasPrefix("pdf:") }
        if let key = action?.dropFirst(4) {
            if current == nil { showDraft() }
            openNote(String(key))
            ready = String(key)
        } else {
            if needsGoogle(reply["message"] as? String) { return }
            message = otherwise(reply["message"] as? String ?? "Something went wrong. Your text is still here.")
        }
    }

    func makePDF() {
        guard let key = current, working == nil else { return }
        endSketch()
        save()
        pdf(["action": "pdf:" + key])
        ready = nil
    }

    private func pdf(_ body: [String: Any]) {
        begin("Making the PDF")
        send(body) { [unowned self] reply in
            finish()
            update(reply)
            let text = reply["message"] as? String ?? ""
            if let path = (reply["choices"] as? [[String: String]])?.compactMap({ $0["path"] }).first(where: { $0.hasSuffix(".pdf") }) {
                status = text
                if style.openPDF { openFile(path) }
                let name = (path as NSString).lastPathComponent
                let fresh = text.hasPrefix("PDF ready")
                let made = !style.openPDF ? "Your PDF is saved with the note." : fresh ? "Your PDF is made, and it is open now." : "Your PDF is open now."
                let where_ = style.openPDF ? "\n\nCan't see it? Look on your other screen, or press Open again." : "\n"
                let logins = text.contains("logins") ? "\nIt shows your real logins, so be careful who you send it to." : ""
                message = Message(text: "\(made)\n\(name)\(where_)\(logins)",
                                  buttons: [(style.openPDF ? "Open again" : "Open it", { [unowned self] in openFile(path) })], good: true)
            } else {
                message = Message(text: text)
            }
        }
    }

    private func begin(_ job: String) {
        working = job
        notice = ""
        status = ""
        message = nil
        page.isEditable = false
    }

    private func finish() {
        working = nil
        notice = ""
        page.isEditable = true
    }

    func askToThrowAway() {
        guard current == nil, working == nil, !empty else { return }
        endSketch()
        message = Message(text: "Throw this rough note away? You can't get it back.", buttons: [("Throw away", { [unowned self] in
            message = nil
            save()
            send(["text": "/cancel"]) { [unowned self] reply in
                update(reply)
                into = nil
                draftName = nil
                if current == nil { showDraft() }
                status = (reply["message"] as? String ?? "").replacingOccurrences(of: "Draft deleted.", with: "Thrown away.")
                focusPage()
            }
        })])
    }

    private func search() {
        let words = query.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { found = nil; highlighted = finding ? results.first?.key : nil; return }
        send(["search": words]) { [unowned self] reply in
            guard query.trimmingCharacters(in: .whitespaces) == words else { return }
            found = reply["found"] as? [String] ?? []
            highlighted = listed.first?.key
        }
    }

    func moveHighlight(_ step: Int) {
        let keys = results.map(\.key)
        guard !keys.isEmpty else { return }
        let at = keys.firstIndex(of: highlighted ?? "") ?? (step > 0 ? -1 : keys.count)
        highlighted = keys[max(0, min(at + step, keys.count - 1))]
    }

    // MARK: commands typed on the page

    func run(_ line: String) {
        let parts = line.split(maxSplits: 1, whereSeparator: \.isWhitespace).map(String.init)
        let name = parts[0].lowercased(), words = parts.count > 1 ? parts[1] : ""
        switch name {
        case "/end": if current == nil { organize() } else { save() }
        case "/cancel": askToThrowAway()
        case "/help": help = true
        case "/show": write()
        case "/draw": startInk()
        case "/pipeline":
            draw()
            if !words.isEmpty, let sketch, sketch.fresh { sketch.want = words; askForDrawing() }
        case "/folders": byFolder = true; listHidden = false
        case "/find": query = words; searchFocus += 1
        case "/pdf":
            if current != nil && words.isEmpty { makePDF() } else { save(); pdf(["text": line]) }
        default:  // /private
            save()
            send(["text": line]) { [unowned self] reply in made(reply) { Message(text: $0) } }
        }
    }

    func pick(_ command: Command) {
        slash = []
        let all = page.string as NSString
        var range = all.lineRange(for: NSRange(location: page.selectedRange().location, length: 0))
        if let block = command.block {
            range.length = page.selectedRange().location - range.location
            page.insertText(block, replacementRange: range)
            return focusPage()
        }
        if command.needsWords {
            range.length = page.selectedRange().location - range.location
            page.insertText(command.name + " ", replacementRange: range)
        } else {
            page.insertText("", replacementRange: range)
            run(command.name)
        }
        if command.name != "/find" || command.needsWords { focusPage() }
    }

    private func updateSlash() {
        let all = page.string as NSString, caret = page.selectedRange().location
        let start = all.lineRange(for: NSRange(location: caret, length: 0)).location
        let typed = all.substring(with: NSRange(location: start, length: caret - start)).lowercased()
        guard typed.hasPrefix("/"), page.isEditable, let area = page.enclosingScrollView, let window = page.window else { slash = []; return }
        let all_ = current == nil ? draftCommands : noteCommands, first = all_.filter { $0.name.hasPrefix(typed) }
        let commands = first + all_.filter { one in typed.count > 2 && !one.name.hasPrefix(typed) && one.words.split(separator: " ").contains { $0.hasPrefix(typed.dropFirst()) } }
        if commands.map(\.name) != slash.map(\.name) { slashIndex = 0 }
        let place = page.firstRect(forCharacterRange: NSRange(location: start, length: 1), actualRange: nil)
        let point = area.convert(window.convertPoint(fromScreen: NSPoint(x: place.minX, y: place.minY)), from: nil)
        slashPoint = point
        slash = commands
    }

    func textDidChange(_ notification: Notification) {
        let all = page.string as NSString, caret = page.selectedRange().location
        if caret >= 3, caret <= all.length, case let from = all.lineRange(for: NSRange(location: caret, length: 0)).location, from < caret,
           case let sign = all.substring(with: NSRange(location: from, length: caret - from)), sign == "[] " || sign == "- [] ", !page.hasMarkedText(), page.undoManager?.isUndoing != true {
            return page.insertText("[ ] ", replacementRange: NSRange(location: from, length: caret - from))  // as in Notion
        }
        dirty = true
        editedSinceOpen = true
        if !["password", "account"].contains(where: status.lowercased().contains) { status = "" }  // privacy news stays
        empty = page.string.isEmpty
        page.restyle()
        updateSlash()
        if empty && current == nil { save() }  // erasing the rough note is saved at once
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in  // after the text itself has changed
            guard let self = self else { return }
            let now = self.lineNumber()
            if now != self.caretLine {
                self.caretLine = now
                self.slash = []
                self.save()
                self.page.restyle()  // a drawing shows when you leave its lines
            }
        }
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at index: Int) -> Bool {
        if let file = passFiles.first(where: { ($0 as NSString).lastPathComponent == link as? String }) { openFile(file) }
        return true
    }

    func escape() {
        if finding { if query.isEmpty { endFind() } else { query = "" } }
        else if !slash.isEmpty { slash = [] }
        else if ink != nil { endInk() }
        else if let sketch, sketch.pull != nil { sketch.stopPull() }
        else if let sketch, sketch.thinking != nil { sketch.thinking = nil }
        else if let sketch, sketch.asks, !sketch.fresh { sketch.asks = false; page.window?.makeFirstResponder(nil) }
        else if sketch != nil { endSketch() }
        else if help { help = false }
        else if gallery && message == nil { gallery = false }
        else if settings && message == nil { showSettings(false) }
        else if message != nil { message = nil }
        else if player.big { watch(false) }
        else { close() }
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)):
            escape()
            return true
        case #selector(NSResponder.moveDown(_:)) where !slash.isEmpty:
            slashIndex = (slashIndex + 1) % slash.count
            return true
        case #selector(NSResponder.moveUp(_:)) where !slash.isEmpty:
            slashIndex = (slashIndex + slash.count - 1) % slash.count
            return true
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            if !slash.isEmpty { pick(slash[slashIndex]); return true }
            return selector == #selector(NSResponder.insertNewline(_:)) && newLine()
        default:
            return false
        }
    }

    private func newLine() -> Bool {
        let all = page.string as NSString
        let range = all.lineRange(for: NSRange(location: page.selectedRange().location, length: 0))
        let raw = all.substring(with: range).trimmingCharacters(in: .newlines)
        let line = raw.trimmingCharacters(in: .whitespaces)
        if isCommand(line) || line.lowercased().hasPrefix("/private") {
            let name = line.split(separator: " ").first.map { $0.lowercased() } ?? ""
            if let block = blocks.first(where: { $0.name == name })?.block {
                page.insertText(block + line.dropFirst(name.count).trimmingCharacters(in: .whitespaces), replacementRange: NSRange(location: range.location, length: (raw as NSString).length))
                return true
            }
            guard (draftCommands.map(\.name) + ["/show"]).contains(name) else {
                message = Message(text: "“\(name)” is not a command. A line that starts with / is not saved, so begin it with another letter.")
                return true
            }
            page.insertText("", replacementRange: range)
            run(line)
            return true
        }
        guard let next = nextInList(raw), next.empty || page.selectedRange().location - range.location >= next.from else { return false }
        if next.empty {  // Return on an empty line of a list ends it
            page.insertText("", replacementRange: NSRange(location: range.location, length: (raw as NSString).length))
        } else {
            page.insertText("\n" + next.sign, replacementRange: page.selectedRange())
        }
        return true
    }

    // MARK: talking to the program

    // The program behind the bar needs a moment at the start. What you do before that waits for it.
    var up = true { didSet { if up { let all = early; early = []; all.forEach { $0() } } } }
    private var early: [() -> Void] = []
    private func call(_ body: [String: Any], done: @escaping ([String: Any]?) -> Void) {
        guard up else { return early.append { [unowned self] in call(body, done: done) } }
        var request = URLRequest(url: URL(string: base + "api")!, timeoutInterval: 600)
        request.httpMethod = "POST"
        request.setValue(token, forHTTPHeaderField: "X-Telenote-Token")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        URLSession.shared.dataTask(with: request) { data, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            let json = ok ? data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } : nil
            DispatchQueue.main.async { done(json) }
        }.resume()
    }

    var idle: Bool { !busy && queue.isEmpty }

    // One request at a time; the rest wait their turn.
    func send(_ body: [String: Any], failed: @escaping () -> Void = {}, done: @escaping ([String: Any]) -> Void) {
        if busy {
            queue.append(({ [unowned self] in send(body, failed: failed, done: done) }, failed))
            return
        }
        busy = true
        // While waiting, ask whether there is something the user must do (the robot check).
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [unowned self] _ in
            call(["poll": true]) { reply in
                if self.working != nil, let text = reply?["notice"] as? String { self.notice = text }
            }
        }
        call(body) { [unowned self] reply in
            busy = false
            timer?.invalidate()
            if let reply = reply {
                done(reply)
            } else {
                let waiting = queue
                queue = []
                finish()
                message = Message(text: "TopNote is not answering. Quit it and open it again. Your text is still here.")
                failed()
                waiting.forEach { $0.failed() }  // nothing that waited was saved either
            }
            if !queue.isEmpty { queue.removeFirst().run() }
        }
    }
}
