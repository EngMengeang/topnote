// Everything you see: the small pill, and the sheet it opens into.
import SwiftUI

// SwiftUI needs Xcode for its own way of keeping small state; this works without it.
final class Flag: ObservableObject { @Published var on = false }

extension View {
    // Tests press a button by its name, wherever it is.
    func spot(_ name: String) -> some View {
        #if UITEST
        return background(GeometryReader { me in Color.clear.onAppear { spots[name] = me.frame(in: .global) }.onDisappear { spots[name] = nil }.onChange(of: me.frame(in: .global)) { spots[name] = me.frame(in: .global) } })
        #else
        return self
        #endif
    }
}
#if UITEST
var spots: [String: CGRect] = [:]
#endif

// Drag it to move the bar. A click without dragging runs `clicked`.
struct DragArea: NSViewRepresentable {
    var clicked: () -> Void = {}
    var moved: () -> Void
    var menu: () -> NSMenu? = { nil }
    final class Handle: NSView {
        var clicked: () -> Void = {}, moved: () -> Void = {}, choices: () -> NSMenu? = { nil }
        override func menu(for event: NSEvent) -> NSMenu? { choices() }  // right click
        private var moves: NSWindow { window!.parent ?? window! }  // the logo moves the bar it belongs to
        private var start = NSPoint.zero, origin = NSPoint.zero, dragging = false
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            start = NSEvent.mouseLocation
            origin = moves.frame.origin
            dragging = false
        }
        override func mouseDragged(with event: NSEvent) {
            if (moves as? Panel)?.fixed == true { return }
            let now = NSEvent.mouseLocation
            if !dragging && abs(now.x - start.x) < 4 && abs(now.y - start.y) < 4 { return }
            dragging = true
            moves.setFrameOrigin(NSPoint(x: origin.x + now.x - start.x, y: origin.y + now.y - start.y))
        }
        override func mouseUp(with event: NSEvent) { if dragging { moved() } else { clicked() } }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) { view.clicked = clicked; view.moved = moved; view.choices = menu }
}

// The small bar grows into the page: one shape, from where the bar is to the whole window.
struct Reveal: Shape {
    var amount: CGFloat, from: CGRect
    var animatableData: CGFloat { get { amount } set { amount = newValue } }
    func path(in all: CGRect) -> Path {
        let t = min(max(amount, 0), 1)
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
        let now = CGRect(x: mix(from.minX, all.minX), y: mix(from.minY, all.minY), width: mix(from.width, all.width), height: mix(from.height, all.height))
        return RoundedRectangle(cornerRadius: mix(from.height / 2, 16), style: .continuous).path(in: now)
    }
}

struct Grow: ViewModifier, Animatable {
    var amount: CGFloat, from: CGRect
    var animatableData: CGFloat {
        get { amount }
        set {
            amount = newValue
            #if UITEST
            frameTimes.append(CACurrentMediaTime())
            #endif
        }
    }
    func body(content: Content) -> some View {
        let shape = Reveal(amount: amount, from: from)
        content
            // One cover in the bar's own colour fades away, so the whole page arrives together.
            .overlay(Color(rgb(0x1a1d29)).opacity(1 - min(max((amount - 0.05) / 0.6, 0), 1)).allowsHitTesting(false))
            .clipShape(shape)
            .overlay(shape.stroke(Color(Theme.edge), lineWidth: 1).allowsHitTesting(false))
    }
}
#if UITEST
var frameTimes: [Double] = []
var slowly = 1.0  // to take pictures halfway
#endif

struct Root: View {
    @ObservedObject var model: Model
    var toggle: () -> Void
    var moved: () -> Void

    var body: some View {
        let pill = model.pillFrame
        ZStack(alignment: .topLeading) {
            Color.clear
            if model.open {
                Sheet(model: model, moved: moved)
                    .transition(.modifier(active: Grow(amount: 0, from: pill), identity: Grow(amount: 1, from: pill)))
            } else {
                Pill(model: model, toggle: toggle, moved: moved)
                    .frame(width: pill.width, height: pill.height).offset(x: pill.minX, y: pill.minY)
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
    }
}

extension AnyTransition {
    // Comes up softly. Only fades if you asked your Mac for less motion.
    static func rise(_ distance: CGFloat) -> AnyTransition {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .opacity : .offset(y: distance).combined(with: .opacity)
    }
}

// MARK: the pill

struct Pill: View {
    @ObservedObject var model: Model
    var toggle: () -> Void
    var moved: () -> Void
    @StateObject private var hover = Flag()

    var body: some View {
        let z = model.zoom
        ZStack {
            if let words = model.pillWords {
                Text(words).font(.system(size: 11.5 * z, weight: .medium))
                .transition(.opacity)
            } else if hover.on {
                HStack(spacing: 9 * z) {
                    Text("Write a note").font(.system(size: 11 * z, weight: .semibold))
                    Keys(text: "⌥ Space", z: z)
                }
                .transition(.opacity)
            } else {
                Name(height: 20 * z, resting: !model.open && model.style.small != .hidden)
                    .modifier(Written())
                    .transition(.opacity)
            }
        }
        .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
        .padding(.horizontal, 14 * z)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Capsule().fill(Color(rgb(hover.on ? 0x24262c : 0x15161a))))
        .overlay(Capsule().strokeBorder(.white.opacity(0.10), lineWidth: 0.5))
        .environment(\.colorScheme, .dark)
        .animation(.easeOut(duration: 0.14), value: hover.on)
        .overlay(DragArea(clicked: toggle, moved: moved, menu: model.menu))
        .onHover { hover.on = $0 }
        .accessibilityElement(children: .ignore)
        .help("Open TopNote (⌥ Space)")
        .accessibilityLabel("Open TopNote. \(model.pillWords ?? "")")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { toggle() }
    }
}

// MARK: buttons

struct Push: ButtonStyle {
    enum Kind { case main, quiet, soft, secret, danger }
    var kind: Kind
    var z: CGFloat
    func makeBody(configuration: Configuration) -> some View { Face(kind: kind, z: z, label: configuration.label, down: configuration.isPressed) }

