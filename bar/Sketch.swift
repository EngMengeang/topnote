// The page where you draw a pipeline: move the boxes, pull arrows between them, bend the arrows.
import CryptoKit
import SwiftUI

// Where you put the boxes. The note itself stays plain text. This is saved apart, for each note, under codes made from
// the names, so no words of a note are in it. Boxes are in the order of their names. pipeline.py has the same rules.
struct Layout: Equatable {
    struct Loose: Equatable { var box: Int, out: Bool, at: CGPoint }  // an arrow with one end on a box, and the other end free
    var spots: [CGPoint], bends: [Pipeline.Link: CGPoint], names: [String] = [], loose: [Loose] = []
    static var saved: [String: Layout] = [:]
    static var note: () -> String = { "" }  // the note on the page; nothing for the rough one

    private static func hash(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined() }
    static func order(_ p: Pipeline) -> [Int] { p.names.indices.sorted { p.names[$0].utf8.lexicographicallyPrecedes(p.names[$1].utf8) } }
    static func key(_ p: Pipeline) -> String { hash(order(p).map { p.names[$0] }.joined(separator: "\n")) + "-" + note() }
    static func code(_ name: String) -> String { String(hash(name).prefix(8)) }

    // The one saved for exactly these boxes, or for almost these: you or the AI may have renamed one.
    static func of(_ p: Pipeline) -> Layout? {
        guard !p.names.isEmpty else { return nil }
        let key = key(p), order = order(p)
        if let found = saved[key] ?? saved[String(key.prefix(64))] {
            guard found.spots.count == p.names.count else { return nil }
            return found.fitted(p, order.enumerated().map { ($0.element, $0.offset) })
        }
        let codes = p.names.map(code), tag = key.dropFirst(64)
        var best: (key: String, pairs: [(Int, Int)])?
        for (other, one) in saved where other.dropFirst(64) == tag && one.names.count == one.spots.count && !one.spots.isEmpty {
            let pairs = codes.enumerated().compactMap { i, code in one.names.firstIndex(of: code).map { (i, $0) } }
            guard pairs.count * 2 >= max(codes.count, one.spots.count), Set(pairs.map(\.1)).count == pairs.count else { continue }
            if best == nil || pairs.count > best!.pairs.count || (pairs.count == best!.pairs.count && other < best!.key) { best = (other, pairs) }
        }
        return best.flatMap { saved[$0.key]!.fitted(p, $0.pairs) }
    }

    // pairs: a box now, and the same box then. New boxes get a free place beside the box before them.
    func fitted(_ p: Pipeline, _ pairs: [(Int, Int)]) -> Layout? {
        let box = Plan.box(p, z: 1)
        var known: [Int: CGPoint] = [:], mine = Layout(spots: [], bends: [:])
        let now = Dictionary(uniqueKeysWithValues: pairs.map { ($0.1, $0.0) })
        for (i, at) in pairs { known[i] = spots[at] }
        for i in p.names.indices where known[i] == nil {
            var near = CGPoint(x: known.values.map(\.x).min() ?? 0, y: (known.values.map(\.y).max() ?? 0) + box.height + 32)
            if let a = p.links.first(where: { $0.to == i && known[$0.from] != nil }) { near = CGPoint(x: known[a.from]!.x + box.width + 42, y: known[a.from]!.y) }
            else if let b = p.links.first(where: { $0.from == i && known[$0.to] != nil }) { near = CGPoint(x: known[b.to]!.x - box.width - 42, y: known[b.to]!.y) }
            known[i] = Layout.free(near, Array(known.values), box)
        }
        mine.spots = p.names.indices.map { known[$0]! }
        for (link, bend) in bends { if let a = now[link.from], let b = now[link.to] { mine.bends[.init(from: a, to: b)] = bend } }
        mine.loose = loose.compactMap { l in now[l.box].map { Loose(box: $0, out: l.out, at: l.at) } }
        guard let wider = Layout.spread(mine.spots, box) else { return nil }
        mine.widen(wider)
        return mine
    }

    mutating func widen(_ f: CGFloat) {
        if f == 1 { return }
        spots = spots.map { CGPoint(x: $0.x * f, y: $0.y * f) }
        bends = bends.mapValues { CGPoint(x: $0.x * f, y: $0.y * f) }
        loose = loose.map { Loose(box: $0.box, out: $0.out, at: CGPoint(x: $0.at.x * f, y: $0.at.y * f)) }
    }
    // How much wider everything must be so that no box covers another. Nothing if two are in the same place.
    static func spread(_ spots: [CGPoint], _ box: CGSize) -> CGFloat? {
        var f: CGFloat = 1
        for _ in 0..<60 {
            if !spots.indices.contains(where: { i in spots[..<i].contains { abs($0.x - spots[i].x) * f < box.width && abs($0.y - spots[i].y) * f < box.height } }) { return f }
            f *= 1.06
        }
        return nil
    }
    // The nearest place that covers no other box.
    static func free(_ near: CGPoint, _ others: [CGPoint], _ box: CGSize) -> CGPoint {
        func open(_ p: CGPoint) -> Bool { !others.contains { abs($0.x - p.x) < box.width + 10 && abs($0.y - p.y) < box.height + 10 } }
        if open(near) { return near }
        for ring in 1..<400 {
            for turn in 0..<24 {
                let a = CGFloat(turn) * .pi / 12 + .pi / 2, p = CGPoint(x: near.x + cos(a) * CGFloat(ring) * 10, y: near.y + sin(a) * CGFloat(ring) * 10)
                if open(p) { return p }
            }
        }
        return near
    }

    init(spots: [CGPoint], bends: [Pipeline.Link: CGPoint], loose: [Loose] = []) { self.spots = spots; self.bends = bends; self.loose = loose }
    init?(json: Any) {
        guard let json = json as? [String: Any], let boxes = json["boxes"] as? [[Double]], boxes.allSatisfy({ $0.count == 2 }) else { return nil }
        spots = boxes.map { CGPoint(x: $0[0], y: $0[1]) }
        names = json["names"] as? [String] ?? []
        bends = [:]
        for b in json["bends"] as? [[Double]] ?? [] where b.count == 4 && b[0] >= 0 && b[1] >= 0 && max(b[0], b[1]) < Double(boxes.count) { bends[.init(from: Int(b[0]), to: Int(b[1]))] = CGPoint(x: b[2], y: b[3]) }
        for l in json["loose"] as? [[Double]] ?? [] where l.count == 4 && l[0] >= 0 && l[0] < Double(boxes.count) { loose.append(Loose(box: Int(l[0]), out: l[1] == 1, at: CGPoint(x: l[2], y: l[3]))) }
    }
    static let neat: [String: Any] = ["boxes": [[Double]](), "bends": [[Double]](), "names": [String]()]  // you chose neat rows
    func json(_ p: Pipeline) -> [String: Any] {
        let order = Layout.order(p)
        func round(_ n: CGFloat) -> Double { (Double(n) * 10).rounded() / 10 }
        var all: [String: Any] = ["boxes": order.map { [round(spots[$0].x), round(spots[$0].y)] }, "names": order.map { Layout.code(p.names[$0]) },
                "bends": bends.compactMap { link, b in p.links.contains(link) ? [Double(order.firstIndex(of: link.from)!), Double(order.firstIndex(of: link.to)!), round(b.x), round(b.y)] : nil }]
        if !loose.isEmpty { all["loose"] = loose.map { [Double(order.firstIndex(of: $0.box)!), $0.out ? 1 : 0, round($0.at.x), round($0.at.y)] } }
        return all
    }
}

