// The settings page, and the choices it keeps.
import SwiftUI
import UniformTypeIdentifiers

enum Look: String, CaseIterable { case auto = "Same as Mac", light = "Light", dark = "Dark" }
enum Lines: String, CaseIterable { case lines = "Lines", grid = "Grid", dots = "Dots", margin = "Margin", plain = "Plain"
    static let red = rgb(0xd9534f, 0.5)  // the line on the left of a school notebook
}
enum Small: String, CaseIterable { case onTop = "On top", behind = "Behind windows", hidden = "Only the logo" }
enum Letters: String, CaseIterable { case clean = "Clean", book = "Book", typewriter = "Typewriter", round = "Round", classic = "Classic", hand = "Handwriting"
    var title: Font.Design { self == .book || self == .classic ? .serif : .default }  // for big titles
    func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        let plain = NSFont.systemFont(ofSize: size, weight: weight), bold = weight.rawValue >= NSFont.Weight.semibold.rawValue
        func shaped(_ design: NSFontDescriptor.SystemDesign) -> NSFont { plain.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: size) } ?? plain }
        switch self {
        case .clean: return plain
        case .book: return shaped(.serif)
        case .typewriter: return shaped(.monospaced)
        case .round: return shaped(.rounded)
        case .classic: return NSFont(name: bold ? "Baskerville-Bold" : "Baskerville", size: size * 1.08) ?? shaped(.serif)
        case .hand: return NSFont(name: bold ? "Noteworthy-Bold" : "Noteworthy-Light", size: size) ?? shaped(.rounded)
        }
    }
}

// A whole look in one click.
struct Ready: Equatable {
    var name: String, look: Look, paper: String, lines: Lines, letters: Letters
    static let main = [
        Ready(name: "Simple", look: .auto, paper: "White", lines: .plain, letters: .clean),
        Ready(name: "Classic", look: .auto, paper: "White", lines: .lines, letters: .clean),
        Ready(name: "Milk", look: .light, paper: "Cream", lines: .lines, letters: .book),
        Ready(name: "Meadow", look: .light, paper: "Forest", lines: .dots, letters: .clean),
        Ready(name: "Blossom", look: .light, paper: "Rose", lines: .plain, letters: .book),
        Ready(name: "Blueprint", look: .light, paper: "Sky", lines: .grid, letters: .typewriter),
        Ready(name: "Dusk", look: .dark, paper: "Lavender", lines: .dots, letters: .book),
        Ready(name: "Forest", look: .dark, paper: "Forest", lines: .lines, letters: .book),
        Ready(name: "Midnight", look: .dark, paper: "Midnight", lines: .grid, letters: .clean)]
    static let all = main + [
        Ready(name: "Notebook", look: .light, paper: "White", lines: .margin, letters: .hand),
        Ready(name: "Legal pad", look: .light, paper: "Lemon", lines: .margin, letters: .book),
        Ready(name: "Newspaper", look: .light, paper: "Stone", lines: .plain, letters: .classic),
        Ready(name: "Peach tea", look: .light, paper: "Peach", lines: .lines, letters: .round),
        Ready(name: "Lagoon", look: .light, paper: "Teal", lines: .dots, letters: .round),
        Ready(name: "Café", look: .light, paper: "Coffee", lines: .lines, letters: .classic),
        Ready(name: "Raspberry", look: .light, paper: "Berry", lines: .dots, letters: .round),
        Ready(name: "Lilac", look: .light, paper: "Lavender", lines: .lines, letters: .hand),
        Ready(name: "Cloud", look: .light, paper: "Sky", lines: .plain, letters: .round),
        Ready(name: "Ink", look: .dark, paper: "Black", lines: .lines, letters: .book),
        Ready(name: "Terminal", look: .dark, paper: "Black", lines: .plain, letters: .typewriter),
        Ready(name: "Espresso", look: .dark, paper: "Coffee", lines: .lines, letters: .classic),
        Ready(name: "Deep sea", look: .dark, paper: "Teal", lines: .grid, letters: .typewriter),
        Ready(name: "Plum", look: .dark, paper: "Berry", lines: .dots, letters: .book),
        Ready(name: "Slate", look: .dark, paper: "Stone", lines: .margin, letters: .clean),
        Ready(name: "Campfire", look: .dark, paper: "Peach", lines: .lines, letters: .hand)]
    // Auto: light while the sun is up, dark after.
    static let day = [(5, "Milk"), (18, "Forest")]
    func same(as other: Ready) -> Bool { look == other.look && paper == other.paper && lines == other.lines && letters == other.letters }
    var dark: Bool { look == .auto ? isDark(NSApp.effectiveAppearance) : look == .dark }
    static func at(_ hour: Int) -> Ready {
        let name = day.last { $0.0 <= hour }?.1 ?? day.last!.1  // after midnight it is still night
        return all.first { $0.name == name }!
    }
}

