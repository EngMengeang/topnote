// The YouTube tab: songs first, other videos when you ask, and videos about your note.
import SwiftUI

struct Video: Identifiable, Equatable {
    let id, title, by, length: String
    let isList: Bool
    init(_ row: [String: Any]) {
        id = row["id"] as? String ?? ""
        title = row["title"] as? String ?? ""
        by = row["by"] as? String ?? ""
        length = row["length"] as? String ?? ""
        isList = row["list"] as? Bool ?? false
    }
    var row: [String: Any] { ["id": id, "title": title, "by": by, "length": length, "list": isList] }
}

final class Player: NSObject, ObservableObject {
    static let songs = "Songs", liked = "Liked", lists = "Playlists", note = "For this note"
    // The program finds the videos, with your Google login. YouTube's own player shows them here.
    var send: ([String: Any], @escaping ([String: Any]?) -> Void) -> Void = { _, _ in }
    @Published private(set) var playing = false
    @Published private(set) var problem = ""
    @Published private(set) var account = false
    @Published private(set) var needsGoogle = false
    @Published private(set) var videos: [Video] = []
    @Published private(set) var looking = false
    @Published private(set) var heading = ""
    @Published private(set) var video: Video?  // the one that plays
    @Published var big = false  // on the page instead of in the tab
    @Published var words = ""
    @Published var volume = UserDefaults.standard.object(forKey: "volume") as? Double ?? 0.6 {
        didSet {
            UserDefaults.standard.set(volume, forKey: "volume")
            if video != nil { screen.run("p.setVolume(\(Int(volume * 100)))") }
        }
    }
    let screen = Screen()
    private var queue: [Video] = [], search = 0, loading = false, bad = 0

    override init() {
        super.init()
        screen.heard = { [unowned self] what, number in heard(what, number) }
    }

    var name: String { video?.title ?? "" }

    // Songs come first. Other videos only when you ask for them.
    func visit() { if heading.isEmpty { find(["do": "songs"], Player.songs) } }

    // Your playlists, or one of them: a place you can come back to.
    struct Asked: Equatable { var body: [String: String], name: String }
    private(set) var list: Asked?
    func find(_ body: [String: Any], _ name: String) {
        list = ["list", "lists"].contains(body["do"] as? String ?? "") ? Asked(body: body.compactMapValues { $0 as? String }, name: name) : nil
        problem = ""
        looking = true
        heading = name
        videos = []
        search += 1
        let mine = search
        send(body) { [weak self] reply in
            guard let self, mine == self.search else { return }
            self.looking = false
            self.account = reply?["account"] as? Bool ?? self.account
            self.needsGoogle = reply?["login"] as? Bool ?? false
            self.problem = reply == nil ? "TopNote is not answering." : reply?["problem"] as? String ?? ""
            self.videos = (reply?["items"] as? [[String: Any]] ?? []).map(Video.init)
        }
    }

    func searchTube() {
        let wanted = words.trimmingCharacters(in: .whitespaces)
        if !wanted.isEmpty { find(["do": "search", "words": wanted], "Results") }
    }

    func play(_ wanted: Video) {
        if wanted.isList { find(["do": "list", "id": wanted.id], wanted.title); return }
        if wanted == video { toggle(); return }
        bad = 0
        queue = videos.filter { !$0.isList }
        start(wanted)
    }

    private func start(_ wanted: Video) {
        problem = ""
        video = wanted
        playing = true
        loading = true
        screen.load(wanted.id, volume: Int(volume * 100))
    }

    private func heard(_ what: String, _ number: Int) {
        guard video != nil else { return }
        switch (what, number) {
        case ("state", 1): playing = true; loading = false; bad = 0
        case ("state", 2): if !loading { playing = false }  // the old one stops when a new one loads
        case ("state", 0): step(1)
        case ("error", _):  // removed, or its owner allows it only on YouTube itself
            bad += 1
            let name = video!.title
            if bad < min(4, queue.count) { step(1) } else { playing = false }
            problem = "“\(name)” only plays on YouTube."
        default: break
        }
    }

    func toggle() {
        guard video != nil else { return }
        screen.run(playing ? "p.pauseVideo()" : "p.playVideo()")
        playing.toggle()
    }

    func step(_ by: Int) {
        guard let video, let at = queue.firstIndex(of: video) else { return }
        start(queue[(at + by + queue.count) % queue.count])
    }

    func stop() {
        video = nil
        big = false
        playing = false
        screen.close()
    }
}