// One arrow between two boxes, wherever they are. pdf.py has the same rules.
struct Wire {
    var path: CGPath, tip: CGPath, start: CGPoint, middle: CGPoint, end: CGPoint

    init(_ a: CGPoint, _ b: CGPoint, box: CGSize, bend: CGPoint?, z: CGFloat = 1, tail: CGSize? = nil, head front: CGSize? = nil) {
        let tail = tail ?? box, front = front ?? box
        let half = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), through = bend.map { CGPoint(x: half.x + $0.x, y: half.y + $0.y) }
        func side(_ c: CGPoint, _ other: CGPoint, _ box: CGSize) -> CGPoint {
            let to = through ?? other, dx = to.x - c.x, dy = to.y - c.y
            return abs(dx) / box.width >= abs(dy) / box.height ? CGPoint(x: dx < 0 ? -1 : 1, y: 0) : CGPoint(x: 0, y: dy < 0 ? -1 : 1)
        }
        func edge(_ c: CGPoint, _ n: CGPoint, _ box: CGSize, _ far: CGFloat = 0) -> CGPoint { CGPoint(x: c.x + n.x * (box.width / 2 + far), y: c.y + n.y * (box.height / 2 + far)) }
        let n = side(a, b, tail), m = side(b, a, front), long = 7.5 * z
        start = edge(a, n, tail); end = edge(b, m, front)
        let e = edge(b, m, front, long)
        let dx = e.x - start.x, dy = e.y - start.y  // half the way out, half the way in
        let k = max(12 * z, abs(dx * n.x + dy * n.y) / 2), l = max(12 * z, abs(dx * m.x + dy * m.y) / 2)
        var c1 = CGPoint(x: start.x + n.x * k, y: start.y + n.y * k), c2 = CGPoint(x: e.x + m.x * l, y: e.y + m.y * l)
        middle = CGPoint(x: (start.x + 3 * c1.x + 3 * c2.x + e.x) / 8, y: (start.y + 3 * c1.y + 3 * c2.y + e.y) / 8)
        if let through {
            let x = (through.x - middle.x) * 4 / 3, y = (through.y - middle.y) * 4 / 3
            c1.x += x; c1.y += y; c2.x += x; c2.y += y
            middle = through
        }
        let far = max(0.01, hypot(end.x - c2.x, end.y - c2.y)), d = CGPoint(x: (end.x - c2.x) / far, y: (end.y - c2.y) / far), w = 5 * z
        let base = CGPoint(x: end.x - d.x * long, y: end.y - d.y * long)
        let line = CGMutablePath()
        line.move(to: start); line.addCurve(to: base, control1: c1, control2: c2)
        path = line
        let head = CGMutablePath()
        head.move(to: end); head.addLine(to: CGPoint(x: base.x - d.y * w, y: base.y + d.x * w)); head.addLine(to: CGPoint(x: base.x + d.y * w, y: base.y - d.x * w)); head.closeSubpath()
        tip = head
    }

    static func loose(_ l: Layout.Loose, _ spots: [CGPoint], _ box: CGSize) -> Wire {
        let point = CGSize(width: 0.1, height: 0.1)
        return l.out ? Wire(spots[l.box], l.at, box: box, bend: nil, head: point) : Wire(l.at, spots[l.box], box: box, bend: nil, tail: point)
    }

    // Two arrows between the same boxes: one is straight, the one that goes back runs around it.
    static func bend(_ link: Pipeline.Link, _ p: Pipeline, _ spots: [CGPoint], _ bends: [Pipeline.Link: CGPoint], _ box: CGSize) -> CGPoint? {
        if let mine = bends[link] { return mine }
        let other = Pipeline.Link(from: link.to, to: link.from)
        guard link.from > link.to, p.links.contains(other), bends[other] == nil else { return nil }
        let a = spots[link.from], b = spots[link.to], long = max(1, hypot(b.x - a.x, b.y - a.y)), x = -(b.y - a.y) / long, y = (b.x - a.x) / long
        let far = abs(x) * box.width / 2 + abs(y) * box.height / 2 + 24
        return CGPoint(x: x * far, y: y * far)
    }
}

extension Plan {
    // The way you arranged it, or else the automatic way.
    static func of(_ p: Pipeline, width: CGFloat, z: CGFloat) -> Plan {
        guard let mine = Layout.of(p) else { return best(p, width: width, z: z) }
        var plan = Plan()
        let box = Plan.box(p, z: 1)
        var wires = p.links.map { Wire(mine.spots[$0.from], mine.spots[$0.to], box: box, bend: Wire.bend($0, p, mine.spots, mine.bends, box)) } + mine.loose.map { Wire.loose($0, mine.spots, box) }
        var all = CGRect.null
        for s in mine.spots { all = all.union(CGRect(x: s.x - box.width / 2, y: s.y - box.height / 2, width: box.width, height: box.height)) }
        for w in wires { all = all.union(w.path.boundingBoxOfPath).union(w.tip.boundingBoxOfPath) }
        all = all.insetBy(dx: -3, dy: -3)
        var move = CGAffineTransform(scaleX: z, y: z).translatedBy(x: -all.minX, y: -all.minY)
        plan.boxes = mine.spots.map { CGRect(x: $0.x - box.width / 2, y: $0.y - box.height / 2, width: box.width, height: box.height).applying(move) }
        plan.arrows = wires.map { ($0.path.copy(using: &move)!, $0.tip.copy(using: &move)!, $0.middle.applying(move)) }
        plan.size = CGSize(width: all.width * z, height: all.height * z)
        wires = []
        return plan
    }
}

#if UITEST
weak var lastBoard: Board?  // so tests can click on boxes
var boardAt: CGPoint { lastBoard.flatMap { b in b.window.map { let p = b.convert(NSPoint(x: 0, y: SketchView.bar * b.rootView.model.zoom), to: nil); return CGPoint(x: p.x, y: $0.frame.height - p.y) } } ?? .zero }
#endif