// Choices about how the bar looks. Kept on this Mac by the bar itself.
final class Style: ObservableObject {
    private let store = UserDefaults.standard
    var changed: () -> Void = {}
    @Published var look: Look { didSet { choose(look.rawValue, "look") } }
    @Published var paper: Paper { didSet { choose(paper.name, "paper") } }
    @Published var lines: Lines { didSet { choose(lines.rawValue, "lines") } }
    @Published var letters: Letters { didSet { choose(letters.rawValue, "letters") } }
    @Published private(set) var auto: Bool { didSet { store.set(auto, forKey: "autoLook") } }  // the look follows the time of day
    private var several = false
    @Published var small: Small { didSet { keep(small.rawValue, "small") } }  // the closed bar
    @Published var noteOnTop: Bool { didSet { store.set(!noteOnTop, forKey: "noteNotOnTop"); changed() } }
    @Published var openPDF: Bool { didSet { store.set(!openPDF, forKey: "keepPDFClosed") } }
    @Published private(set) var picture: NSImage?

    init() {
        look = Look(rawValue: store.string(forKey: "look") ?? "") ?? .auto
        paper = Paper.all.first { [store] in $0.name == store.string(forKey: "paper") } ?? Paper.all[0]
        let fresh = store.integer(forKey: "design") >= 2 || ["look", "paper", "lines", "letters"].allSatisfy { [store] in store.string(forKey: $0) == nil }
        lines = Lines(rawValue: store.string(forKey: "lines") ?? "") ?? (fresh ? .plain : .lines)  // before, lines were the usual
        letters = Letters(rawValue: store.string(forKey: "letters") ?? "") ?? .clean
        auto = store.bool(forKey: "autoLook")
        small = Small(rawValue: store.string(forKey: "small") ?? "") ?? .onTop
        noteOnTop = !store.bool(forKey: "noteNotOnTop")
        openPDF = !store.bool(forKey: "keepPDFClosed")
        picture = NSImage(contentsOf: Style.pictureFile)
        if store.integer(forKey: "design") < 2 {  // the new design shows itself once; a look you made yourself stays
            store.set(2, forKey: "design")
            if ready != nil { use(Ready.all[0]) } else { store.set(lines.rawValue, forKey: "lines") }
        }
    }

    private func keep(_ value: String, _ name: String) {
        store.set(value, forKey: name)
        changed()
    }

    // Choosing something yourself turns Auto off.
    private func choose(_ value: String, _ name: String) {
        if several { store.set(value, forKey: name) } else { auto = false; keep(value, name) }
    }

    var ready: Ready? { Ready.all.first { $0.look == look && $0.paper == paper.name && $0.lines == lines && $0.letters == letters } }

    // What is on the page now, with its name if it is one of ours.
    var now: Ready { ready ?? Ready(name: "Your own", look: look, paper: paper.name, lines: lines, letters: letters) }

    func use(_ ready: Ready, auto on: Bool = false) {
        several = true
        look = ready.look; paper = Paper.named(ready.paper); lines = ready.lines; letters = ready.letters
        several = false
        auto = on
        changed()
    }

    func followDay(_ hour: Int = Calendar.current.component(.hour, from: Date())) { use(Ready.at(hour), auto: true) }

    // Called now and then: is it time for the next look?
    func checkDay(_ hour: Int = Calendar.current.component(.hour, from: Date())) {
        if auto && ready != Ready.at(hour) { followDay(hour) }
    }

