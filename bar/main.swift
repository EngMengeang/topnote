// TopNote bar: a small pill at the top of the screen that opens into a page.
import Carbon.HIToolbox
import Combine
import SwiftUI

final class Panel: NSPanel {
    static var clicks = 1  // 2 in a double click
    var fixed = false  // it fills the screen, so it cannot be dragged
    var shortcut: (String, Bool) -> Bool = { _, _ in false }
    var escape: () -> Bool = { false }
    var covered: () -> Bool = { false }  // the Welcome page lies over your note
    var ink: () -> Ink? = { nil }  // the paper you are writing on
    var drawing: () -> Sketch? = { nil }  // the pipeline you are drawing, when you are not typing a name
    override var canBecomeKey: Bool { true }
    override func sendEvent(_ event: NSEvent) {  // Esc also works while the page is locked
        if event.type == .keyDown && event.keyCode == 53 && escape() { return }
        if event.type == .keyDown && covered() && !event.modifierFlags.contains(.command) && firstResponder is NSText { makeFirstResponder(nil); return }
        if event.type == .keyDown, let sketch = drawing(), !event.modifierFlags.contains(.command) {
            if [51, 117].contains(event.keyCode) { sketch.removePicked(); return }
            if [36, 76].contains(event.keyCode), let box = sketch.picked { sketch.start(box); return }
            if let way = [123: (-10, 0), 124: (10, 0), 125: (0, 10), 126: (0, -10)][Int(event.keyCode)], sketch.picked != nil { sketch.nudge(CGFloat(way.0), CGFloat(way.1)); return }
            if event.keyCode == 48, let box = sketch.picked { sketch.add(after: box); return }
        }
        if event.type == .leftMouseDown { Panel.clicks = event.clickCount }
        super.sendEvent(event)
    }
    #if UITEST
    override var isKeyWindow: Bool { true }  // tests act on this window without taking the keyboard
    #endif
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command) else { return super.performKeyEquivalent(with: event) }
        let shift = event.modifierFlags.contains(.shift)
        let key = (event.charactersIgnoringModifiers ?? "").lowercased()
        func edit(_ action: Selector) -> Bool { firstResponder?.tryToPerform(action, with: self) ?? false }
        switch key {
        case "v": return edit(#selector(NSTextView.pasteAsPlainText(_:))) || edit(#selector(NSText.paste(_:)))
        case "c": return edit(#selector(NSText.copy(_:)))
        case "x": return edit(#selector(NSText.cut(_:)))
        case "a": return edit(#selector(NSText.selectAll(_:)))
        case "z" where ink() != nil: ink()?.run(shift ? "redo()" : "undo()"); return true
        case "z" where drawing() != nil: if shift { drawing()?.redo() } else { drawing()?.undo() }; return true
        case "z": return edit(Selector((shift ? "redo:" : "undo:")))
        case "f" where event.modifierFlags.contains(.control): return shortcut("full", shift)
        default: return shortcut(key, shift) || super.performKeyEquivalent(with: event)
        }
    }
}

final class Host: NSHostingView<Root> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class LogoHost: NSHostingView<LivingLogo> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class Bar: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let engine = Engine.inside ? Engine() : nil
    let store = UserDefaults.standard
    let normal = NSSize(width: 1080, height: 440), smallest = NSSize(width: 700, height: 400)
    var model: Model!
    var panel: Panel!
    let logo = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    let edges = Edges()
    var statusItem: NSStatusItem!
    var day: Timer?  // for the look that follows the time of day
    var anchor: NSPoint?  // middle of the top edge, where the user left it
    var size = NSSize.zero  // of the open sheet, before zoom
    var watching: AnyCancellable?
    var shadow: CADisplayLink?
    var moving = 0, settled = 0  // counts openings and closings, to know when the last one is over
    var closing = false, gliding = false
    var welcome = true  // the small bar shows for a moment at the start, even if it is hidden
    var before: NSRunningApplication?  // the app to go back to

    func applicationDidFinishLaunching(_ notification: Notification) {
        Edges.pointerFromBehind()
        let environment = ProcessInfo.processInfo.environment
        if Engine.inside { takeOldChoices() }
        model = Model(base: environment["TELENOTE_URL"] ?? "http://127.0.0.1:8765/", token: engine?.token ?? environment["TELENOTE_TOKEN"] ?? "")
        model.comeUp = { [unowned self] in comeUp() }
        model.setOpen = { [unowned self] in set(open: $0) }
        model.changeZoom = { [unowned self] in zoomTo(model.zoom + $0) }
        model.resetZoom = { [unowned self] in zoomTo(1) }
        model.ask = { [unowned self] folders, chosen in choose(folders, chosen) }
        model.style.changed = { [unowned self] in applyStyle() }
        model.fill = { [unowned self] in fill() }
        model.menu = { [unowned self] in statusItem?.menu }
        watching = model.objectWillChange.sink { [unowned self] in DispatchQueue.main.async { self.arrange(); self.model.track() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [unowned self] in welcome = false; arrange() }
        if store.double(forKey: "zoom") > 0 { model.zoom = store.double(forKey: "zoom") }
        size = store.double(forKey: "sheet.width") > 0
            ? NSSize(width: store.double(forKey: "sheet.width"), height: store.double(forKey: "sheet.height")) : normal
        if let text = store.string(forKey: "anchor") { anchor = NSPointFromString(text) }

        panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.escape = { [unowned self] in
            if model.open && model.welcoming {
                if model.login != "open" && model.login != "checking" { model.leaveWelcome() }
                return true
            }
            guard model.open && (model.working != nil || model.settings || model.finding || model.ink != nil || (model.sketch != nil && model.sketch?.naming == nil)) else { return false }
            model.escape()
            return true
        }
        panel.covered = { [unowned self] in model.open && model.welcoming }
        panel.ink = { [unowned self] in model.ink }
        panel.drawing = { [unowned self] in model.welcoming || panel.firstResponder is NSText || model.sketch?.naming != nil || model.sketch?.thinking != nil ? nil : model.sketch }
        panel.shortcut = { [unowned self] key, shift in
            if key == "\r" && shift && model.open && !model.settings && !model.chatting && model.working == nil { _ = model.page.tickLine(); return true }
            return shortcut(key)
        }
        let host = Host(rootView: Root(model: model, toggle: { [unowned self] in toggle() }, moved: { [unowned self] in remember() }))
        host.sizingOptions = []  // the window decides the size
        let content = NSView()
        for view in [host, edges] {  // the edges lie on top of the page
            view.frame = content.bounds
            view.autoresizingMask = [.width, .height]
            content.addSubview(view)
        }
        edges.active = { [unowned self] in model.open && !model.full }
        edges.finished = { [unowned self] in resized() }
        panel.contentView = content
        logo.isOpaque = false
        logo.backgroundColor = .clear
        logo.hasShadow = false  // the drawing has its own
        logo.hidesOnDeactivate = false
        logo.collectionBehavior = panel.collectionBehavior
        logo.contentView = LogoHost(rootView: LivingLogo(model: model, toggle: { [unowned self] in toggle() }, moved: { [unowned self] in remember() }))
        for change in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(seatLogo), name: change, object: panel)
        }
        applyStyle()
        model.style.checkDay()
        day = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [unowned self] _ in model.style.checkDay() }
        day?.tolerance = 10
        layout()
        panel.orderFrontRegardless()
        if let engine { begin(engine) } else { model.start() }
        #if UITEST
        drive(self)
        #else
        if let icon = environment["TELENOTE_ICON"].flatMap(NSImage.init(contentsOfFile:)) { NSApp.applicationIconImage = icon }
        addMenu()
        if Engine.inside { addAppMenu() }
        registerHotKey()
        #endif
    }

    func addMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Logo.menuIcon
        let menu = NSMenu()
        for (name, action) in [("Open or close (⌥Space)", #selector(toggle)), ("Settings… (⌘,)", #selector(settings)), ("Move back to the top", #selector(resetPosition)),
                               ("Bigger (⌘+)", #selector(bigger)), ("Smaller (⌘−)", #selector(smaller)),
                               ("Normal size (⌘0)", #selector(normalSize)), ("Quit TopNote", #selector(quit))] {
            let item = NSMenuItem(title: name, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        let small = NSMenuItem(title: "", action: #selector(hideOrShow), keyEquivalent: "")
        small.target = self
        small.tag = 1
        menu.insertItem(small, at: 1)
        let music = NSMenuItem(title: "", action: #selector(playOrPause), keyEquivalent: "")
        music.target = self
        music.tag = 2
        menu.insertItem(music, at: 2)
        menu.delegate = self
        statusItem.menu = menu
    }

    func shortcut(_ key: String) -> Bool {
        guard model.open else { return false }
        if model.welcoming && !["w", "m", "full"].contains(key) { return key != "q" }
        if model.working != nil && [",", "f", "k"].contains(key) { return true }
        if model.finding && ["\r", "1", "2", "3", "n", ",", "\\"].contains(key) { model.endFind() }
        switch key {
        case "\r" where model.settings: break
        case "\r" where model.chatting: model.ask(model.question)
        case "1", "2", "3": model.show(Tab.allCases[Int(key)! - 1])
        case "\r": if model.current == nil { model.organize() } else { model.makePDF() }
        case ",": model.showSettings(!model.settings)
        case "n": model.write()
        case "f", "k": model.searchFocus += 1
        case "[": model.goBack()
        case "]": model.goAhead()
        case "\\": model.toggleList()
        case "full": fill()
        case "w", "m": model.close()
        case "=", "+": bigger()
        case "-": smaller()
        case "0": normalSize()
        default: return false
        }
        return true
    }

    // Where the user put it, or the top middle of the main screen. Always kept fully on screen.
    func place(open: Bool) -> NSRect {
        let z = model.zoom
        let screen = anchor.flatMap { point in NSScreen.screens.first { $0.frame.insetBy(dx: -1, dy: -1).contains(point) } }
        let area = (screen ?? NSScreen.screens[0]).visibleFrame
        panel.fixed = open && model.full
        if panel.fixed {
            panel.minSize = area.size
            return area
        }
        let room = open ? 0 : room  // for the logo
        var wanted = open ? NSSize(width: size.width * z, height: size.height * z) : NSSize(width: 240 * z, height: 26 * z)
        wanted = NSSize(width: min(wanted.width, area.width - room).rounded(), height: min(wanted.height, area.height).rounded())
        let top = screen == nil ? NSPoint(x: area.midX, y: area.maxY - 2) : anchor!
        let x = max(area.minX + room, min(top.x - wanted.width / 2, area.maxX - wanted.width))
        let y = max(area.minY, min(top.y - wanted.height, area.maxY - wanted.height))
        panel.minSize = open ? NSSize(width: min(smallest.width * z, area.width - room), height: min(smallest.height * z, area.height)) : wanted
        return NSRect(origin: NSPoint(x: x.rounded(), y: y.rounded()), size: wanted)
    }

    // The small bar, as seen from the top left corner of this window.
    func pill(in window: NSRect) -> CGRect {
        let least = panel.minSize, fixed = panel.fixed, bar = place(open: false)
        panel.minSize = least
        panel.fixed = fixed
        return CGRect(x: bar.minX - window.minX, y: window.maxY - bar.maxY, width: bar.width, height: bar.height)
    }

    func layout() {
        let frame = place(open: model.open)
        model.pillFrame = pill(in: frame)
        panel.setFrame(frame, display: true)
        edges.room = model.open ? 0 : room
        seatLogo()
        panel.invalidateShadow()
    }

    // Fills the screen between the menu bar and the Dock, or goes back to the size it had.
    func fill() {
        guard model.open, moving == settled else { return }
        gliding = true
        model.full.toggle()
        let frame = place(open: true), still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = still ? 0 : 0.3
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.15, 1)
            panel.animator().setFrame(frame, display: true)
        }, completionHandler: { [self] in
            guard moving == settled else { return }  // it was closed meanwhile
            gliding = false
            layout()
        })
    }

    // The logo stands free, just left of the small bar. An open window does not need it: it fades away, and comes back when you close.
    var room: CGFloat { 42 * model.zoom }
    func seat(_ bar: NSRect) -> NSRect {
        let z = model.zoom
        return NSRect(x: (bar.minX - room).rounded(), y: (bar.midY - 25 * z).rounded(), width: room, height: (50 * z).rounded())
    }
    private func showLogo(_ on: Bool) {
        logo.ignoresMouseEvents = !on
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return logo.alphaValue = on ? 1 : 0 }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = on ? 0.26 : 0.14
            logo.animator().alphaValue = on ? 1 : 0
        }
    }
    @objc func seatLogo() {
        guard !gliding, !model.open else { return }
        let wanted = seat(panel.frame)
        if logo.frame != wanted { logo.setFrame(wanted, display: true) }
    }

    // The window's shadow follows its shape while that changes.
    @objc func followShadow() { panel.invalidateShadow() }

    private func animate(_ time: Double, _ change: @escaping () -> Void, then: @escaping () -> Void) {
        #if UITEST
        let seconds = time * slowly
        #else
        let seconds = time
        #endif
        moving += 1
        let mine = moving
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { change() } else { withAnimation(.smooth(duration: seconds), change) }
        shadow?.invalidate()
        shadow = panel.contentView!.displayLink(target: self, selector: #selector(followShadow))
        shadow?.add(to: .main, forMode: .common)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.08) { [self] in
            guard mine == moving else { return }  // it was opened or closed again meanwhile
            shadow?.invalidate()
            shadow = nil
            then()
            panel.invalidateShadow()
        }
    }

    func set(open: Bool) {
        guard open != model.open else { return }
        closing = !open
        gliding = true
        if open {
            model.style.checkDay()
            let front = NSWorkspace.shared.frontmostApplication
            before = front == .current ? nil : front
            if moving == settled {  // otherwise it is still closing, and the window already has its full size
                let frame = place(open: true)
                model.pillFrame = pill(in: frame)
                panel.setFrame(frame, display: true)
            } else { _ = place(open: true) }
            animate(0.36, { self.model.open = true }, then: { [self] in settled = moving; gliding = false; seatLogo() })
            showLogo(false)
            arrange()
            #if !UITEST
            NSApp.activate(ignoringOtherApps: true)  // without this, keys can stay with the other app
            panel.makeKeyAndOrderFront(nil)
            #endif
            DispatchQueue.main.async { [self] in model.focusPage() }
        } else {
            model.pillFrame = pill(in: panel.frame)
            animate(0.26, { self.model.open = false }, then: { [self] in
                settled = moving
                closing = false
                gliding = false
                arrange()
                layout()
            })
            logo.setFrame(seat(place(open: false)), display: true)
            showLogo(true)
            if NSApp.isActive, let app = before {  // back to what you were doing
                NSApp.yieldActivation(to: app)
                app.activate()
            }
            before = nil
        }
    }

    // Is the bar shown or only the logo, and above other windows or among them?
    func arrange() {
        let small = model.style.small
        let level: NSWindow.Level = model.login == "open" || !model.notice.isEmpty ? .normal  // Google's window must not be behind this one
            : (model.open ? model.style.noteOnTop : small != .behind || model.news) ? .statusBar : .normal
        if panel.level != level { panel.level = level }
        let show = model.open || small != .hidden || model.news || welcome || closing
        if !panel.isVisible { panel.orderFrontRegardless() }
        logo.level = level
        if !logo.isVisible || logo.parent == nil { panel.addChildWindow(logo, ordered: .above) }
        // Hidden means only the logo stays. The bar is still there, but clear, so the logo keeps its place.
        guard panel.ignoresMouseEvents == show else { return }
        panel.ignoresMouseEvents = !show
        if show { panel.alphaValue = 1; return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; panel.animator().alphaValue = 0 },
                                             completionHandler: { [self] in if !panel.ignoresMouseEvents { panel.alphaValue = 1 } })
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.item(withTag: 1)?.title = model.style.small == .hidden ? "Show the black bar" : "Show only the logo"
        let player = model.player, music = menu.item(withTag: 2)
        music?.isHidden = player.name.isEmpty
        music?.title = (player.playing ? "Pause " : "Play ") + player.name
    }

    @objc func playOrPause() { model.player.toggle() }

    @objc func hideOrShow() {
        welcome = false
        model.style.small = model.style.small == .hidden ? .onTop : .hidden
    }

    func applyStyle() {
        defer { arrange() }
        let style = model.style, page = model.page
        Theme.paper = style.paper
        panel.appearance = style.look == .auto ? nil : NSAppearance(named: style.look == .dark ? .darkAqua : .aqua)
        page.lines = style.lines
        page.letters = style.letters
        page.clear = style.picture != nil
        page.enclosingScrollView?.drawsBackground = !page.clear
        page.enclosingScrollView?.backgroundColor = Theme.sheet
        page.restyle()
        model.objectWillChange.send()  // the page colour is used everywhere
    }

    // The Mac's own window for choosing a folder or a picture, in front of the bar.
    func choose(_ folders: Bool, _ chosen: @escaping (URL) -> Void) {
        let window = NSOpenPanel()
        window.canChooseDirectories = folders
        window.canChooseFiles = !folders
        window.canCreateDirectories = folders
        window.allowsMultipleSelection = false
        window.prompt = folders ? "Use this folder" : "Use this picture"
        window.message = folders ? "Where should TopNote keep your notes?" : "Choose a picture for the page"
        if !folders { window.allowedContentTypes = [.image] }
        window.level = NSWindow.Level(rawValue: panel.level.rawValue + 1)
        NSApp.activate(ignoringOtherApps: true)
        window.begin { [unowned self] answer in
            panel.makeKeyAndOrderFront(nil)
            if answer == .OK, let url = window.url { chosen(url) }
        }
        window.makeKeyAndOrderFront(nil)
    }

    @objc func settings() {
        set(open: true)
        if model.working == nil { model.showSettings(true) }
    }

    func remember() {
        guard !(model.open && model.full) else { return }  // keep the usual place
        anchor = NSPoint(x: panel.frame.midX, y: panel.frame.maxY)
        store.set(NSStringFromPoint(anchor!), forKey: "anchor")
    }

    func resized() {
        guard model.open && !model.full else { return }
        size = NSSize(width: panel.frame.width / model.zoom, height: panel.frame.height / model.zoom)
        store.set(Double(size.width), forKey: "sheet.width")
        store.set(Double(size.height), forKey: "sheet.height")
        remember()
        panel.invalidateShadow()
    }

    func zoomTo(_ value: CGFloat) {
        model.zoom = max(0.8, min((value * 10).rounded() / 10, 1.8))
        store.set(Double(model.zoom), forKey: "zoom")
        model.page.zoom = model.zoom
        model.page.restyle()
        layout()
    }

    @objc func toggle() {
        if model.open && !model.style.noteOnTop && !NSApp.isActive {  // open, but perhaps behind another window
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        } else if model.open { model.close() } else { set(open: true) }
    }
    @objc func bigger() { zoomTo(model.zoom + 0.1) }
    @objc func smaller() { zoomTo(model.zoom - 0.1) }
    @objc func normalSize() { size = normal; model.side = Model.usualSide; model.keepSide(); zoomTo(1) }
    @objc func resetPosition() {
        anchor = nil
        store.removeObject(forKey: "anchor")
        layout()
    }
    @objc func quit() { NSApp.terminate(nil) }
    private var leaving = false
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        #if UITEST
        return .terminateNow
        #else
        guard !leaving, model.up else { return .terminateNow }
        leaving = true  // your last words are saved first
        var gone = false
        let go = { if !gone { gone = true; NSApp.reply(toApplicationShouldTerminate: true) } }
        model.endSketch()
        model.save()
        model.send(["poll": true], failed: go) { _ in go() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: go)
        return .terminateLater
        #endif
    }
    func applicationWillTerminate(_ notification: Notification) { engine?.stop() }

    // MARK: TopNote as an app
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { comeUp(); return false }
    func comeUp() {
        if !model.open { return set(open: true) }
        #if !UITEST
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        #endif
    }
    func begin(_ engine: Engine) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let byItself = event?.eventID == kAEOpenApplication && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        var first = true
        model.up = false
        engine.ready = { [unowned self] in
            model.up = true
            if first { first = false; model.start() }
        }
        engine.stopped = { [unowned self] in model.up = false }
        engine.trouble = { text in
            let alert = NSAlert()
            alert.messageText = "TopNote can't open"
            alert.informativeText = text
            alert.addButton(withTitle: "Quit")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            NSApp.terminate(nil)
        }
        engine.start()
        if !byItself { DispatchQueue.main.async { [unowned self] in set(open: true) } }  // you opened it, so it opens; when the Mac starts, it only waits at the top
    }
    // The look and sizes you chose before TopNote was an app.
    func takeOldChoices() {
        guard !store.bool(forKey: "app"), let old = store.persistentDomain(forName: "telenote-bar") else { return store.set(true, forKey: "app") }
        for (key, value) in old where store.object(forKey: key) == nil { store.set(value, forKey: key) }
        store.set(true, forKey: "app")
    }
    func addAppMenu() {
        let main = NSMenu(), item = NSMenuItem(), menu = NSMenu()
        menu.addItem(withTitle: "About TopNote", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        let choices = menu.addItem(withTitle: "Settings…", action: #selector(settings), keyEquivalent: ",")
        choices.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit TopNote", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = menu
        main.addItem(item)
        NSApp.mainMenu = main
    }

    // Option+Space from any app. This way of registering needs no accessibility permission.
    func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, data in
            Unmanaged<Bar>.fromOpaque(data!).takeUnretainedValue().toggle()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        var reference: EventHotKeyRef?
        let result = RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey),
            EventHotKeyID(signature: 0x744E_6F74, id: 1), GetApplicationEventTarget(), 0, &reference)
        if result != noErr { print("Option+Space is taken by another app. Click the pill instead.") }
    }
}

let application = NSApplication.shared
let bar = Bar()
application.delegate = bar
application.setActivationPolicy(Engine.inside ? .regular : .accessory)  // only the app is in the Dock
application.run()