// It lies in the page and gets the clicks there.
final class Board: NSHostingView<SketchView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if (window?.firstResponder as? NSView)?.isDescendant(of: self) != true { window?.makeFirstResponder(nil) }  // the keys are for the drawing now
        super.mouseDown(with: event)
    }
}

// The drawing you are working on.
final class Sketch: ObservableObject {
    enum Side: CaseIterable {
        case right, bottom, left, top
        var way: CGPoint { switch self { case .right: CGPoint(x: 1, y: 0); case .left: CGPoint(x: -1, y: 0); case .top: CGPoint(x: 0, y: -1); case .bottom: CGPoint(x: 0, y: 1) } }
    }
    enum Hit: Equatable { case dot(Int, Side), cut(Int), start(Int), bend(Int), end(Int), box(Int), arrow(Int), nothing }
    private struct Moment: Equatable { var pipeline: Pipeline, spots: [CGPoint], bends: [Pipeline.Link: CGPoint], loose: [Layout.Loose] = [], free: Bool }
    // An arrow on its way: one end stays on a box, the other follows the mouse.
    struct Pull {
        var arrow: Int?
        var box: Int
        var out: Bool
        var at: CGPoint
        var follows = false
        var began = CGPoint.zero
    }

    @Published private var now = Moment(pipeline: Pipeline(), spots: [], bends: [:], free: false) { didSet { if now.pipeline.names != oldValue.pipeline.names { box = Plan.box(pipeline, z: 1) } } }
    @Published private var past: [Moment] = [] { didSet { news = ""; changed() } }
    @Published private var next: [Moment] = []  // what you took back
    private(set) var box = CGSize(width: 70, height: 34)
    var changed: () -> Void = {}
    @Published var picked: Int?       // a box
    @Published var arrow: Int?        // or an arrow
    @Published var near: Int?         // the box under the mouse
    @Published var nearArrow: Int?    // or the arrow under it
    @Published var naming: Int?
    @Published var name = ""
    @Published var pull: Pull?
    @Published var target: Int?
    @Published var lines: (x: CGFloat?, y: CGFloat?) = (nil, nil)  // this box stands in line with another
    @Published private(set) var scale: CGFloat = 1
    @Published private(set) var shift = CGPoint.zero
    let old: String  // the lines it came from
    var written: String, place: Int  // its lines on the page now, and where they are
    var saved: String?  // the code its places are saved under
    private(set) var area = CGSize(width: 900, height: 360), z: CGFloat = 1
    private var down = false, held: (hit: Hit, moment: Moment, grab: CGPoint, moved: Bool)?

    @Published var asks = false        // the line for the AI is open
    @Published var want = ""
    @Published var thinking: UUID?     // the AI is working on it
    @Published var news = ""           // what the AI did, or why not

    // What the AI made of it, as one step you can undo. Boxes with the same name stay where you put them.
    func take(_ text: String) {
        let new = Pipeline(text), was = layout, old = pipeline
        guard !new.names.isEmpty else { return }
        let same = new.names.indices.compactMap { i in old.names.firstIndex(of: new.names[i]).map { (i, $0) } }
        let mine = free && same.count * 2 >= max(new.names.count, old.names.count) ? was.fitted(new, same) : nil
        use(text, mine)
    }

    var pipeline: Pipeline { now.pipeline }
    var spots: [CGPoint] { now.spots }
    var bends: [Pipeline.Link: CGPoint] { now.bends }
    var free: Bool { now.free }  // you arranged it yourself
    var layout: Layout { Layout(spots: spots, bends: bends, loose: loose) }
    var loose: [Layout.Loose] { now.loose }
    var arrows: Range<Int> { 0..<pipeline.links.count + loose.count }  // the loose ones come last
    func loose(_ k: Int) -> Layout.Loose? { k >= pipeline.links.count && k < arrows.count ? loose[k - pipeline.links.count] : nil }
    var busy: Bool { held != nil || pull != nil }
    var fresh: Bool { old.isEmpty && past.isEmpty && pipeline.names == ["Step 1"] }  // nothing drawn yet
    var around = (above: "", below: "")  // what a new one brought along, to take away if you draw nothing
    var opened: (box: Int, when: Date)?  // the box your click opened it with
    func startOpened() -> Bool {  // a double click on a box in the note renames it
        guard let one = opened, Date().timeIntervalSince(one.when) < 1, spots.indices.contains(one.box) else { return false }
        opened = nil; held = nil; lines = (nil, nil)
        start(one.box)
        return true
    }

    init(_ old: String, place: Int) {
        self.old = old
        self.written = old
        self.place = place
        now.pipeline = Pipeline(old)
        if let mine = Layout.of(pipeline) { now.spots = mine.spots; now.bends = mine.bends; now.loose = mine.loose; now.free = true }
        if pipeline.names.isEmpty { start(now.pipeline.add(after: nil)) }
        box = Plan.box(pipeline, z: 1)
        if !free { arrange() }
        fit()
    }

    // MARK: places