    // A smaller copy is kept, so the page still has its picture if you move or delete the original.
    static var pictureFile: URL {
        let name = ProcessInfo.processInfo.processName == "telenote-bar" ? "telenote" : ProcessInfo.processInfo.processName
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(name + "/background.jpg")
    }

    func setPicture(_ file: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2400] as CFDictionary),
              let data = NSBitmapImageRep(cgImage: small).representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else { return false }
        do {
            try FileManager.default.createDirectory(at: Style.pictureFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: Style.pictureFile, options: .atomic)
        } catch { return false }
        picture = NSImage(data: data)
        changed()
        return picture != nil
    }

    func removePicture() {
        try? FileManager.default.removeItem(at: Style.pictureFile)
        picture = nil
        changed()
    }

    func reset() {
        use(Ready.all[0])
        removePicture()
    }
}

// Notes in these places are also copied to the internet.
func syncsOnline(_ path: String) -> Bool {
    if ["/Library/CloudStorage/", "/Library/Mobile Documents/", "/Dropbox", "/OneDrive", "/Google Drive"].contains(where: path.contains) { return true }
    var folder = URL(fileURLWithPath: path)
    while !FileManager.default.fileExists(atPath: folder.path) && folder.path != "/" { folder.deleteLastPathComponent() }
    return FileManager.default.isUbiquitousItem(at: folder)
}

// What the preview shows while you look around, and the look to go back to.
final class Trial: ObservableObject {
    @Published var shown: Ready?
    @Published var before: Ready?
    var wasAuto = false
    #if UITEST
    static weak var last: Trial?  // tests cannot move the real cursor
    init() { Trial.last = self }
    #endif
}

struct SettingsPage: View {
    @ObservedObject var model: Model
    @ObservedObject var style: Style
    @StateObject private var trial = Trial()

    var body: some View {
        ZStack {
            if model.gallery { gallery.transition(.opacity) } else { main.transition(.opacity) }
        }
        .animation(.smooth(duration: 0.2), value: model.gallery)
        .background(Color(Theme.sheet))
        .disabled(model.working != nil)
    }