    struct Face<Label: View>: View {
        var kind: Kind, z: CGFloat, label: Label, down: Bool
        @StateObject private var hover = Flag()
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            label
                .font(.system(size: 12.5 * z, weight: kind == .main ? .semibold : .medium))
                .lineLimit(1)
                .foregroundStyle(kind == .main ? Color(Theme.onInk) : kind == .secret ? Color(Theme.secret)
                                 : kind == .danger ? .white : Color(Theme.ink))
                .padding(.horizontal, 12 * z)
                .frame(height: 30 * z)
                .background(RoundedRectangle(cornerRadius: 8 * z).fill(fill))
                .opacity(!enabled ? 0.35 : down ? 0.7 : 1)
                .animation(.easeOut(duration: 0.12), value: hover.on)
                .animation(.easeOut(duration: 0.1), value: down)
                .contentShape(Rectangle())
                .onHover { hover.on = $0 }
        }
        private var fill: Color {
            switch kind {
            case .main: return Color(Theme.ink).opacity(hover.on ? 0.86 : 1)
            case .quiet: return hover.on ? Color(Theme.hover) : .clear
            case .soft: return Color(Theme.hover).opacity(hover.on ? 1.8 : 1)
            case .secret: return Color(Theme.secretFill).opacity(hover.on ? 0.75 : 1)
            case .danger: return Color(rgb(0xc0362c)).opacity(hover.on ? 0.88 : 1)
            }
        }
    }
}

struct Keys: View {  // a small key hint, e.g. ⌘N
    var text: String, z: CGFloat
    var body: some View { Text(text).font(.system(size: 11 * z)).foregroundStyle(Color(Theme.soft)) }
}

// MARK: the sheet

struct Sheet: View {
    @ObservedObject var model: Model
    var moved: () -> Void

    var body: some View {
        GeometryReader { all in
        let side = model.sideWidth(in: all.size.width)
        HStack(spacing: 0) {
            Shelf(model: model, moved: moved).frame(width: side)
                .frame(width: model.listHidden ? 0 : side, alignment: .trailing).clipped()
                .disabled(model.listHidden).allowsHitTesting(!model.listHidden).accessibilityHidden(model.listHidden)
            Color(Theme.edge).frame(width: model.listHidden ? 0 : 1)
                .overlay { if !model.listHidden { Grip(model: model, width: side, all: all.size.width).frame(width: 18).offset(x: -3) } }
                .zIndex(1)
            Writing(model: model, moved: moved)
        }
        .animation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .smooth(duration: 0.28), value: model.listHidden)
        }
        .overlay { ZStack { if model.finding { Finder(model: model).transition(.opacity) } }.animation(.easeOut(duration: 0.12), value: model.finding) }
        .overlay { ZStack { if model.welcoming { Welcome(model: model).overlay(alignment: .topLeading) { Lights(model: model).padding(.leading, 14 * model.zoom).padding(.top, 8 * model.zoom) }.transition(.opacity) } }.animation(.easeOut(duration: 0.15), value: model.welcoming) }
        .background(Color(Theme.sheet))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color(Theme.edge)))
    }
}

// The handle between the page and the side. Drag it; a double click brings back the usual width.
struct Grip: View {
    @ObservedObject var model: Model
    var width: CGFloat, all: CGFloat
    @StateObject private var hover = Flag()

    var body: some View {
        Rectangle().fill(Color(Theme.soft)).frame(width: 3).opacity(hover.on ? 0.4 : 0)  // ready to be pulled
            .offset(x: 3)
            .animation(.easeOut(duration: 0.14), value: hover.on)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(Pull(model: model, width: width, all: all, lit: { hover.on = $0 }))
            .help("Drag to change the width. Double-click for the usual width.")
            .accessibilityElement(children: .ignore).accessibilityLabel("Width of the side")
            .accessibilityAdjustableAction { way in
                model.side = model.sideWidth(in: all) / model.zoom + (way == .increment ? 40 : -40)
                model.side = model.sideWidth(in: all) / model.zoom
                model.keepSide()
            }
    }

    struct Pull: NSViewRepresentable {
        var model: Model, width: CGFloat, all: CGFloat, lit: (Bool) -> Void
        func makeNSView(context: Context) -> Handle { Handle() }
        func updateNSView(_ view: Handle, context: Context) { view.now = self }

        final class Handle: NSView {
            var now: Pull?
            private var from: (x: CGFloat, width: CGFloat)?
            override var mouseDownCanMoveWindow: Bool { false }
            override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
            override func updateTrackingAreas() {
                super.updateTrackingAreas()
                trackingAreas.forEach(removeTrackingArea)
                addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
            }
            override func cursorUpdate(with event: NSEvent) { NSCursor.resizeLeftRight.set() }
            override func mouseEntered(with event: NSEvent) { now?.lit(true); NSCursor.resizeLeftRight.set() }
            override func mouseExited(with event: NSEvent) { if from == nil { now?.lit(false); NSCursor.arrow.set() } }
            override func mouseDown(with event: NSEvent) {
                guard let now else { return }
                if event.clickCount == 2 {
                    now.model.side = Model.usualSide
                    now.model.keepSide()
                } else { from = (event.locationInWindow.x, now.width) }
            }
            override func mouseDragged(with event: NSEvent) {
                guard let from, let now else { return }
                NSCursor.resizeLeftRight.set()
                let model = now.model
                model.side = (from.width + event.locationInWindow.x - from.x) / model.zoom
                model.side = (model.sideWidth(in: now.all - (model.full ? 42 * model.zoom : 0)) / model.zoom).rounded()  // never further than you can see
            }
            override func mouseUp(with event: NSEvent) {
                guard from != nil else { return }
                from = nil
                now?.model.keepSide()
                if !bounds.contains(convert(event.locationInWindow, from: nil)) { now?.lit(false); NSCursor.arrow.set() }
            }
        }
    }
}

// The page fills the space, so the ruled lines reach the bottom and a click anywhere finds it.
final class PageScroll: NSScrollView {
    override func viewDidMoveToWindow() {  // opening the bar puts the cursor on the page
        super.viewDidMoveToWindow()
        if let page = documentView as? Page { window?.makeFirstResponder(page) }
    }
    override func tile() {
        super.tile()
        guard let page = documentView as? Page, page.minSize.height != contentSize.height else { return }
        page.minSize = NSSize(width: 0, height: contentSize.height)
        page.setFrameSize(NSSize(width: contentSize.width, height: max(contentSize.height, page.frame.height)))
        page.sizeToFit()
    }
}

struct PageHolder: NSViewRepresentable {
    var page: Page
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = PageScroll()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = !page.clear
        scroll.backgroundColor = Theme.sheet
        page.isVerticallyResizable = true
        page.isHorizontallyResizable = false
        page.autoresizingMask = .width
        page.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        page.textContainer?.widthTracksTextView = true
        page.frame = scroll.bounds
        scroll.documentView = page
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {}
}