    func at(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * scale + shift.x, y: p.y * scale + shift.y) }  // on the screen
    func back(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - shift.x) / scale, y: (p.y - shift.y) / scale) }
    func frame(_ i: Int) -> CGRect { CGRect(x: spots[i].x - box.width / 2, y: spots[i].y - box.height / 2, width: box.width, height: box.height) }
    var pullWire: Wire? {  // just as it will be when you let go
        guard let pull, spots.indices.contains(pull.box) else { return nil }
        guard let target, spots.indices.contains(target) else { return .loose(.init(box: pull.box, out: pull.out, at: pull.at), spots, box) }
        return Wire(spots[pull.out ? pull.box : target], spots[pull.out ? target : pull.box], box: box, bend: nil)
    }
    func wire(_ k: Int) -> Wire {
        if let l = loose(k) { return .loose(l, spots, box) }
        let link = pipeline.links[k]
        return Wire(spots[link.from], spots[link.to], box: box, bend: Wire.bend(link, pipeline, spots, bends, box))
    }
    func dot(_ i: Int, _ side: Side) -> CGPoint {
        let far = 17 / scale * z
        return CGPoint(x: spots[i].x + side.way.x * (box.width / 2 + far), y: spots[i].y + side.way.y * (box.height / 2 + far))
    }

    // Where a box shows its +: on the sides without an arrow, so an arrow is never under it.
    func sides(_ i: Int) -> [Side] {
        var taken: [CGPoint] = []
        for (k, link) in pipeline.links.enumerated() where link.from == i || link.to == i { let w = wire(k); taken.append(link.from == i ? w.start : w.end) }
        for (n, l) in loose.enumerated() where l.box == i { let w = wire(pipeline.links.count + n); taken.append(l.out ? w.start : w.end) }
        let open = Side.allCases.filter { side in
            let edge = CGPoint(x: spots[i].x + side.way.x * box.width / 2, y: spots[i].y + side.way.y * box.height / 2)
            return !taken.contains { hypot($0.x - edge.x, $0.y - edge.y) < 2 }
        }
        return open.isEmpty ? Side.allCases : open
    }

    // The x of an arrow: beside its middle, not on a box.
    func cross(_ k: Int) -> CGPoint {
        let w = wire(k), x = w.end.x - w.start.x, y = w.end.y - w.start.y, long = max(1, hypot(x, y)), far = 21 / scale * z
        var n = CGPoint(x: y / long, y: -x / long)
        if n.y > 0.2 || (abs(n.y) <= 0.2 && n.x < 0) { n = CGPoint(x: -n.x, y: -n.y) }  // above it, or to the right
        let one = CGPoint(x: w.middle.x + n.x * far, y: w.middle.y + n.y * far), other = CGPoint(x: w.middle.x - n.x * far, y: w.middle.y - n.y * far)
        func covered(_ p: CGPoint) -> Bool { spots.indices.contains { frame($0).insetBy(dx: -6, dy: -6).contains(p) } }
        return covered(one) && !covered(other) ? other : one
    }
    var crossed: [Int] { Set([nearArrow, arrow].compactMap { $0 }).filter { arrows.contains($0) }.sorted() }  // arrows that show their x

    func resize(_ area: CGSize, _ z: CGFloat) {
        guard area != self.area || z != self.z else { return }
        self.area = area; self.z = z
        if !free { arrange() }
        fit()
    }

    // Everything in the middle and in view.
    func fit() {
        var all = CGRect.null
        for i in spots.indices { all = all.union(frame(i)) }
        for k in arrows { all = all.union(wire(k).path.boundingBoxOfPath) }
        guard !all.isNull else { return }
        let edge = 34 * z
        scale = max(0.2, min(z, (area.width - edge * 2) / all.width, (area.height - edge * 2) / all.height))
        shift = CGPoint(x: area.width / 2 - all.midX * scale, y: area.height / 2 - all.midY * scale - (fresh ? min(52 * z, area.height / 2 - 34 * z) : 0))  // room below for the ways to start
    }
    private func look() { if free { keepInView() } else { fit() } }
    private func keepInView() {
        let view = CGRect(origin: .zero, size: area).insetBy(dx: 6, dy: 6)
        if spots.indices.contains(where: { let f = frame($0); return !view.contains(at(f.origin)) || !view.contains(at(CGPoint(x: f.maxX, y: f.maxY))) }) { fit() }
    }

    private func arrange() {
        let plan = Plan.best(pipeline, width: (area.width - 60) / z, z: 1)
        down = plan.boxes.count > 1 && plan.size.height > plan.size.width
        now.spots = plan.boxes.map { CGPoint(x: $0.midX, y: $0.midY) }
        now.bends = [:]
        for (link, arrow) in zip(pipeline.links, plan.arrows) {  // long arrows and loops go around the boxes
            let a = spots[link.from], b = spots[link.to], plain = Wire(a, b, box: box, bend: nil)
            if hypot(plain.middle.x - arrow.middle.x, plain.middle.y - arrow.middle.y) > 10 { now.bends[link] = CGPoint(x: arrow.middle.x - (a.x + b.x) / 2, y: arrow.middle.y - (a.y + b.y) / 2) }
        }
    }

    // MARK: changes

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !next.isEmpty }
    func undo() { step(&past, &next) }
    func redo() { step(&next, &past) }
    private func step(_ from: inout [Moment], _ to: inout [Moment]) {
        guard let new = from.popLast() else { return }
        to.append(now)
        naming = nil; picked = nil; arrow = nil; near = nil; nearArrow = nil; pull = nil; held = nil
        now = new
        look()
    }
    private func remember(_ before: Moment) {
        guard now != before else { return }
        next = []
        past.append(before)
    }
    // stay: what you do with the mouse never moves the other boxes. Only names and Tab keep neat rows neat.
    private func change(stay: Bool = false, _ work: () -> Void) {
        stopPull()
        let before = now
        if stay { now.free = true }
        work()
        if !free { rows() } else if let f = Layout.spread(spots, box) {
            if f != 1 { var all = layout; all.widen(f); now.spots = all.spots; now.bends = all.bends; now.loose = all.loose }
        } else { rows() }
        remember(before)
        look()
    }
    private func rows() {  // neat rows; loose arrows go with their box
        let was = spots
        now.free = false
        arrange()
        if loose.isEmpty { return }
        now.loose = loose.map { l in
            guard was.indices.contains(l.box) else { return l }
            return .init(box: l.box, out: l.out, at: CGPoint(x: l.at.x + spots[l.box].x - was[l.box].x, y: l.at.y + spots[l.box].y - was[l.box].y))
        }
        now.free = true
    }

    func start(_ box: Int) {
        endName(); stopPull()
        picked = box; arrow = nil
        name = pipeline.names[box]
        naming = box
    }
    func endName(keep: Bool = true) {
        guard let box = naming else { return }
        naming = nil
        guard keep, box < pipeline.names.count else { return }
        let steps = Pipeline.steps(name.components(separatedBy: .newlines).joined(separator: " -> "))
        if steps.count > 1 {  // you typed or pasted "Extract -> Clean -> Load" as a name
            return change {
                now.pipeline.names[box] = pipeline.clean(steps[0], for: box)
                var last = box
                for step in steps.dropFirst().map({ pipeline.clean($0, for: nil) }) where !step.isEmpty {
                    let new = now.pipeline.add(after: last)
                    now.pipeline.names[new] = step
                    if free { now.spots.append(room(last, .right)) }
                    last = new
                }
            }
        }
        let new = pipeline.clean(name, for: box)
        if !new.isEmpty && new != pipeline.names[box] { change { now.pipeline.names[box] = new } }
    }

    // One of the ready starts.
    func use(_ text: String, _ mine: Layout? = nil) {
        naming = nil; picked = nil
        change {
            now.pipeline = Pipeline(text); now.free = false; now.loose = []
            if let mine, mine.spots.count == pipeline.names.count { now.spots = mine.spots; now.bends = mine.bends; now.loose = mine.loose; now.free = true }
        }
        fit()
    }

    // The Add button: a box on its own, or one in the middle of the picked arrow.
    func add() {
        guard let k = arrow, pipeline.links.indices.contains(k) else { return add(after: nil) }
        endName()
        let link = pipeline.links[k], middle = wire(k).middle
        var new = 0
        change {
            new = now.pipeline.add(after: nil)
            now.bends[link] = nil
            now.pipeline.links[k] = .init(from: link.from, to: new)
            now.pipeline.link(new, link.to)
            if free { now.spots.append(Layout.free(middle, spots, box)) }
        }
        start(new)
    }

    func nudge(_ x: CGFloat, _ y: CGFloat) {
        guard let i = picked else { return }
        let before = now, to = CGPoint(x: spots[i].x + x, y: spots[i].y + y)
        now.free = true
        now.spots[i] = to
        if Layout.spread(spots, box) != 1 { now = before; return }
        remember(before)
        keepInView()
    }
    func straighten(_ k: Int) {
        guard pipeline.links.indices.contains(k) else { return }
        let link = pipeline.links[k]
        change(stay: true) { now.bends[link] = nil }
    }

    // A new box after this one (Tab), or on its own.
    func add(after from: Int?) {
        endName()
        var new = 0
        change(stay: from == nil) {
            new = now.pipeline.add(after: from)
            if free { now.spots.append(room(from, .right)) }
        }
        start(new)
    }
    private func room(_ from: Int?, _ side: Side) -> CGPoint {
        let w = box.width + 42, h = box.height + (from == nil ? 44 : 18)  // room for an arrow
        let base = from.map { spots[$0] } ?? CGPoint(x: spots.map(\.x).min() ?? 0, y: (spots.map(\.y).max() ?? 0) + h - side.way.y * h), way = from == nil ? .zero : side.way
        let first = CGPoint(x: base.x + way.x * w, y: base.y + way.y * (h + 14))
        for step in 0..<40 {  // beside the others, never on top
            let n = CGFloat((step + 1) / 2) * (step % 2 == 0 ? -1 : 1)
            let at = way.y == 0 ? CGPoint(x: first.x, y: first.y + n * h) : CGPoint(x: first.x + n * (box.width + 18), y: first.y)
            if !spots.contains(where: { abs($0.x - at.x) < box.width + 8 && abs($0.y - at.y) < box.height + 8 }) { return at }
        }
        return Layout.free(first, spots, box)
    }
    func cut(_ k: Int) {
        endName(); arrow = nil; nearArrow = nil
        guard arrows.contains(k) else { return }
        change(stay: true) {
            if loose(k) != nil { now.loose.remove(at: k - pipeline.links.count) } else { now.bends[pipeline.links[k]] = nil; now.pipeline.links.remove(at: k) }
        }
    }
    func remove(_ box: Int) {
        guard pipeline.names.count > 1 else { return news = "This is the last box. The red x deletes the whole drawing." }
        naming = nil; picked = nil; arrow = nil; near = nil; nearArrow = nil
        change(stay: true) {
            func new(_ i: Int) -> Int { i > box ? i - 1 : i }
            now.bends = Dictionary(uniqueKeysWithValues: bends.filter { $0.key.from != box && $0.key.to != box }.map { (.init(from: new($0.key.from), to: new($0.key.to)), $0.value) })
            now.loose = loose.filter { $0.box != box }.map { .init(box: new($0.box), out: $0.out, at: $0.at) }
            now.spots.remove(at: box)
            now.pipeline.remove(box)
        }
    }
    func removePicked() { if pull != nil { stopPull() } else if let arrow { cut(arrow) } else if let picked { remove(picked) } }
    func tidy() {
        endName()
        change { now.free = false }
        fit()
    }

    // MARK: pulling an arrow

    func stopPull() { pull = nil; target = nil }
    private func follow(_ screen: CGPoint) {
        guard let pull else { return }
        let p = back(CGPoint(x: min(max(screen.x, 4), area.width - 4), y: min(max(screen.y, 4), area.height - 4)))
        self.pull!.at = p
        func far(_ i: Int) -> CGFloat { hypot(spots[i].x - p.x, spots[i].y - p.y) }
        target = spots.indices.filter { $0 != pull.box && frame($0).insetBy(dx: -14, dy: -14).contains(p) }.min { far($0) < far($1) }
    }
    // On a box it connects. On an empty place it stays there. It never makes a box.
    private func letGo() {
        guard let done = pull else { return }
        let goal = target, count = pipeline.links.count
        stopPull()
        picked = nil; arrow = nil; near = goal; nearArrow = nil  // the mouse is on that box now
        if let goal {
            let new = done.out ? Pipeline.Link(from: done.box, to: goal) : Pipeline.Link(from: goal, to: done.box)
            if let k = done.arrow, k < count {
                guard !pipeline.links.contains(new) else { return }
                change(stay: true) { now.bends[pipeline.links[k]] = nil; now.pipeline.links[k] = new }
            } else {
                change(stay: true) {
                    if let k = done.arrow { now.loose.remove(at: k - count) }
                    now.pipeline.link(new.from, new.to)
                }
            }
            return
        }
        if frame(done.box).insetBy(dx: -4, dy: -4).contains(done.at) { return }  // back to where it came from: no arrow
        let end = Layout.Loose(box: done.box, out: done.out, at: done.at)
        change(stay: true) {
            if let k = done.arrow, k >= count { now.loose[k - count] = end; return }
            if let k = done.arrow { now.bends[pipeline.links[k]] = nil; now.pipeline.links.remove(at: k) }
            now.loose.append(end)
        }
    }

    // MARK: the mouse

    func hit(_ screen: CGPoint) -> Hit {
        func close(_ p: CGPoint, _ far: CGFloat) -> Bool { let q = at(p); return hypot(q.x - screen.x, q.y - screen.y) <= far * z }
        for k in crossed where close(cross(k), 13) { return .cut(k) }
        for k in arrows { if let l = loose(k), close(l.at, 12) { return l.out ? .end(k) : .start(k) } }  // its free end
        if let arrow, pipeline.links.indices.contains(arrow) {
            let w = wire(arrow)
            if close(w.end, 11) { return .end(arrow) }
            if close(w.start, 11) { return .start(arrow) }
            if close(w.middle, 12) { return .bend(arrow) }
        }
        for i in [near, picked].compactMap({ $0 }) where spots.indices.contains(i) && naming != i {
            for side in sides(i) where close(dot(i, side), 14) { return .dot(i, side) }
        }
        let p = back(screen)
        if let i = spots.indices.last(where: { frame($0).contains(p) }) { return .box(i) }
        if let k = arrows.last(where: { wire($0).path.copy(strokingWithWidth: 18 * z / scale, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(p) }) { return .arrow(k) }
        return .nothing
    }

    func hover(_ screen: CGPoint?) {
        guard held == nil else { return }
        if let screen, pull != nil { follow(screen); NSCursor.crosshair.set(); return }
        guard let screen else { near = nil; nearArrow = nil; return }
        let p = back(screen), around = 32 * z / scale
        if spots.indices.contains(where: { frame($0).contains(p) }) { near = spots.indices.last { frame($0).contains(p) } }
        else if let i = near, spots.indices.contains(i), frame(i).insetBy(dx: -around, dy: -around).contains(p) {} else { near = nil }
        let under = hit(screen)
        switch under {
        case .arrow(let k), .cut(let k), .start(let k), .bend(let k), .end(let k): nearArrow = k; near = nil
        case .box, .dot: nearArrow = nil
        case .nothing: if let k = nearArrow, arrows.contains(k) { let c = at(cross(k)); if hypot(c.x - screen.x, c.y - screen.y) > 26 * z { nearArrow = nil } } else { nearArrow = nil }
        }
        switch under {
        case .nothing: NSCursor.arrow.set()
        case .box: NSCursor.openHand.set()
        default: NSCursor.pointingHand.set()
        }
    }

    func drag(from: CGPoint, to screen: CGPoint) {
        if pull?.follows == true { return follow(screen) }
        if held == nil {
            let hit = hit(from), p = back(from)
            var grab = CGPoint.zero
            if case .box(let i) = hit { grab = CGPoint(x: spots[i].x - p.x, y: spots[i].y - p.y) }
            switch hit { case .arrow(let k), .bend(let k): let m = wire(k).middle; grab = CGPoint(x: m.x - p.x, y: m.y - p.y); default: break }
            held = (hit, now, grab, false)
        }
        guard var h = held else { return }
        if !h.moved {
            if hypot(screen.x - from.x, screen.y - from.y) < 4 { return }
            endName()
            h.moment = now  // after the name you were typing
            h.moved = true
            held = h
        }
        let inside = CGPoint(x: min(max(screen.x, 0), area.width), y: min(max(screen.y, 0), area.height)), p = back(inside)
        func take(_ k: Int?, _ box: Int, _ out: Bool) { if pull == nil { pull = Pull(arrow: k, box: box, out: out, at: p) }; picked = nil; arrow = nil; follow(screen) }
        switch h.hit {
        case .box(let i):
            picked = i; arrow = nil; near = nil
            var to = CGPoint(x: p.x + h.grab.x, y: p.y + h.grab.y)
            let others = spots.indices.filter { $0 != i }.map { spots[$0] }, close = 4 / scale
            let x = others.map(\.x).min { abs($0 - to.x) < abs($1 - to.x) }.flatMap { abs($0 - to.x) < close ? $0 : nil }
            let y = others.map(\.y).min { abs($0 - to.y) < abs($1 - to.y) }.flatMap { abs($0 - to.y) < close ? $0 : nil }
            to = CGPoint(x: x ?? to.x, y: y ?? to.y)
            lines = (x, y)
            let size = CGSize(width: box.width * scale / 2 + 6, height: box.height * scale / 2 + 6), s = at(to)  // it stops at the edge, so the view never jumps
            if area.width > size.width * 2 && area.height > size.height * 2 { to = back(CGPoint(x: min(max(s.x, size.width), area.width - size.width), y: min(max(s.y, size.height), area.height - size.height))) }
            now.free = true
            now.spots[i] = to
        case .bend(let k), .arrow(let k):
            if let l = loose(k) { return take(k, l.box, l.out) }
            picked = nil; arrow = k
            let link = pipeline.links[k], a = spots[link.from], b = spots[link.to]
            now.free = true
            now.bends[link] = CGPoint(x: p.x + h.grab.x - (a.x + b.x) / 2, y: p.y + h.grab.y - (a.y + b.y) / 2)
        case .dot(let i, _): take(nil, i, true)
        case .end(let k): take(k, loose(k)?.box ?? pipeline.links[k].from, true)
        case .start(let k): take(k, loose(k)?.box ?? pipeline.links[k].to, false)
        case .nothing, .cut: break
        }
    }

    func drop(from: CGPoint, at screen: CGPoint, clicks: Int) {
        if clicks == 2, startOpened() { return }
        if let pull, pull.follows {  // the click that ends it
            held = nil
            follow(screen)
            if hypot(screen.x - pull.began.x, screen.y - pull.began.y) > 10 * z { letGo() }  // a double click on + is one click
            return
        }
        let h = held ?? (hit(from), now, .zero, false)
        held = nil; lines = (nil, nil)
        guard h.moved else {  // a click
            switch h.hit {
            case .dot(let i, let side):  // an arrow that follows the mouse until the next click
                endName()
                let d = dot(i, side), far = 26 / scale * z
                picked = nil; arrow = nil
                pull = Pull(arrow: nil, box: i, out: true, at: CGPoint(x: d.x + side.way.x * far, y: d.y + side.way.y * far), follows: true, began: screen)
            case .cut(let k): cut(k)
            case .box(let i): if naming == i { break } else if clicks == 2 { start(i) } else { endName(); picked = i; arrow = nil }
            case .arrow(let k): endName(); picked = nil; arrow = k; if clicks == 2 { straighten(k) }
            case .bend(let k), .start(let k), .end(let k): if clicks == 2 { straighten(k) }
            case .nothing: endName(); picked = nil; arrow = nil
            }
            return
        }
        switch h.hit {
        case .box(let i):  // never on top of another box
            guard spots.indices.contains(i), pipeline == h.moment.pipeline else { return }
            now.spots[i] = Layout.free(spots[i], spots.indices.filter { $0 != i }.map { spots[$0] }, CGSize(width: box.width - 8, height: box.height - 8))
            remember(h.moment)
            keepInView()
        case .bend, .arrow:
            if pull != nil { return letGo() }
            remember(h.moment)
            keepInView()
        case .dot, .end, .start: letGo()
        case .nothing, .cut: break
        }
    }
}