struct Chip: View {
    var name: String, on: Bool, z: CGFloat
    var run: () -> Void
    var body: some View {
        Button(action: run) {
            Text(name).font(.system(size: 12 * z, weight: on ? .semibold : .medium)).foregroundStyle(Color(on ? Theme.ink : Theme.soft))
                .padding(.horizontal, 8 * z).frame(height: 24 * z)
                .background(RoundedRectangle(cornerRadius: 7 * z).fill(on ? Color(Theme.hover) : .clear)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

// A video's picture, from YouTube.
struct Thumb: View {
    var id: String
    var body: some View {
        #if UITEST
        LinearGradient(colors: [.teal, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)  // tests stay off the internet
        #else
        Color.black.opacity(0.12).overlay {
            AsyncImage(url: URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
        }
        .clipped()
        #endif
    }
}

// Before anything plays: the first video waits where videos play, so you can see that they do.
struct Cover: View {
    var video: Video?, z: CGFloat
    var play: (Video) -> Void
    @StateObject private var hover = Flag()

    var body: some View {
        Button { if let video { play(video) } } label: {
            ZStack {
                if let video {
                    Thumb(id: video.id).id(video.id)
                    LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                } else { Color(Theme.hover) }
                Image(systemName: "play.fill").font(.system(size: 19 * z)).foregroundStyle(.white)
                    .padding(15 * z).background(Circle().fill(.black.opacity(hover.on ? 0.85 : 0.6)))
                    .scaleEffect(hover.on ? 1.06 : 1).animation(.easeOut(duration: 0.14), value: hover.on)
                VStack(alignment: .leading, spacing: 1 * z) {
                    Spacer()
                    Text(video == nil ? "Videos play here" : "Watch it here").font(.system(size: 11 * z, weight: .medium)).opacity(0.85)
                    if let video { Text(video.title).font(.system(size: 13 * z, weight: .semibold)).lineLimit(1) }
                }
                .foregroundStyle(video == nil ? Color(Theme.soft) : .white)
                .frame(maxWidth: .infinity, alignment: .leading).padding(10 * z)
            }
            .clipShape(RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(video == nil).onHover { hover.on = $0 }
        .accessibilityLabel(video.map { "Watch \($0.title)" } ?? "Videos play here")
    }
}

struct TubeView: View {
    @ObservedObject var model: Model
    @ObservedObject var player: Player
    @FocusState private var typing: Bool

    var body: some View {
        let z = model.zoom
        GeometryReader { all in
        VStack(alignment: .leading, spacing: 0) {
            if player.video == nil && player.problem.isEmpty && all.size.height >= 480 * z {  // shows where videos play; a short window keeps its room for the list
                Cover(video: player.videos.first { !$0.isList }, z: z) { player.play($0) }
                    .aspectRatio(16 / 9, contentMode: .fit).frame(maxWidth: .infinity)
                    .padding(EdgeInsets(top: 4 * z, leading: 10 * z, bottom: 4 * z, trailing: 10 * z))
                    .layoutPriority(1)
            }
            if player.video != nil && !player.big {
                Stage(player: player, big: false).aspectRatio(16 / 9, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .padding(EdgeInsets(top: 4 * z, leading: 10 * z, bottom: 4 * z, trailing: 10 * z))
                    .layoutPriority(1)  // the list below scrolls, so it can be short
            }
            search.padding(EdgeInsets(top: 4 * z, leading: 10 * z, bottom: 4 * z, trailing: 10 * z))  // stays while the list scrolls
            list.frame(minHeight: 34 * z)
            controls
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.top, 5 * z)
        .onAppear { model.visitYouTube() }
    }

    private var search: some View {
        let z = model.zoom
        return HStack(spacing: 7 * z) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color(Theme.soft))
            TextField("Search YouTube", text: $player.words).textFieldStyle(.plain).focused($typing).foregroundStyle(Color(Theme.ink))
                .onSubmit { player.searchTube() }
                .onKeyPress(.escape) { model.focusPage(); return .handled }
                .onExitCommand { model.focusPage() }
        }
        .font(.system(size: 13 * z)).padding(.horizontal, 9 * z).frame(height: 30 * z)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color(Theme.sheet)))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color(typing ? Theme.soft : Theme.edge), lineWidth: typing ? 1.5 : 1))
    }

    private var list: some View {
        let z = model.zoom
        return ScrollView {
            HStack(spacing: 2 * z) {
                Chip(name: Player.songs, on: player.heading == Player.songs, z: z) { player.find(["do": "songs"], Player.songs) }
                if player.account {
                    Chip(name: Player.liked, on: player.heading == Player.liked, z: z) { player.find(["do": "liked"], Player.liked) }
                    Chip(name: Player.lists, on: player.heading == Player.lists, z: z) { player.find(["do": "lists"], Player.lists) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10 * z)
            HStack(spacing: 6 * z) {
                Button { model.suggest() } label: {
                    HStack(spacing: 5 * z) { Image(systemName: "sparkles"); Text(Player.note) }
                        .font(.system(size: 12 * z, weight: player.heading == Player.note ? .semibold : .medium))
                        .foregroundStyle(Color(player.heading == Player.note ? Theme.ink : Theme.soft))
                        .padding(.horizontal, 8 * z).frame(height: 24 * z)
                        .background(RoundedRectangle(cornerRadius: 7 * z).fill(player.heading == Player.note ? Color(Theme.hover) : .clear)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Find videos about the note on the page")
                Spacer(minLength: 0)
                Toggle("Auto", isOn: $model.autoSuggest).toggleStyle(.switch).controlSize(.mini).tint(Color(Theme.good))
                    .font(.system(size: 12 * z, weight: .medium)).foregroundStyle(Color(Theme.soft))
                    .help("Suggest videos by itself when you open or write a note. Google reads the note, never logins or /private notes.")
            }
            .padding(EdgeInsets(top: 0, leading: 10 * z, bottom: 2 * z, trailing: 16 * z))
            LazyVStack(alignment: .leading, spacing: 2 * z) {
                if player.looking {
                    VStack(spacing: 8 * z) {
                        ProgressView().controlSize(.small)
                        if player.heading == Player.note { Text("Reading your note…").font(.system(size: 12 * z)).foregroundStyle(Color(Theme.soft)) }
                    }
                    .frame(maxWidth: .infinity).padding(16 * z)
                } else if player.needsGoogle {
                    Button("Sign in with Google") { model.signIn("start") }.buttonStyle(Push(kind: .main, z: z)).padding(.top, 8 * z)
                } else if player.videos.isEmpty && !player.heading.isEmpty && player.problem.isEmpty {
                    Text("Nothing found.").font(.system(size: 12.5 * z)).foregroundStyle(Color(Theme.soft)).padding(8 * z)
                }
                ForEach(player.videos) { video in
                    let on = player.video == video
                    Row(z: z, picked: on, lit: false) { player.play(video) } content: { z in
                        HStack(spacing: 9 * z) {
                            if !video.isList {
                                Thumb(id: video.id).frame(width: 80 * z, height: 45 * z)
                                    .overlay { Image(systemName: on && player.playing ? "pause.fill" : "play.fill").font(.system(size: 9 * z))
                                        .foregroundStyle(.white).padding(6 * z).background(Circle().fill(.black.opacity(0.55))) }
                                    .overlay(alignment: .bottomTrailing) {
                                        Text(video.length).font(.system(size: 9 * z, weight: .semibold)).foregroundStyle(.white)
                                            .padding(.horizontal, 3 * z).background(RoundedRectangle(cornerRadius: 3).fill(.black.opacity(0.75))).padding(2 * z)
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 6 * z))
                            }
                            VStack(alignment: .leading, spacing: 2 * z) {
                                Text(video.title).font(.system(size: 12.5 * z, weight: on ? .semibold : .medium)).lineLimit(2).multilineTextAlignment(.leading)
                                if !video.by.isEmpty {
                                    Text(video.by).font(.system(size: 11 * z))
                                        .foregroundStyle(Color(Theme.soft)).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 0)
                            if video.isList {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10.5 * z)).foregroundStyle(Color(Theme.soft))
                            }
                        }
                    }
                }
            }
            .padding(EdgeInsets(top: 2 * z, leading: 10 * z, bottom: 10 * z, trailing: 10 * z))
        }
        .frame(maxHeight: .infinity)
    }

    private var controls: some View {
        let z = model.zoom
        return VStack(alignment: .leading, spacing: 5 * z) {
            HStack(spacing: 6 * z) {
                Text(!player.problem.isEmpty ? player.problem : player.name.isEmpty ? "Nothing playing" : player.name)
                    .font(.system(size: 12 * z, weight: .medium)).lineLimit(player.problem.isEmpty ? 1 : 2)
                    .foregroundStyle(Color(!player.problem.isEmpty ? Theme.secret : player.name.isEmpty ? Theme.soft : Theme.ink))
                Spacer(minLength: 0)
                if player.video != nil {
                    Tool(symbol: player.big ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", name: player.big ? "Small video" : "Big video", z: z) { model.watch(!player.big) }
                }
            }
            HStack(spacing: 4 * z) {
                if player.video != nil { Tool(symbol: "backward.fill", name: "Last song", z: z) { player.step(-1) } }
                Tool(symbol: player.playing ? "pause.fill" : "play.fill", name: player.playing ? "Pause" : "Play", z: z) { player.toggle() }
                    .disabled(player.name.isEmpty).opacity(player.name.isEmpty ? 0.4 : 1)
                if player.video != nil { Tool(symbol: "forward.fill", name: "Next song", z: z) { player.step(1) } }
                Image(systemName: "speaker.wave.2").font(.system(size: 11 * z)).foregroundStyle(Color(Theme.soft)).padding(.leading, 6 * z)
                Slider(value: $player.volume, in: 0...1).controlSize(.mini).tint(Color(Theme.soft)).accessibilityLabel("Volume")
            }
        }
        .padding(EdgeInsets(top: 9 * z, leading: 18 * z, bottom: 10 * z, trailing: 16 * z))
        .overlay(alignment: .top) { Color(Theme.edge).frame(height: 1) }
    }}