// Your own picture, washed with the page colour so the words stay easy to read.
struct Backdrop: View {
    @ObservedObject var style: Style
    var body: some View {
        if let picture = style.picture {
            GeometryReader { area in
                Image(nsImage: picture).resizable().scaledToFill().frame(width: area.size.width, height: area.size.height).clipped()
            }
            .overlay(Color(Theme.sheet).opacity(0.84))
            .accessibilityHidden(true)
        }
    }
}

// Above other windows, behind them, or hidden: always in reach under your notes.
struct Places: View {
    @ObservedObject var model: Model
    @ObservedObject var style: Style
    var body: some View {
        let z = model.zoom
        HStack(spacing: 1 * z) {
            button(.onTop, "pin.fill", "On top", "Keep TopNote above other windows", z)
            button(.behind, "square.2.layers.3d.bottom.filled", "Behind", "Let other windows cover TopNote", z)
            button(.hidden, "eye.slash", "Hide", "Hide TopNote. Only the small logo stays.", z)
        }
        .padding(2 * z)
        .background(RoundedRectangle(cornerRadius: 8 * z).fill(Color(Theme.hover)))
        .animation(.smooth(duration: 0.2), value: style.small)
    }

    private func button(_ place: Small, _ symbol: String, _ name: String, _ help: String, _ z: CGFloat) -> some View {
        let on = style.small == place
        return Button { model.put(place) } label: {
            HStack(spacing: 4 * z) {
                Image(systemName: symbol).font(.system(size: 10.5 * z, weight: .semibold))
                if on { Text(name).font(.system(size: 11.5 * z, weight: .semibold)).fixedSize() }
            }
            .foregroundStyle(Color(on ? Theme.ink : Theme.soft))
            .padding(.horizontal, 7 * z).frame(minWidth: 27 * z).frame(height: 22 * z)
            .background(RoundedRectangle(cornerRadius: 6 * z).fill(on ? Color(Theme.raised) : .clear)
                .shadow(color: .black.opacity(on ? 0.12 : 0), radius: 1.5, y: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help).spot(help).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct Writing: View {
    @ObservedObject var model: Model
    var moved: () -> Void

    var body: some View {
        let z = model.zoom
        VStack(spacing: 0) {
            bar.padding(EdgeInsets(top: 8 * z, leading: 14 * z, bottom: 0, trailing: 10 * z)).background(DragArea(moved: moved))
            GeometryReader { all in
                title.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, model.settings || model.help ? 36 * z : Page.gutter(all.size.width, z))
                    .background(GeometryReader { me in Color.clear.onAppear { model.titleHeight = me.size.height }.onChange(of: me.size.height) { model.titleHeight = me.size.height } })
            }
            .frame(height: model.titleHeight).padding(.top, 10 * z).padding(.bottom, 8 * z).background(DragArea(moved: moved))
            PageHolder(page: model.page)
                .overlay(alignment: .topLeading) { if model.empty && model.current == nil { hint } }
                .overlay(alignment: .topLeading) { if !model.slash.isEmpty { menu } }
                .overlay { ZStack { if model.working != nil { waiting.transition(.opacity) } }.animation(.smooth(duration: 0.2), value: model.working != nil) }
                .overlay { ZStack { if let ink = model.ink { InkPaper(ink: ink).id(ink.id).transition(.opacity) } }.animation(.smooth(duration: 0.18), value: model.ink != nil) }
                .overlay { BigVideo(model: model, player: model.player) }
                .overlay { ZStack { if model.help { Help(model: model).transition(.rise(10)) } }.animation(.smooth(duration: 0.24), value: model.help) }
                .overlay { ZStack { if model.settings { SettingsPage(model: model, style: model.style).transition(.rise(10)) } }.animation(.smooth(duration: 0.24), value: model.settings) }
                .overlay(alignment: .bottom) {
                    ZStack { if let message = model.message { card(message).transition(.rise(24)) } }.animation(.smooth(duration: 0.28), value: model.message != nil)
                }
                .clipped()
            footer
        }
        .background { Backdrop(style: model.style) }
    }

    // Where you are, and what you can do with this page.
    private var bar: some View {
        let z = model.zoom
        return HStack(spacing: 2 * z) {
            if model.listHidden {
                Lights(model: model).padding(.trailing, 10 * z)
                Tool(symbol: "sidebar.left", name: "Show your notes (⌘\\)", z: z) { model.toggleList() }
                Tool(symbol: "square.and.pencil", name: "New note (⌘N)", z: z) { model.write() }.disabled(model.working != nil).padding(.trailing, 4 * z)
            }
            if model.settings || model.help {
                Button { model.goBack() } label: { Label("Back", systemImage: "arrow.left") }.buttonStyle(Push(kind: .soft, z: z)).help("Back (⌘[)").spot("Back")
            } else {
                Tool(symbol: "arrow.left", name: "Back (⌘[)", z: z) { model.goBack() }.disabled(!model.canGoBack).opacity(model.canGoBack ? 1 : 0.35)
            }
            if !model.ahead.isEmpty { Tool(symbol: "arrow.right", name: "Forward (⌘])", z: z) { model.goAhead() }.disabled(model.working != nil) }
            if model.settings || model.help {
            } else if let note = model.note {
                HStack(spacing: 6 * z) {
                    RoundedRectangle(cornerRadius: 1.5).fill(Color(note.color)).frame(width: 4 * z, height: 12 * z)
                    Text(note.topic).foregroundStyle(Color(Theme.soft)).layoutPriority(1)
                    Text("/").foregroundStyle(Color(Theme.soft).opacity(0.5))
                    Text(note.title).foregroundStyle(Color(Theme.ink))
                }
                .allowsHitTesting(false).padding(.leading, 4 * z)
            } else { place.padding(.leading, 4 * z) }
            Spacer(minLength: 8 * z)
            if !model.settings {
                Tool(symbol: "scribble.variable", name: "Write or draw with a pen", z: z) { model.startInk() }.disabled(model.working != nil || model.ink != nil)
                Tool(symbol: "flowchart", name: "Draw a pipeline", z: z) { model.draw() }.disabled(model.working != nil || model.sketch != nil)
                Tool(symbol: "play.rectangle", name: "Find videos about this note", z: z) { model.suggest() }
                    .disabled(model.working != nil || model.empty).opacity(model.empty ? 0.4 : 1)
                if let note = model.note {
                    Tool(symbol: note.star ? "star.fill" : "star", name: note.star ? "Remove from Favorites" : "Add to Favorites", z: z, color: note.star ? rgb(0xe0a100) : nil) { model.setStar(note) }
                }
                more
            }
        }
        .font(.system(size: 13 * z)).lineLimit(1).frame(height: 28 * z)
    }

    private var more: some View {
        let style = model.style
        return Dots(name: "More about this page", z: model.zoom) {
            Picker("Letters", selection: Binding(get: { style.letters }, set: { style.letters = $0 })) {
                Text("Simple letters").tag(Letters.clean)
                Text("Book letters").tag(Letters.book)
                Text("Typed letters").tag(Letters.typewriter)
            }
            .pickerStyle(.inline).labelsHidden()
            Button { model.showSettings(true); model.gallery = true } label: { Label("Colour, paper, letters…", systemImage: "paintpalette") }
            Divider()
            if let note = model.note { NoteMenu(model: model, note: note, rename: { model.renameTitle() }, delete: false) }
            else { Button { model.renameTitle() } label: { Label("Rename", systemImage: "pencil") } }
            Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(Ink.named(model.page.string, ""), forType: .string); model.status = "Copied" } label: { Label("Copy the text", systemImage: "doc.on.doc") }
            Divider()
            if let note = model.note {
                Button { model.makePDF() } label: { Label(note.hasPDF ? "Open the PDF" : "Make a PDF", systemImage: "doc.richtext") }
                Button(role: .destructive) { model.askToDelete(note.key) } label: { Label("Delete…", systemImage: "trash") }
            } else {
                Button { model.organize() } label: { Label("Organize", systemImage: "sparkles") }.disabled(model.empty)
                Button(role: .destructive) { model.askToThrowAway() } label: { Label("Throw away…", systemImage: "trash") }.disabled(model.empty)
            }
        }
        .disabled(model.working != nil)
    }

    private var title: some View {
        let z = model.zoom, letters = model.style.letters.title
        return VStack(alignment: .leading, spacing: 3 * z) {
            if model.renaming != nil && model.onPage {
                NameField(model: model, big: true)
            } else {
                Text(model.gallery ? "All looks" : model.settings ? "Settings" : model.note?.title ?? model.draftName ?? (model.into != nil ? "Untitled" : Date().formatted(.dateTime.weekday(.wide).day().month(.wide))))
                    .font(.system(size: 27 * z, weight: .bold, design: letters))
                    .foregroundStyle(Color(Theme.ink))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color(Theme.hover)).opacity(overTitle.on && !model.settings ? 1 : 0).padding(.horizontal, -7 * z).padding(.vertical, -2 * z))
                    .overlay { if !model.settings { DragArea(clicked: { model.renameTitle() }, moved: moved).help("Click to rename") } }  // it can still be dragged
                    .onHover { overTitle.on = $0; if !model.settings { ($0 ? NSCursor.iBeam : .arrow).set() } }
                    .accessibilityAction(named: "Rename") { model.renameTitle() }.spot("title")
            }
            if let note = model.note, !model.settings {
                Label(note.when.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()), systemImage: "clock")
                    .font(.system(size: 11.5 * z)).foregroundStyle(Color(Theme.soft)).lineLimit(1).allowsHitTesting(false)
            }
        }
    }

    @StateObject private var overTitle = Flag()

    // Where the rough note will go. Click it to choose.
    private var place: some View {
        let z = model.zoom
        return Menu {
            Picker("Folder", selection: $model.into) {
                Text("Automatic").tag(String?.none)
                ForEach(model.folders, id: \.self) { Text($0).tag(String?.some($0)) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 4 * z) {
                Text(model.into.map { "New in \($0)" } ?? "Rough note").fontWeight(.medium)
                if !model.folders.isEmpty { Image(systemName: "chevron.down").font(.system(size: 8 * z, weight: .semibold)) }
            }
            .foregroundStyle(Color(model.into == nil ? Theme.soft : Theme.ink)).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .disabled(model.working != nil || model.folders.isEmpty)
        .help("Choose a folder for this note, or let TopNote choose").accessibilityLabel("Folder for this note: \(model.into ?? "automatic")")
    }

    private var hint: some View {
        let z = model.zoom
        return GeometryReader { all in VStack(alignment: .leading, spacing: 0) {
            Text("Write it messy, in Khmer or English.").frame(height: Page.rough.line * z)
            Text("TopNote sorts it into the right folder.").frame(height: Page.rough.line * z)
            Text("Press / for to-do lists, headings, drawings and more.").frame(height: Page.rough.line * z)
        }
        .font(Font(model.style.letters.font(Page.rough.size * z))).foregroundStyle(Color(Theme.soft).opacity(0.75))
        .padding(.leading, Page.gutter(all.size.width, z)).padding(.top, 9 * z) }
        .allowsHitTesting(false)
    }

    private var menu: some View {
        let z = model.zoom
        return GeometryReader { area in
            let row = min(29 * z, (area.size.height - 24) / CGFloat(max(1, model.slash.count))), height = CGFloat(model.slash.count) * row + 12  // all of them fit
            let below = model.slashPoint.y + height + 6 < area.size.height
            VStack(spacing: 0) {
                ForEach(Array(model.slash.enumerated()), id: \.element.id) { i, command in
                    Button { model.pick(command) } label: {
                        HStack(spacing: 10 * z) {
                            Image(systemName: command.symbol).frame(width: 16 * z).foregroundStyle(Color(Theme.soft))
                            Text(command.name).fontWeight(.semibold).frame(width: 66 * z, alignment: .leading)
                            Text(command.detail).foregroundStyle(Color(Theme.soft))
                            Spacer(minLength: 0)
                        }
                        .font(.system(size: 12.5 * z)).lineLimit(1)
                        .padding(.horizontal, 10 * z).frame(height: row)
                        .background(RoundedRectangle(cornerRadius: 7).fill(i == model.slashIndex ? Color(Theme.hover) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { if $0 { model.slashIndex = i } }
                }
            }
            .foregroundStyle(Color(Theme.ink))
            .padding(6).frame(width: 370 * z)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(Theme.sheet)).shadow(color: .black.opacity(0.22), radius: 16, y: 6))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(Theme.edge)))
            .offset(x: max(8, min(model.slashPoint.x - 8, area.size.width - 378 * z)),
                    y: below ? model.slashPoint.y + 4 : max(4, area.size.height - height - 4))
        }
    }

    private var waiting: some View {
        let z = model.zoom
        return VStack(spacing: 12 * z) {
            ProgressView().controlSize(.small)
            Text(model.working ?? "").font(.system(size: 18 * z, weight: .semibold)).foregroundStyle(Color(Theme.ink))
            Text(model.notice.isEmpty ? "Usually a few seconds, sometimes a minute or two.\nYou can close this. The bar will tell you when it is done." : model.notice)
                .font(.system(size: 13 * z, weight: model.notice.isEmpty ? .regular : .semibold))
                .foregroundStyle(Color(model.notice.isEmpty ? Theme.soft : Theme.secret))
                .multilineTextAlignment(.center).lineSpacing(3)
            if model.working == "Organizing your note" {
                Button(model.stopping ? "Stopping…" : "Stop and go back") { model.stopOrganizing() }.buttonStyle(Push(kind: .soft, z: z)).disabled(model.stopping).spot("Stop")
            }
        }
        .padding(24 * z)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(Theme.sheet).opacity(0.93))
    }

    private func card(_ message: Message) -> some View {
        let z = model.zoom
        return VStack(alignment: .leading, spacing: 10 * z) {
            if message.good {
                Label(message.title, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 16 * z, weight: .semibold)).foregroundStyle(Color(Theme.good))
            }
            ScrollView { Text(message.text).font(.system(size: 13 * z)).lineSpacing(3).foregroundStyle(Color(Theme.ink))
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                .frame(maxHeight: 150 * z).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6 * z) {
                Spacer()
                Button(message.buttons.isEmpty || message.good ? "OK" : "Go back") { model.message = nil; model.focusPage() }.buttonStyle(Push(kind: .quiet, z: z))
                ForEach(message.buttons.indices, id: \.self) { i in
                    Button(message.buttons[i].0) { message.buttons[i].1() }
                        .buttonStyle(Push(kind: ["Throw away", "Delete", "Yes, delete it"].contains(message.buttons[i].0) ? .danger : .main, z: z))
                }
            }
        }
        .padding(14 * z)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(Theme.sheet)).shadow(color: .black.opacity(0.2), radius: 16, y: 4))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(Theme.edge)))
        .padding(.horizontal, 28 * z).padding(.bottom, 10 * z)
    }

    private var statusText: String {
        if !model.status.isEmpty { return model.status }
        if model.ready != nil { return "Read it over, then approve it" }
        if model.dirty { return "Writing…" }
        return model.empty ? "Saves by itself" : "Saved"
    }

    private func buttons(short: Bool) -> some View {
        let z = model.zoom
        return HStack(spacing: 6 * z) {
            if let note = model.note {
                Button { model.askToDelete(note.key) } label: { if short { Image(systemName: "trash") } else { Text("Delete") } }
                    .buttonStyle(Push(kind: .quiet, z: z)).help("Delete this note. You are asked twice.").accessibilityLabel("Delete this note")
                ForEach(model.passFiles, id: \.self) { path in
                    Button { model.openFile(path) } label: { Label(short ? "Logins" : "Fill in logins", systemImage: "lock.fill") }
                        .buttonStyle(Push(kind: .secret, z: z)).help("Open \((path as NSString).lastPathComponent)")
                }
                Button { model.makePDF() } label: { Text(model.ready != nil ? (short ? "Approve" : "Approve and make PDF") : note.hasPDF ? "Open PDF" : "Make PDF") }
                    .buttonStyle(Push(kind: .main, z: z)).help(model.ready != nil ? "Approve and make PDF (⌘ Return)" : "⌘ Return")
            } else {
                Button { model.askToThrowAway() } label: { Text("Throw away") }
                    .buttonStyle(Push(kind: .quiet, z: z)).disabled(model.empty)
                Button { model.organize() } label: { HStack(spacing: 7 * z) { Text("Organize"); if !short { Text("⌘↩").opacity(0.6) } } }
                    .buttonStyle(Push(kind: .main, z: z)).disabled(model.empty).help("⌘ Return")
            }
        }
    }

    private var footer: some View {
        let z = model.zoom
        let secret = model.status.contains("password") || model.status.lowercased().contains("account")
        return HStack(spacing: 6 * z) {
            if secret { Image(systemName: "lock.fill").font(.system(size: 11 * z)).foregroundStyle(Color(Theme.secret)) }
            Group { if let sketch = model.sketch, !secret { SketchHint(sketch: sketch) } else { Text(statusText).help(statusText) } }
                .font(.system(size: 12 * z)).foregroundStyle(Color(secret ? Theme.secret : Theme.soft)).lineLimit(2).minimumScaleFactor(0.85)
            Spacer(minLength: 8 * z)
            ViewThatFits(in: .horizontal) {  // shorter words when the page is narrow
                buttons(short: false)
                buttons(short: true)
            }
            .layoutPriority(1)
        }
        .fixedSize(horizontal: false, vertical: true)
        .disabled(model.working != nil || model.settings)
        .opacity(model.settings ? 0 : 1)
        .padding(.leading, 36 * z).padding(.trailing, 14 * z)
        .frame(height: 50 * z)
    }
}