struct SketchView: View {
    @ObservedObject var model: Model
    @ObservedObject var sketch: Sketch
    static let bar: CGFloat = 38  // the height of its buttons
    private var color: Color { Color(model.note?.color ?? Theme.good) }

    var body: some View {
        let z = model.zoom, some = sketch.picked != nil || sketch.arrow != nil
        VStack(spacing: 0) {
            HStack(spacing: 3 * z) {
                ViewThatFits(in: .horizontal) {  // only the signs when the page is narrow
                    makers(z).fixedSize()
                    makers(z).labelStyle(.iconOnly).fixedSize()
                }
                Spacer(minLength: 4 * z)
                tool("pencil", "Rename the box (double-click)", sketch.picked != nil) { if let box = sketch.picked { sketch.start(box) } }
                tool("trash", "Delete the box or arrow (Delete)", some) { sketch.removePicked() }
                tool("arrow.uturn.backward", "Undo (⌘Z)", sketch.canUndo) { sketch.undo() }
                tool("arrow.uturn.forward", "Redo (⇧⌘Z)", sketch.canRedo) { sketch.redo() }
                tool("square.grid.2x2", "Tidy up: neat rows", sketch.free) { sketch.tidy() }
                Button("Done") { model.endSketch() }.buttonStyle(Push(kind: .main, z: z)).fixedSize().padding(.leading, 5 * z)
                Button { model.deleteSketch() } label: {
                    Image(systemName: "xmark").font(.system(size: 10.5 * z, weight: .bold)).foregroundStyle(Color(rgb(0xc0362c)))
                        .frame(width: 21 * z, height: 21 * z).background(Circle().fill(Color(Theme.sheet))).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Delete the whole drawing").accessibilityLabel("Delete the whole drawing").padding(.leading, 6 * z)
            }
            .lineLimit(1).padding(.horizontal, 6 * z).frame(height: SketchView.bar * z)
            GeometryReader { all in
                board(z).frame(width: all.size.width, height: all.size.height)
                    .allowsHitTesting(sketch.thinking == nil).opacity(sketch.thinking == nil ? 1 : 0.45)
                    .overlay(alignment: .bottom) {
                        if !sketch.fresh && (sketch.asks || sketch.thinking != nil) { AskAI(model: model, sketch: sketch).padding(8 * z) }
                        if sketch.fresh {
                            VStack(spacing: 8 * z) {
                                AskAI(model: model, sketch: sketch)
                                HStack(spacing: 8 * z) {
                                    ForEach(SketchView.starts, id: \.name) { one in
                                        Button(one.name) { sketch.use(one.text) }.buttonStyle(Push(kind: .soft, z: z)).help(one.text).disabled(sketch.thinking != nil)
                                    }
                                    if sketch.thinking == nil, let last = model.removed { Button("My last deleted one") { sketch.use(last.text, last.layout) }.buttonStyle(Push(kind: .soft, z: z)).help(last.text) }
                                }
                            }
                            .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 6 * z).padding(.bottom, 12 * z)
                        }
                    }
                    .onAppear { sketch.resize(all.size, z) }
                    .onChange(of: all.size) { sketch.resize(all.size, z) }
                    .onChange(of: z) { sketch.resize(all.size, z) }
            }
            .clipped()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(Theme.side))
        .clipShape(RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(Theme.good).opacity(0.7), lineWidth: 1.5))
    }

    private func makers(_ z: CGFloat) -> some View {
        HStack(spacing: 3 * z) {
            Button { sketch.add() } label: { Label("Add box", systemImage: "plus") }.buttonStyle(Push(kind: .soft, z: z)).help("Add box")
            Button { sketch.asks.toggle(); sketch.news = "" } label: { Label("Ask AI", systemImage: "sparkles") }.buttonStyle(Push(kind: .soft, z: z)).disabled(sketch.fresh || sketch.thinking != nil)
                .help("Ask AI: let it improve the drawing, or tell it what to change")
        }
    }

    private func tool(_ symbol: String, _ name: String, _ on: Bool, _ run: @escaping () -> Void) -> some View {
        Tool(symbol: symbol, name: name, z: model.zoom, run: run).disabled(!on).opacity(on ? 1 : 0.35)
    }

    static let starts = [(name: "Data", text: "Extract -> Clean -> Load -> Report"),
                         (name: "Machine learning", text: "Collect data -> Clean -> Train -> Test -> Deploy\nTest -> Train"),
                         (name: "Image to text", text: "Image -> Find text -> Read text -> Check -> Save")]

    private func board(_ z: CGFloat) -> some View {
        let s = sketch.scale, move = CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: sketch.shift.x, ty: sketch.shift.y)
        return ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle())
            Mouse(sketch: sketch)
            Canvas { context, size in
                let good = GraphicsContext.Shading.color(Color(Theme.good)), soft = GraphicsContext.Shading.color(Color(Theme.soft))
                for x in [sketch.lines.x].compactMap({ $0 }) { let at = x * s + sketch.shift.x; context.stroke(Path { $0.move(to: CGPoint(x: at, y: 0)); $0.addLine(to: CGPoint(x: at, y: size.height)) }, with: good, lineWidth: 0.8) }
                for y in [sketch.lines.y].compactMap({ $0 }) { let at = y * s + sketch.shift.y; context.stroke(Path { $0.move(to: CGPoint(x: 0, y: at)); $0.addLine(to: CGPoint(x: size.width, y: at)) }, with: good, lineWidth: 0.8) }
                for k in sketch.arrows where sketch.pull?.arrow != k {
                    let wire = sketch.wire(k), on = sketch.arrow == k || sketch.nearArrow == k
                    context.stroke(Path(wire.path).applying(move), with: on ? good : soft, style: StrokeStyle(lineWidth: (on ? 2.6 : 1.8) * s, lineCap: .round))
                    context.fill(Path(wire.tip).applying(move), with: on ? good : soft)
                }
                if let wire = sketch.pullWire {
                    context.stroke(Path(wire.path).applying(move), with: good, style: StrokeStyle(lineWidth: 2.6 * s, lineCap: .round))
                    context.fill(Path(wire.tip).applying(move), with: good)
                }
            }
            .allowsHitTesting(false)
            ForEach(Array(sketch.pipeline.names.enumerated()), id: \.offset) { i, name in
                if i < sketch.spots.count { box(i, name, s) }
            }
            handles(z).allowsHitTesting(false)
        }
        .coordinateSpace(name: "board")
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("board"))
            .onChanged {
                if sketch.naming == nil, let window = model.page.window, window.firstResponder is NSText { window.makeFirstResponder(nil) }  // you are done typing to the AI
                sketch.drag(from: $0.startLocation, to: $0.location)
            }
            .onEnded { sketch.drop(from: $0.startLocation, at: $0.location, clicks: Panel.clicks) })
    }

    // Green + around a box, and round grips on an arrow.
    @ViewBuilder private func handles(_ z: CGFloat) -> some View {
        if sketch.pull == nil {
            if let i = sketch.near ?? sketch.picked, sketch.spots.indices.contains(i), sketch.naming != i {
                ForEach(sketch.sides(i), id: \.self) { side in
                    Image(systemName: "plus").font(.system(size: 11 * z, weight: .heavy)).foregroundStyle(.white)
                        .frame(width: 22 * z, height: 22 * z).background(Circle().fill(Color(Theme.good))).position(sketch.at(sketch.dot(i, side)))
                }
            }
            ForEach(sketch.busy ? [] : sketch.crossed, id: \.self) { k in
                Image(systemName: "xmark").font(.system(size: 10 * z, weight: .heavy)).foregroundStyle(.white)
                    .frame(width: 21 * z, height: 21 * z).background(Circle().fill(Color(rgb(0xc0362c)))).position(sketch.at(sketch.cross(k)))
            }
            ForEach(Array(sketch.loose.enumerated()), id: \.offset) { _, one in  // take it here
                Circle().fill(Color(Theme.sheet)).overlay(Circle().strokeBorder(Color(Theme.good), lineWidth: 2.4 * z)).frame(width: 13 * z, height: 13 * z).position(sketch.at(one.at))
            }
            if let k = sketch.arrow, sketch.pipeline.links.indices.contains(k) {
                let wire = sketch.wire(k)
                ForEach(Array([wire.start, wire.middle, wire.end].enumerated()), id: \.offset) { n, at in
                    Circle().fill(n == 1 ? Color(Theme.good) : Color(Theme.sheet)).overlay(Circle().strokeBorder(Color(Theme.good), lineWidth: 2.4 * z))
                        .frame(width: 14 * z, height: 14 * z).position(sketch.at(at))
                }
            }
        }
    }

    private func box(_ i: Int, _ name: String, _ s: CGFloat) -> some View {
        let at = sketch.at(sketch.spots[i]), size = sketch.box, picked = sketch.picked == i, under = sketch.target == i
        let shape = RoundedRectangle(cornerRadius: 9 * s)
        return ZStack {
            shape.fill(Color(Theme.sheet)).shadow(color: .black.opacity(picked ? 0.16 : 0.06), radius: (picked ? 7 : 3) * s, y: 2 * s)
            shape.fill(color.opacity(under ? 0.32 : 0.1))
            shape.strokeBorder(picked || under ? Color(Theme.good) : color, lineWidth: (picked || under ? 2.6 : 1.6) * s)
            if sketch.naming == i { BoxName(sketch: sketch, z: s).padding(.horizontal, 6 * s).allowsHitTesting(false) } else {
                Text(name).font(Font(Plan.font(s) as CTFont)).foregroundStyle(Color(Theme.ink)).multilineTextAlignment(.center).minimumScaleFactor(0.8).padding(.horizontal, 10 * s)
            }
        }
        .frame(width: size.width * s, height: size.height * s).contentShape(Rectangle())
        .contextMenu {
            Button("Rename") { sketch.start(i) }
            Button("Delete") { sketch.remove(i) }
        }
        .accessibilityElement(children: sketch.naming == i ? .contain : .ignore).accessibilityLabel(name).accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { sketch.picked = i }.accessibilityAction(named: "Rename") { sketch.start(i) }
        .accessibilityAction(named: "Delete") { sketch.remove(i) }
        .position(at)
    }
}