    private var main: some View {
        let z = model.zoom
        return ScrollView {
            VStack(alignment: .leading, spacing: 12 * z) {
                HStack {
                    title("Look", z)
                    Spacer()
                    Button("Done") { model.showSettings(false) }.buttonStyle(Push(kind: .main, z: z))
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104 * z), spacing: 12 * z)], alignment: .leading, spacing: 12 * z) {
                    card("Auto", style.auto, z) { style.followDay() } content: {
                        HStack(spacing: 0) { ForEach(Ready.day, id: \.1) { sample(Ready.at($0.0), z, words: false) } }
                            .overlay { Image(systemName: "clock").font(.system(size: 15 * z, weight: .semibold)).foregroundStyle(.white)
                                .padding(7 * z).background(Circle().fill(.black.opacity(0.55))) }
                    }
                    .help("Milk in the day, Forest from 6 in the evening.")
                    ForEach(Ready.main, id: \.name) { one in
                        card(one.name, !style.auto && style.ready == one, z) { style.use(one) } content: { sample(one, z, words: true) }
                    }
                    card("More looks…", false, z) { openGallery() } content: {
                        ZStack {
                            HStack(spacing: 0) { ForEach(["Notebook", "Lagoon", "Raspberry", "Espresso"], id: \.self) { name in sample(Ready.all.first { $0.name == name }!, z, words: false) } }
                            Image(systemName: "plus").font(.system(size: 15 * z, weight: .semibold)).foregroundStyle(.white)
                                .padding(8 * z).background(Circle().fill(.black.opacity(0.55)))
                        }
                    }
                }
                row("Theme", z) { choice(Look.allCases, style.look, z) { style.look = $0 } }
                row("Your picture", z) {
                    HStack(spacing: 8 * z) {
                        if let picture = style.picture {
                            Image(nsImage: picture).resizable().scaledToFill().frame(width: 46 * z, height: 30 * z)
                                .clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityLabel("Your background picture")
                        }
                        Button(style.picture == nil ? "Choose a picture…" : "Change…") { model.choosePicture() }.buttonStyle(Push(kind: .soft, z: z))
                        if style.picture != nil { Button("Remove") { style.removePicture() }.buttonStyle(Push(kind: .quiet, z: z)) }
                    }
                }
                row("Page style", z) {
                    Button("Colour, paper, letters…") { openGallery() }.buttonStyle(Push(kind: .soft, z: z))
                }
                textSize(z)
                title("Notes folder", z).padding(.top, 12 * z)
                VStack(alignment: .leading, spacing: 9 * z) {
                    HStack(spacing: 8 * z) {
                        Image(systemName: "folder.fill").foregroundStyle(Color(Theme.soft))
                        Text((model.folder as NSString).abbreviatingWithTildeInPath).fontWeight(.medium)
                            .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    }
                    .font(.system(size: 13 * z))
                    HStack(spacing: 8 * z) {
                        Button("Move…") { model.chooseFolder() }.buttonStyle(Push(kind: .soft, z: z)).help("Choose another folder. TopNote moves your notes, PDFs and password files there.")
                        Button("Show in Finder") { model.openFile(model.folder) }.buttonStyle(Push(kind: .quiet, z: z))
                    }
                }
                title("Google", z).padding(.top, 12 * z)
                HStack(spacing: 8 * z) {
                    Text(model.login == "in" ? "You are signed in." : "You are not signed in yet.").font(.system(size: 13 * z))
                    if model.login == "in" {
                        Button("Use another account…") { model.message = Message(text: "Sign out here, and sign in with another Google account?", buttons: [("Continue", { model.message = nil; model.signIn("other") })]) }.buttonStyle(Push(kind: .soft, z: z))
                    } else { Button("Sign in with Google") { model.signIn("start") }.buttonStyle(Push(kind: .main, z: z)).spot("Settings sign in") }
                }
                title("YouTube", z).padding(.top, 12 * z)
                toggle("Suggest videos for my note", "Google reads the note, never logins or /private notes.", model.autoSuggest, z) { model.autoSuggest.toggle() }
                title("Screen", z).padding(.top, 12 * z)
                row("Small bar", z) { choice(Small.allCases, style.small, z) { style.small = $0 } }
                    .help("When TopNote is closed: above every window, behind them, or only the logo.")
                if Engine.inside { toggle("Open TopNote when I turn on my Mac", "", model.atLogin, z) { model.openAtLogin(!model.atLogin) } }
                toggle("Keep open notes on top", "", style.noteOnTop, z) { style.noteOnTop.toggle() }
                title("PDFs", z).padding(.top, 12 * z)
                toggle("Open when ready", "", style.openPDF, z) { style.openPDF.toggle() }
                toggle("Show real logins", "Turn off before you share a PDF.",
                       model.pdfLogins, z) { model.setPDFLogins(!model.pdfLogins) }
                Button("Reset the look") { model.resetLook() }.buttonStyle(Push(kind: .quiet, z: z)).padding(.top, 8 * z).padding(.leading, -12 * z)
                Text("TopNote \(model.version)").font(.system(size: 12 * z)).foregroundStyle(Color(Theme.soft)).textSelection(.enabled)
            }
            .foregroundStyle(Color(Theme.ink))
            .padding(EdgeInsets(top: 4 * z, leading: 36 * z, bottom: 24 * z, trailing: 28 * z))
        }
    }

    private func textSize(_ z: CGFloat) -> some View {
        row("Text size", z) {
            HStack(spacing: 4 * z) {
                Button("−") { model.changeZoom(-0.1) }.buttonStyle(Push(kind: .soft, z: z)).accessibilityLabel("Smaller")
                Text("\(Int((z * 100).rounded()))%").font(.system(size: 13 * z)).monospacedDigit().frame(width: 48 * z)
                Button("+") { model.changeZoom(0.1) }.buttonStyle(Push(kind: .soft, z: z)).accessibilityLabel("Bigger")
            }
        }
    }

    // MARK: all the looks, with a preview beside them

    private func openGallery() {
        model.gallery = true
    }

    private var gallery: some View {
        let z = model.zoom
        return GeometryReader { area in
            let wide = area.size.width > 560 * z
            let page = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 18 * z)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 10 * z))
            page {
                VStack(alignment: .leading, spacing: 9 * z) {
                    Preview(ready: trial.shown ?? style.now, picture: style.picture, z: z, height: wide ? min(300 * z, area.size.height - 62 * z) : 108 * z)
                    HStack(spacing: 6 * z) {
                        Text((trial.shown ?? style.now).name).font(.system(size: 13 * z, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 0)
                        if let before = trial.before, before != style.now {
                            Button("Undo") { style.use(before, auto: trial.wasAuto) }.buttonStyle(Push(kind: .quiet, z: z)).help("Back to the look you had").spot("Undo")
                        }
                        Button("Surprise me") { surprise() }.buttonStyle(Push(kind: .soft, z: z))
                        Button("Done") { model.gallery = false }.buttonStyle(Push(kind: .main, z: z))
                    }
                }
                .frame(width: wide ? min(330 * z, area.size.width * 0.45) : nil)
                ScrollView { options(z).padding(.bottom, 20 * z).padding(2) }
            }
            .padding(EdgeInsets(top: 4 * z, leading: 36 * z, bottom: 10 * z, trailing: 20 * z))
        }
        .foregroundStyle(Color(Theme.ink))
        .onAppear { trial.shown = nil; trial.before = style.now; trial.wasAuto = style.auto }
    }

    private func surprise() {
        if let one = Ready.all.filter({ $0 != style.now }).randomElement() { trial.shown = nil; style.use(one) }
    }

    private func options(_ z: CGFloat) -> some View {
        let now = style.now
        func with(_ change: (inout Ready) -> Void) -> Ready { var one = now; change(&one); return Ready.all.first { $0.same(as: one) } ?? { one.name = "Your own"; return one }() }
        let columns = [GridItem(.adaptive(minimum: 84 * z), spacing: 10 * z)]
        return VStack(alignment: .leading, spacing: 10 * z) {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10 * z) {
                ForEach(Ready.all, id: \.name) { one in
                    card(one.name, now == one, z) { style.use(one) } content: { sample(one, z, words: true) }.spot("all " + one.name).onHover { look(at: one, $0) }
                }
            }
            title("Colour", z).padding(.top, 8 * z)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 30 * z), spacing: 6 * z)], alignment: .leading, spacing: 6 * z) {
                ForEach(Paper.all, id: \.name) { paper in swatch(paper, z).onHover { look(at: with { $0.paper = paper.name }, $0) } }
            }
            title("Paper", z).padding(.top, 8 * z)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10 * z) {
                ForEach(Lines.allCases, id: \.self) { lines in
                    let one = with { $0.lines = lines }
                    card(lines.rawValue, now.lines == lines, z) { style.lines = lines } content: { sample(one, z, words: false) }.onHover { look(at: one, $0) }
                }
            }
            title("Letters", z).padding(.top, 8 * z)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10 * z) {
                ForEach(Letters.allCases, id: \.self) { letters in
                    let one = with { $0.letters = letters }
                    card(letters.rawValue, now.letters == letters, z) { style.letters = letters } content: { sample(one, z, words: true) }.onHover { look(at: one, $0) }
                }
            }
            title("Light or dark", z).padding(.top, 8 * z)
            choice(Look.allCases, style.look, z) { style.look = $0 }
            textSize(z)
        }
    }

    private func look(at one: Ready, _ over: Bool) {
        if over { trial.shown = one } else if trial.shown == one { trial.shown = nil }
    }

    // A small page in that look.
    @ViewBuilder private func sample(_ one: Ready, _ z: CGFloat, words: Bool) -> some View {
        let paper = Paper.named(one.paper)
        ZStack(alignment: .topLeading) {
            Color(paper.sheet)
            Ruling(lines: one.lines, gap: 11 * z).fill(Color(paper.rule))
            if one.lines == .margin { Color(Lines.red).frame(width: 1).padding(.leading, 6 * z) }
            if words {
                Text("Aa").font(Font(one.letters.font(20 * z, .medium)))
                    .foregroundStyle(Color(Theme.ink)).padding(.leading, 9 * z).padding(.top, 7 * z)
            }
        }
        .environment(\.colorScheme, one.dark ? .dark : .light)
    }

    private func card<Content: View>(_ name: String, _ on: Bool, _ z: CGFloat, _ pick: @escaping () -> Void, @ViewBuilder content: () -> Content) -> some View {
        Button(action: pick) {
            VStack(alignment: .leading, spacing: 5 * z) {
                content().frame(height: 58 * z).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color(on ? Theme.ink : Theme.soft).opacity(on ? 1 : 0.35), lineWidth: on ? 2 : 1))
                Text(name).font(.system(size: 12 * z, weight: on ? .semibold : .regular)).foregroundStyle(Color(on ? Theme.ink : Theme.soft))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).spot(name).accessibilityLabel("\(name) look").accessibilityAddTraits(on ? .isSelected : [])
    }

    private func title(_ text: String, _ z: CGFloat) -> some View {
        Text(text).font(.system(size: 15 * z, weight: .semibold)).accessibilityAddTraits(.isHeader)
    }

    private func row<Content: View>(_ name: String, _ z: CGFloat, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 10 * z) {
            Text(name).font(.system(size: 13 * z)).foregroundStyle(Color(Theme.soft)).frame(width: 92 * z, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
        .frame(minHeight: 30 * z)
    }

    private func choice<T: RawRepresentable & Hashable>(_ all: [T], _ now: T, _ z: CGFloat, _ pick: @escaping (T) -> Void) -> some View where T.RawValue == String {
        HStack(spacing: 2 * z) {
            ForEach(all, id: \.self) { one in
                Button { pick(one) } label: {
                    Text(one.rawValue).font(.system(size: 12.5 * z, weight: one == now ? .semibold : .regular)).lineLimit(1).fixedSize()
                        .foregroundStyle(Color(one == now ? Theme.ink : Theme.soft))
                        .padding(.horizontal, 10 * z).frame(height: 26 * z)
                        .background(RoundedRectangle(cornerRadius: 7).fill(one == now ? Color(Theme.raised) : .clear)
                            .shadow(color: .black.opacity(one == now ? 0.12 : 0), radius: 2, y: 1))
                        .animation(.smooth(duration: 0.18), value: one == now)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(one == now ? .isSelected : [])
            }
        }
        .padding(2 * z)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color(Theme.hover)))
    }

    private func swatch(_ paper: Paper, _ z: CGFloat) -> some View {
        let on = paper.name == style.paper.name
        return Button { style.paper = paper } label: {
            Circle().fill(Color(paper.spot)).overlay(Circle().strokeBorder(Color(Theme.soft).opacity(0.5)))
                .frame(width: 22 * z, height: 22 * z).padding(3 * z)
                .overlay(Circle().strokeBorder(Color(Theme.ink), lineWidth: on ? 2 : 0))
                .contentShape(Circle())
        }
        .buttonStyle(.plain).help(paper.name).accessibilityLabel(paper.name).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func toggle(_ name: String, _ more: String, _ on: Bool, _ z: CGFloat, _ flip: @escaping () -> Void) -> some View {
        Button(action: flip) {
            HStack(alignment: .top, spacing: 10 * z) {
                Capsule().fill(Color(on ? Theme.good : Theme.soft).opacity(on ? 1 : 0.45)).frame(width: 34 * z, height: 20 * z)
                    .overlay(alignment: on ? .trailing : .leading) { Circle().fill(.white).padding(2.5 * z) }
                    .animation(.smooth(duration: 0.2), value: on)
                VStack(alignment: .leading, spacing: 3 * z) {
                    Text(name).font(.system(size: 13 * z)).frame(minHeight: 20 * z)
                    if !more.isEmpty {
                        Text(more).font(.system(size: 12 * z)).foregroundStyle(Color(Theme.soft)).lineSpacing(2)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityValue(on ? "On" : "Off")
    }
}

// The paper pattern on a small sample.
struct Ruling: Shape {
    var lines: Lines, gap: CGFloat
    func path(in all: CGRect) -> Path {
        var p = Path()
        if lines == .plain { return p }
        for y in stride(from: all.minY + gap, to: all.maxY, by: gap) {
            if lines == .dots { for x in stride(from: all.minX + gap, to: all.maxX, by: gap) { p.addEllipse(in: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)) } }
            else { p.addRect(CGRect(x: all.minX, y: y, width: all.width, height: 1)) }
        }
        if lines == .grid { for x in stride(from: all.minX + gap, to: all.maxX, by: gap) { p.addRect(CGRect(x: x, y: all.minY, width: 1, height: all.height)) } }
        return p
    }
}

// A small TopNote in the look you point at: a messy page, a finished note and the notes list.
struct Preview: View {
    var ready: Ready
    var picture: NSImage?
    var z: CGFloat
    var height: CGFloat  // a small window shows only the top of it

    var body: some View {
        let paper = Paper.named(ready.paper), gap = 19 * z
        func words(_ text: String, _ size: CGFloat = 10.5, _ weight: NSFont.Weight = .regular) -> some View {
            Text(text).font(Font(ready.letters.font(size * z, weight))).lineLimit(1)
        }
        return HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Sunday, 27 December").font(.system(size: 14 * z, weight: .bold, design: ready.letters.title)).lineLimit(1)
                    .padding(.leading, 16 * z).padding(.top, 11 * z).padding(.bottom, 4 * z)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(["exam ir ml tomorrow 8am", "- buy ink", "- call dara about data", "ប្រជុំនៅថ្ងៃច័ន្ទ"], id: \.self) { line in
                        words(line).frame(height: gap, alignment: .bottom).padding(.leading, 16 * z)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(alignment: .topLeading) {
                    ZStack(alignment: .topLeading) {
                        Ruling(lines: ready.lines, gap: gap).fill(Color(paper.rule)).padding(.horizontal, 12 * z)
                        if ready.lines == .margin { Color(Lines.red).frame(width: 1).padding(.leading, 11 * z) }
                    }
                    .padding(.bottom, -2)
                }
                Color(paper.edge).frame(height: 1).padding(.top, 12 * z).padding(.bottom, 8 * z)
                VStack(alignment: .leading, spacing: 4 * z) {
                    HStack(spacing: 5 * z) {
                        RoundedRectangle(cornerRadius: 1).fill(Color(Theme.folder("#7c3aed"))).frame(width: 3 * z, height: 10 * z)
                        Text("Exams").font(.system(size: 9.5 * z, weight: .semibold)).foregroundStyle(Color(Theme.folder("#7c3aed")))
                    }
                    words("Exam tomorrow", 12, .bold)
                    words("• IR and ML, 8:00, room 204")
                    words("• Bring your student card")
                }
                .padding(.leading, 16 * z)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Color(paper.edge).frame(width: 1)
            VStack(alignment: .leading, spacing: 8 * z) {
                RoundedRectangle(cornerRadius: 4).fill(Color(paper.sheet)).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(paper.edge))).frame(height: 15 * z)
                ForEach(["#7c3aed", "#4d7c0f", "#b91c1c"], id: \.self) { color in
                    VStack(alignment: .leading, spacing: 4 * z) {
                        Capsule().fill(Color(Theme.ink).opacity(0.75)).frame(width: 50 * z, height: 4 * z)
                        Capsule().fill(Color(Theme.folder(color))).frame(width: 26 * z, height: 3 * z)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(9 * z).frame(width: 78 * z).background(Color(paper.side))
        }
        .frame(height: height, alignment: .top)
        .foregroundStyle(Color(Theme.ink))
        .background {
            if let picture { Image(nsImage: picture).resizable().scaledToFill().overlay(Color(paper.sheet).opacity(0.84)) } else { Color(paper.sheet) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color(paper.edge)))
        .environment(\.colorScheme, ready.dark ? .dark : .light)
        .shadow(color: .black.opacity(0.16), radius: 7, y: 3)
        .accessibilityElement(children: .ignore).accessibilityLabel("Preview of \(ready.name)")
    }
}