// MARK: your notes, on the left

// The red, yellow and green buttons every Mac window has. Their signs show when you point at them.
struct Lights: View {
    @ObservedObject var model: Model
    @StateObject private var hover = Flag()

    var body: some View {
        HStack(spacing: 8 * model.zoom) {
            light(0xff5f57, "xmark", "Close (Esc)") { model.close() }
            light(0xfebc2e, "minus", "Make it small (⌘M)") { model.close() }
            light(0x28c840, model.full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", model.full ? "Leave full screen (⌃⌘F)" : "Full screen (⌃⌘F)") { model.fill() }
        }
        .onHover { hover.on = $0 }
    }

    private func light(_ color: Int, _ sign: String, _ name: String, _ run: @escaping () -> Void) -> some View {
        let z = model.zoom
        return Button(action: run) {
            Circle().fill(Color(rgb(color))).overlay(Circle().strokeBorder(.black.opacity(0.14), lineWidth: 0.5))
                .overlay { if hover.on { Image(systemName: sign).font(.system(size: 7 * z, weight: .heavy)).foregroundStyle(.black.opacity(0.6)) } }
                .frame(width: 12 * z, height: 12 * z)
                .frame(height: 26 * z).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(name).accessibilityLabel(name).spot(name)
    }
}

struct Tool: View {
    var symbol: String, name: String, z: CGFloat, color: NSColor? = nil
    var run: () -> Void
    @StateObject private var hover = Flag()
    var body: some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 12.5 * z, weight: .medium)).foregroundStyle(Color(color ?? (hover.on ? Theme.ink : Theme.soft)))
                .frame(width: 26 * z, height: 26 * z)
                .background(RoundedRectangle(cornerRadius: 6 * z).fill(hover.on ? Color(Theme.hover) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover.on = $0 }.help(name).accessibilityLabel(name).spot(name)
    }
}