// Knows where the mouse is, also when another app is in front.
struct Mouse: NSViewRepresentable {
    var sketch: Sketch
    final class Spot: NSView {
        var sketch: Sketch?
        #if UITEST
        static weak var last: Spot?
        #endif
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        override func mouseMoved(with event: NSEvent) { sketch?.hover(convert(event.locationInWindow, from: nil)) }
        override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
        override func mouseExited(with event: NSEvent) { sketch?.hover(nil); NSCursor.arrow.set() }
    }
    func makeNSView(context: Context) -> Spot { Spot() }
    func updateNSView(_ view: Spot, context: Context) {
        view.sketch = sketch
        #if UITEST
        Spot.last = view
        #endif
    }
}

struct BoxName: View {
    @ObservedObject var sketch: Sketch
    var z: CGFloat
    @FocusState private var typing: Bool
    var body: some View {
        TextField("Name", text: $sketch.name).textFieldStyle(.plain).multilineTextAlignment(.center).focused($typing)
            .font(Font(Plan.font(z) as CTFont)).foregroundStyle(Color(Theme.ink))
            .onSubmit { sketch.endName() }
            .onKeyPress(.tab) { let box = sketch.naming; sketch.endName(); sketch.add(after: box); return .handled }
            .onKeyPress(.escape) { sketch.endName(keep: false); return .handled }
            .onExitCommand { sketch.endName(keep: false) }
            .onAppear { DispatchQueue.main.async { typing = true } }
    }
}