// The ••• with everything you can do.
struct Dots<Items: View>: View {
    var name: String, z: CGFloat
    @ViewBuilder var items: () -> Items
    @StateObject private var hover = Flag()
    var body: some View {
        Menu(content: items) {
            Image(systemName: "ellipsis").font(.system(size: 12.5 * z, weight: .medium)).foregroundStyle(Color(hover.on ? Theme.ink : Theme.soft))
                .frame(width: 26 * z, height: 26 * z)
                .background(RoundedRectangle(cornerRadius: 6 * z).fill(hover.on ? Color(Theme.hover) : .clear))
                .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .onHover { hover.on = $0 }.help(name).accessibilityLabel(name).spot(name)
    }
}

struct NoteMenu: View {
    @ObservedObject var model: Model
    var note: Note, rename: () -> Void, delete = true
    var body: some View {
        Button { model.setStar(note) } label: { Label(note.star ? "Remove from Favorites" : "Add to Favorites", systemImage: note.star ? "star.slash" : "star") }
        Button(action: rename) { Label("Rename", systemImage: "pencil") }
        if delete {
            Divider()
            Button(role: .destructive) { model.askToDelete(note.key) } label: { Label("Delete…", systemImage: "trash") }
        }
    }
}

// Search: one window over everything.
struct Finder: View {
    @ObservedObject var model: Model
    @FocusState private var typing: Bool
    var body: some View {
        let z = model.zoom, found = model.results
        ZStack(alignment: .top) {
            Color.black.opacity(0.22).contentShape(Rectangle()).onTapGesture { model.endFind() }
            VStack(spacing: 0) {
                HStack(spacing: 10 * z) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color(Theme.soft))
                    TextField("Search your notes", text: $model.query)
                        .textFieldStyle(.plain).focused($typing).foregroundStyle(Color(Theme.ink))
                        .onSubmit { if let key = model.highlighted { model.openNote(key) } }
                        .onKeyPress(.downArrow) { model.moveHighlight(1); return .handled }
                        .onKeyPress(.upArrow) { model.moveHighlight(-1); return .handled }
                    Tool(symbol: "xmark", name: "Close the search (Esc)", z: z) { model.endFind() }
                }
                .font(.system(size: 15 * z)).padding(.leading, 14 * z).padding(.trailing, 8 * z).frame(height: 44 * z)
                Color(Theme.edge).frame(height: 1)
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 1 * z) {
                            if found.isEmpty {
                                Text(model.notes.isEmpty ? "Your finished notes will be here." : "No note has all of those words. Try fewer.").font(.system(size: 13 * z)).foregroundStyle(Color(Theme.soft)).padding(10 * z)
                            } else {
                                Text(model.found == nil ? "Recent" : "\(found.count) found").font(.system(size: 11.5 * z, weight: .medium)).foregroundStyle(Color(Theme.soft)).padding(EdgeInsets(top: 6 * z, leading: 9 * z, bottom: 3 * z, trailing: 0))
                            }
                            ForEach(found) { note in
                                Row(z: z, picked: false, lit: note.key == model.highlighted) { model.openNote(note.key) } content: { z in
                                    HStack(spacing: 9 * z) {
                                        Image(systemName: "doc.text").foregroundStyle(Color(note.color)).frame(width: 15 * z)
                                        Text(note.title).fontWeight(.medium)
                                        Spacer(minLength: 10 * z)
                                        Text(note.topic).foregroundStyle(Color(Theme.soft)).font(.system(size: 11.5 * z))
                                    }
                                    .font(.system(size: 13 * z)).lineLimit(1)
                                }
                                .onHover { if $0 { model.highlighted = note.key } }.id(note.key)
                            }
                        }
                        .padding(6 * z)
                    }
                    .onChange(of: model.highlighted) { if let key = model.highlighted { reader.scrollTo(key) } }
                }
                .frame(maxHeight: 250 * z).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 540 * z)
            .background(RoundedRectangle(cornerRadius: 13).fill(Color(Theme.sheet)).shadow(color: .black.opacity(0.3), radius: 24, y: 8))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color(Theme.edge)))
            .padding(EdgeInsets(top: 44 * z, leading: 30 * z, bottom: 12 * z, trailing: 30 * z))
        }
        .onAppear { DispatchQueue.main.async { typing = true } }
        .onChange(of: model.searchFocus) { DispatchQueue.main.async { typing = true } }
    }
}