// What you can do now, at the bottom of the page.
struct SketchHint: View {
    @ObservedObject var sketch: Sketch
    var body: some View { Text(hint).help(hint) }
    private var hint: String {
        if sketch.thinking != nil { return "The AI is drawing…" }
        if !sketch.news.isEmpty { return sketch.news }
        if sketch.fresh { return "Type a name for the box, or tell the AI what to draw." }
        if sketch.naming != nil { return "Type a name, then press Return." }
        if sketch.pull != nil { return "Click a box to connect it, or an empty place to leave it there." }
        if sketch.arrow != nil { return "Click x to delete it. Drag to bend it. Drag an end to another box." }
        return "Drag a box to move it, double-click it to rename. + gives an arrow."
    }
}

// One line to the AI: what to draw, or what to change.
struct AskAI: View {
    @ObservedObject var model: Model
    @ObservedObject var sketch: Sketch
    @FocusState private var typing: Bool
    var body: some View {
        let z = model.zoom, empty = sketch.want.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        HStack(spacing: 6 * z) {
            Image(systemName: "sparkles").font(.system(size: 12 * z, weight: .semibold)).foregroundStyle(Color(Theme.good))
            if sketch.thinking != nil {
                if model.chatNotice.isEmpty { ProgressView().controlSize(.small) }
                Text(model.chatNotice.isEmpty ? "Drawing…" : model.chatNotice).foregroundStyle(Color(model.chatNotice.isEmpty ? Theme.soft : Theme.secret)).lineLimit(2).minimumScaleFactor(0.8)
                Spacer(minLength: 4 * z)
                Button("Stop") { sketch.thinking = nil }.buttonStyle(Push(kind: .quiet, z: z))
            } else {
                TextField(sketch.fresh ? "Tell the AI what to draw, like: how an online order works" : "What should change? Leave it empty to improve it", text: $sketch.want)
                    .textFieldStyle(.plain).focused($typing).foregroundStyle(Color(Theme.ink)).onSubmit { model.askForDrawing() }
                    .onChange(of: typing) { if typing { sketch.endName() } }
                Button(sketch.fresh ? "Draw it" : empty ? "Improve it" : "Change it") { model.askForDrawing() }.buttonStyle(Push(kind: .main, z: z)).disabled(sketch.fresh && empty)
            }
        }
        .font(.system(size: 13 * z)).padding(.leading, 10 * z).padding(3 * z).frame(maxWidth: 560 * z)
        .background(RoundedRectangle(cornerRadius: 10 * z).fill(Color(Theme.sheet)).shadow(color: .black.opacity(0.1), radius: 5, y: 2))
        .overlay(RoundedRectangle(cornerRadius: 10 * z).strokeBorder(Color(Theme.edge)))
        .onAppear { if !sketch.fresh && sketch.thinking == nil { DispatchQueue.main.async { typing = true } } }
    }
}