struct Shelf: View {
    @ObservedObject var model: Model
    var moved: () -> Void

    var body: some View {
        let z = model.zoom
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2 * z) {
                Lights(model: model)
                Spacer(minLength: 2 * z)
                Tool(symbol: "sidebar.left", name: "Hide your notes (⌘\\)", z: z) { model.toggleList() }
            }
            .padding(EdgeInsets(top: 8 * z, leading: 14 * z, bottom: 0, trailing: 8 * z))
            .background(DragArea(moved: moved))
            HStack(spacing: 2 * z) {
                Tabs(model: model, player: model.player)
                Spacer(minLength: 2 * z)
                Tool(symbol: "magnifyingglass", name: "Search (⌘F)", z: z) { model.searchFocus += 1 }.disabled(model.working != nil)
            }
            .padding(EdgeInsets(top: 4 * z, leading: 8 * z, bottom: 4 * z, trailing: 8 * z))
            .background(DragArea(moved: moved))
            if model.tab == .chat { ChatView(model: model).disabled(model.working != nil) }
            if model.tab == .youtube { TubeView(model: model, player: model.player) }
            if model.tab == .notes { list.disabled(model.working != nil).opacity(model.working == nil ? 1 : 0.55) }
            HStack(spacing: 2 * z) {
                Places(model: model, style: model.style).fixedSize()
                Spacer(minLength: 0)
                Tool(symbol: "gearshape", name: "Settings (⌘,)", z: z) { model.showSettings(!model.settings) }.disabled(model.working != nil)
                Tool(symbol: "questionmark.circle", name: "Help", z: z) { model.showSettings(false); model.endSketch(); model.help.toggle() }
            }
            .padding(EdgeInsets(top: 6 * z, leading: 10 * z, bottom: 8 * z, trailing: 8 * z))
            .background(DragArea(moved: moved))
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(Theme.side))
    }

    private func section<C: View>(_ name: String, @ViewBuilder _ more: () -> C) -> some View {
        let z = model.zoom
        return HStack(spacing: 0) {
            Text(name).font(.system(size: 11.5 * z, weight: .medium)).foregroundStyle(Color(Theme.soft))
            Spacer(minLength: 0)
            more()
        }
        .padding(.leading, 8 * z).padding(.top, 9 * z).frame(minHeight: 30 * z)
    }

    // The one rough note. It is always here, so "New" and "carry on" are the same place.
    private var rough: some View {
        let first = model.draftStart
        return Row(z: model.zoom, picked: model.current == nil && !(model.byFolder && model.untitled), lit: false) { model.write() } content: { z in
            HStack(spacing: 8 * z) {
                Image(systemName: "square.and.pencil").font(.system(size: 12.5 * z, weight: .medium)).foregroundStyle(Color(Theme.soft)).frame(width: 16 * z)
                VStack(alignment: .leading, spacing: 1 * z) {
                    Text((first == nil ? "New note" : "Rough note") + (model.into.map { " in \($0)" } ?? "")).font(.system(size: 13 * z, weight: .medium))
                    if let first = first { Text(first.replacingOccurrences(of: #"^\s*(?:[-•*]\s+)?(\[[ xX]\]|#{1,3})\s+"#, with: "", options: .regularExpression)).font(.system(size: 11.5 * z)).foregroundStyle(Color(Theme.soft)) }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Keys(text: "⌘N", z: z)
            }
        }
    }

    // Like a book of contents: where you were last, your favorites, then everything.
    private var list: some View {
        let z = model.zoom, stars = model.notes.filter(\.star)
        return GeometryReader { all in
            ScrollView {
                VStack(alignment: .leading, spacing: 1 * z) {
                    rough
                    todos
                    if model.byFolder && model.notes.count > 5 {
                        section("Recent") {}
                        ForEach(model.notes.prefix(4)) { note in row(note, "recent:") }
                    }
                    if !stars.isEmpty {
                        section("Favorites") {}
                        ForEach(stars) { note in row(note, "star:") }
                    }
                    section("Notes") {
                        Dots(name: "Sort your notes", z: z) {
                            Picker("Sort", selection: $model.byFolder) { Text("By folder").tag(true); Text("By date").tag(false) }.pickerStyle(.inline).labelsHidden()
                        }
                    }
                    ForEach(model.groups, id: \.name) { group in
                        if model.byFolder { Folder(name: group.name, color: group.notes[0].color, model: model) } else { section(group.name) {} }
                        if model.byFolder && model.into == group.name && model.untitled {
                            named("draft", model.draftName ?? "Untitled", picked: model.current == nil) { model.write() } content: { z in
                                line(model.draftName ?? "Untitled", "square.and.pencil", Theme.soft, deep: true, z)
                            }
                        }
                        if !model.byFolder || !model.folded.contains(group.name) { ForEach(group.notes) { note in row(note, "") } }
                    }
                    if model.notes.isEmpty {
                        Text("Finished notes appear here, sorted into folders for you.")
                            .font(.system(size: 12.5 * z)).foregroundStyle(Color(Theme.soft)).lineSpacing(3).padding(8 * z)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: 2 * z, leading: 8 * z, bottom: 12 * z, trailing: 8 * z))
                .frame(minHeight: all.size.height, alignment: .top)
                .contentShape(Rectangle()).onTapGesture { model.endRename(); model.into = nil }  // a click beside the folders: automatic again
            }
        }
    }

    // Every to-do that is still open. Its box is enough to end it; its words open the note.
    @ViewBuilder private var todos: some View {
        let z = model.zoom, all = model.todos
        if !all.isEmpty {
            section("To-do") { Text("\(all.count)").font(.system(size: 11.5 * z)).foregroundStyle(Color(Theme.soft)).padding(.trailing, 9 * z) }
            ForEach(model.allTodos ? all : Array(all.prefix(5))) { one in
                HStack(alignment: .top, spacing: 2 * z) {
                    Tool(symbol: "square", name: "Done: \(one.text)", z: z) { model.tick(one) }
                    Row(z: z, picked: false, lit: false) { model.see(one) } content: { z in
                        VStack(alignment: .leading, spacing: 1 * z) {
                            Text(one.text).font(.system(size: 13 * z, weight: .medium))
                            Text(one.note).font(.system(size: 11 * z)).foregroundStyle(Color(Theme.soft))
                        }
                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .spot("todo:" + one.text)
                }
            }
            if all.count > 5 {
                Row(z: z, picked: false, lit: false) { model.allTodos.toggle() } content: { z in
                    Text(model.allTodos ? "Show less" : "Show all \(all.count)").font(.system(size: 12.5 * z)).foregroundStyle(Color(Theme.soft)).padding(.leading, 28 * z).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func row(_ note: Note, _ from: String) -> some View {
        named("note:" + note.key, note.title, picked: note.key == model.current, renames: from.isEmpty) { model.openNote(note.key) } content: { z in
            line(note.title, "doc.text", note.color, deep: model.byFolder && from.isEmpty, z)
        }
        .id(from + note.key)
        .help("\(note.title)\n\(note.topic), \(note.when.formatted(.dateTime.day().month().year().hour().minute()))")
    }

    private func line(_ text: String, _ symbol: String, _ color: NSColor, deep: Bool, _ z: CGFloat) -> some View {
        HStack(spacing: 8 * z) {
            Image(systemName: symbol).font(.system(size: 12 * z, weight: .medium)).foregroundStyle(Color(color)).frame(width: 16 * z)
            Text(text).font(.system(size: 13 * z, weight: .medium)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.leading, deep ? 20 * z : 0)
    }

    // A row you can rename: double-click it, or right-click it.
    @ViewBuilder
    private func named<C: View>(_ what: String, _ name: String, picked: Bool, renames: Bool = true, run: @escaping () -> Void, @ViewBuilder content: @escaping (CGFloat) -> C) -> some View {
        let note = model.notes.first { "note:" + $0.key == what }
        if model.renaming == what && !model.onPage && renames {
            NameField(model: model).padding(.vertical, 1 * model.zoom)
        } else {
            Hovering { over in
                Row(z: model.zoom, picked: picked, lit: false) { if Panel.clicks == 2 { model.rename(what, name) } else { run() } } content: { z in content(z).padding(.trailing, over && note != nil ? 20 * z : 0) }
                    .contextMenu {
                        if let note { NoteMenu(model: model, note: note, rename: { model.rename(what, name) }) }
                        else { Button("Rename") { model.rename(what, name) } }
                    }
                    .overlay(alignment: .trailing) {
                        if let note { Dots(name: "More about “\(note.title)”", z: model.zoom) { NoteMenu(model: model, note: note, rename: { model.rename(what, name) }) }.padding(.trailing, 3 * model.zoom).opacity(over ? 1 : 0) }
                    }
                    .accessibilityAction(named: "Rename") { model.rename(what, name) }.spot(what)
            }
        }
    }
}

// Knows if the pointer is on it.
struct Hovering<C: View>: View {
    @ViewBuilder var content: (Bool) -> C
    @StateObject private var hover = Flag()
    var body: some View { content(hover.on).onHover { hover.on = $0 } }
}

// The box for a new name.
struct NameField: View {
    @ObservedObject var model: Model
    var big = false  // in the title of the page
    @FocusState private var typing: Bool

    var body: some View {
        let z = model.zoom
        TextField("Name", text: $model.newName).textFieldStyle(.plain).focused($typing)
            .font(big ? .system(size: 27 * z, weight: .bold, design: model.style.letters.title) : .system(size: 13 * z, weight: .medium)).foregroundStyle(Color(Theme.ink))
            .padding(.horizontal, 9 * z).frame(height: (big ? 38 : 28) * z)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(Theme.sheet)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(Theme.good), lineWidth: 1.5))
            .padding(.leading, big ? -9 * z : 0)  // the words stay where they were
            .onSubmit { model.endRename() }
            .onKeyPress(.escape) { model.endRename(keep: false); return .handled }
            .onExitCommand { model.endRename(keep: false) }
            .onAppear { DispatchQueue.main.async { typing = true } }
            .onChange(of: typing) { if !typing { model.endRename() } }
    }
}

// A folder in the list. A click opens or closes it; the + starts a note in it.
struct Folder: View {
    var name: String, color: NSColor
    @ObservedObject var model: Model

    var body: some View {
        let z = model.zoom, open = !model.folded.contains(name)
        if model.renaming == "folder:" + name { NameField(model: model) } else {
            Hovering { over in
                HStack(spacing: 0) {
                    Button {
                        model.fold(name)  // the first of two clicks has closed it: this opens it again
                        if Panel.clicks == 2 { model.rename("folder:" + name, name) } else { model.endRename() }
                    } label: {
                        HStack(spacing: 7 * z) {
                            Image(systemName: "chevron.right").font(.system(size: 8.5 * z, weight: .bold)).foregroundStyle(Color(Theme.soft)).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 9 * z)
                            Image(systemName: "folder").font(.system(size: 12 * z, weight: .medium)).foregroundStyle(Color(color))
                            Text(name).font(.system(size: 13 * z, weight: .medium)).foregroundStyle(Color(Theme.ink)).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.leading, 8 * z).frame(height: 28 * z).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Open or close \(name). Double-click to rename.").accessibilityLabel("Folder \(name)").spot("Folder \(name)").accessibilityValue(open ? "open" : "closed")
                    Dots(name: "More about the folder \(name)", z: z) { items }.opacity(over ? 1 : 0)
                    Tool(symbol: "plus", name: "New note in \(name)", z: z) { model.write(in: name) }.padding(.trailing, 3 * z).opacity(over ? 1 : 0.5)
                }
                .background(RoundedRectangle(cornerRadius: 7).fill(over ? Color(Theme.hover) : .clear))
                .contextMenu { items }
            }
        }
    }

    @ViewBuilder private var items: some View {
        Button { model.write(in: name) } label: { Label("New note here", systemImage: "plus") }
        Button { model.rename("folder:" + name, name) } label: { Label("Rename", systemImage: "pencil") }
        Divider()
        Button(role: .destructive) { model.askToDelete(folder: name) } label: { Label("Delete the folder…", systemImage: "trash") }
    }
}

struct Row<Content: View>: View {
    var z: CGFloat, picked: Bool, lit: Bool
    var run: () -> Void
    @ViewBuilder var content: (CGFloat) -> Content
    @StateObject private var hover = Flag()
    var body: some View {
        Button(action: run) {
            content(z).foregroundStyle(Color(Theme.ink))
                .padding(.horizontal, 8 * z).padding(.vertical, 6 * z)
                .background(RoundedRectangle(cornerRadius: 7).fill(picked ? Color(Theme.picked) : hover.on || lit ? Color(Theme.hover) : .clear))
                .animation(.easeOut(duration: 0.14), value: hover.on)
                .animation(.easeOut(duration: 0.18), value: picked)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover.on = $0 }
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

// MARK: help

struct Help: View {
    @ObservedObject var model: Model
    private let keys = [("Open or close", "⌥ Space"), ("Organize, or make the PDF", "⌘ Return"), ("Tick a to-do, or click its box", "⇧⌘ Return"), ("To-do, heading, numbered list", "[ ]   #   1."), ("Rough note", "⌘N"), ("Search", "⌘F"), ("Home, Chat, YouTube", "⌘1  ⌘2  ⌘3"), ("Back, and forward", "⌘[   ⌘]"), ("Hide or show your notes", "⌘ \\"), ("Full screen", "⌃⌘F"),
                        ("Settings", "⌘,"), ("Text size", "⌘+   ⌘−   ⌘0"), ("Close, or make it small", "Esc   ⌘M")]
    var body: some View {
        let z = model.zoom
        ScrollView {
            VStack(alignment: .leading, spacing: 8 * z) {
                HStack {
                    Text("Shortcuts").font(.system(size: 15 * z, weight: .semibold))
                    Spacer()
                    Button("Done") { model.help = false; model.focusPage() }.buttonStyle(Push(kind: .main, z: z))
                }
                ForEach(keys, id: \.0) { line($0.0, $0.1, z) }
                Text("Type at the start of a line").font(.system(size: 15 * z, weight: .semibold)).padding(.top, 10 * z)
                ForEach(draftCommands) { line($0.detail, $0.name, z) }
            }
            .foregroundStyle(Color(Theme.ink))
            .padding(EdgeInsets(top: 4 * z, leading: 36 * z, bottom: 20 * z, trailing: 28 * z))
        }
        .background(Color(Theme.sheet))
    }
    private func line(_ what: String, _ how: String, _ z: CGFloat) -> some View {
        HStack(spacing: 14 * z) {
            Text(how).fontWeight(.semibold).frame(width: 110 * z, alignment: .leading)
            Text(what).foregroundStyle(Color(Theme.soft))
        }
        .font(.system(size: 13 * z))
    }
}
