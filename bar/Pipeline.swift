// Pipelines. In the note they are plain lines, "Extract -> Clean -> Load". The same name is the same box,
// so "Clean -> Report" on the next line makes a branch. Here they become a drawing, and the drawing becomes lines.
import SwiftUI

private let arrows = try! NSRegularExpression(pattern: #"\s*(?:->|→|=>)\s*"#)
private let spaced = try! NSRegularExpression(pattern: #"\s(?:->|→|=>)(?:\s|$)"#)
private let dash = try! NSRegularExpression(pattern: #"^\s*(?:[-•*]\s+)?(?:\[[ xX]\]\s+)|^\s*[-•*]\s+"#)
private let about = try! NSRegularExpression(pattern: #"(?i)^(?!.*next steps).*(flow|pipeline|process|steps|លំហូរ|ដំណើរការ)"#)
private func hits(_ pattern: NSRegularExpression, _ text: String) -> Bool { pattern.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil }

struct Pipeline: Equatable {
    struct Link: Hashable { var from: Int, to: Int }
    var names: [String] = []
    var links: [Link] = []

    init() {}
    init(_ text: String) {
        for line in text.components(separatedBy: "\n") {
            var last: Int?
            for name in Pipeline.steps(line) {
                let at = names.firstIndex(of: name) ?? names.count
                if at == names.count { names.append(name) }
                if let last { link(last, at) }
                last = at
            }
        }
    }

    static func steps(_ line: String) -> [String] {
        let plain = dash.stringByReplacingMatches(in: line, range: NSRange(location: 0, length: (line as NSString).length), withTemplate: "")
        return arrows.stringByReplacingMatches(in: plain, range: NSRange(location: 0, length: (plain as NSString).length), withTemplate: "\n")
            .components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    // As few lines as possible, each one a way through the boxes.
    var text: String {
        var left = links, lines: [String] = []
        let starts = names.indices.filter { i in !links.contains { $0.to == i } } + Array(names.indices)
        for start in starts {
            while let first = left.firstIndex(where: { $0.from == start }) {
                var way = [start, left.remove(at: first).to]
                while let next = left.firstIndex(where: { $0.from == way.last! }) { way.append(left.remove(at: next).to) }
                lines.append(way.map { names[$0] }.joined(separator: " -> "))
            }
        }
        lines += names.indices.filter { i in !links.contains { $0.from == i || $0.to == i } }.map { names[$0] + " ->" }
        if lines.count == 1 && links.count == 1 { lines[0] += " ->" }  // so two boxes are a drawing, not a sentence with an arrow
        return lines.joined(separator: "\n")
    }

    static func flows(_ line: String) -> Bool { hits(spaced, line) && !line.hasPrefix("/") }

    // The lines of a note that are drawings: the numbers of their first and last line.
    static func find(_ lines: [String]) -> [ClosedRange<Int>] {
        var found: [ClosedRange<Int>] = [], i = 0, heading = ""
        while i < lines.count {
            guard hits(spaced, lines[i]), !lines[i].hasPrefix("/") else {
                let text = lines[i].trimmingCharacters(in: .whitespaces)
                if !text.isEmpty { heading = text }
                i += 1
                continue
            }
            var end = i
            while end + 1 < lines.count, hits(spaced, lines[end + 1]), !lines[end + 1].hasPrefix("/") { end += 1 }
            let block = lines[i...end], listed = block.contains { hits(dash, $0) }
            if block.contains(where: { steps($0).count > 2 || hits(try! NSRegularExpression(pattern: #"(?:->|→|=>)\s*$"#), $0) })
                || (!listed && block.count > 1) || (heading.count < 46 && hits(about, heading)) { found.append(i...end) }
            i = end + 1
        }
        return found
    }

    // MARK: changes

    mutating func link(_ from: Int, _ to: Int) {
        let new = Link(from: from, to: to)
        if from != to && !links.contains(new) { links.append(new) }
    }

    // A name that keeps the line readable and belongs to one box only.
    func clean(_ name: String, for box: Int?) -> String {
        var text = arrows.stringByReplacingMatches(in: name, range: NSRange(location: 0, length: (name as NSString).length), withTemplate: " ")
        text = text.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        while let first = text.first, "/-•*".contains(first) { text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces) }
        text = String(text.prefix(60))
        if text.isEmpty { return "" }
        var free = text, n = 2
        while names.indices.contains(where: { $0 != box && names[$0] == free }) { free = "\(text) \(n)"; n += 1 }
        return free
    }

    mutating func add(after box: Int?) -> Int {
        names.append(clean("Step \(names.count + 1)", for: nil))
        if let box { link(box, names.count - 1) }
        return names.count - 1
    }

    mutating func remove(_ box: Int) {  // and its arrows
        links.removeAll { $0.from == box || $0.to == box }
        names.remove(at: box)
        links = links.map { Link(from: $0.from > box ? $0.from - 1 : $0.from, to: $0.to > box ? $0.to - 1 : $0.to) }
    }
}

// Where every box and arrow goes. pdf.py has the same rules.
struct Plan {
    var boxes: [CGRect] = [], arrows: [(path: CGPath, tip: CGPath, middle: CGPoint)] = [], size = CGSize.zero

    static func font(_ z: CGFloat) -> NSFont { .systemFont(ofSize: 12.5 * z, weight: .medium) }

    // From left to right when that fits, otherwise from top to bottom.
    static func best(_ p: Pipeline, width: CGFloat, z: CGFloat) -> Plan {
        let across = Plan(p, down: false, z: z)
        if across.size.width <= width / 0.85 { return across }
        return Plan(p, down: true, z: z)
    }

    // All boxes have the size of the longest name.
    static func box(_ p: Pipeline, z: CGFloat) -> CGSize {
        var w: CGFloat = 0, h: CGFloat = 0
        for name in p.names {
            let need = (name as NSString).boundingRect(with: NSSize(width: 140 * z, height: 200 * z), options: .usesLineFragmentOrigin, attributes: [.font: font(z)])
            w = max(w, need.width); h = max(h, need.height)
        }
        return CGSize(width: max(w, 44 * z).rounded(.up) + 26 * z, height: h.rounded(.up) + 18 * z)
    }

    init() {}
    init(_ p: Pipeline, down: Bool, z: CGFloat) {
        let count = p.names.count
        guard count > 0 else { return }
        let w = Plan.box(p, z: z).width, h = Plan.box(p, z: z).height

        // An arrow that goes back, a loop, does not count for the order.
        var seen = [Int](repeating: 0, count: count), back = Set<Int>()
        func visit(_ i: Int) {
            seen[i] = 1
            for (k, link) in p.links.enumerated() where link.from == i {
                if seen[link.to] == 1 { back.insert(k) } else if seen[link.to] == 0 { visit(link.to) }
            }
            seen[i] = 2
        }
        for i in p.names.indices where !p.links.contains(where: { $0.to == i }) { visit(i) }
        for i in p.names.indices where seen[i] == 0 { visit(i) }
        var rank = [Int](repeating: 0, count: count)
        for _ in 0..<count { for (k, link) in p.links.enumerated() where !back.contains(k) { rank[link.to] = max(rank[link.to], rank[link.from] + 1) } }

        // Long arrows get a free place in every column they pass, so they never cross a box.
        var columns = [[Int]](repeating: [], count: rank.max()! + 1), ways: [Int: [Int]] = [:], next = count, pairs: [(Int, Int)] = []
        for i in 0..<count { columns[rank[i]].append(i) }
        for (k, link) in p.links.enumerated() where !back.contains(k) {
            var way = [link.from]
            for r in (rank[link.from] + 1)..<max(rank[link.to], rank[link.from] + 1) { columns[r].append(next); way.append(next); next += 1 }
            way.append(link.to)
            pairs += zip(way, way.dropFirst())
            ways[k] = way
        }
        for turn in 0..<6 {
            let forward = turn % 2 == 0
            for r in forward ? Array(columns.indices) : columns.indices.reversed() {
                var place: [Int: CGFloat] = [:]
                for column in columns { for (i, item) in column.enumerated() { place[item] = CGFloat(i) - CGFloat(column.count - 1) / 2 } }
                func pull(_ item: Int) -> CGFloat {
                    let near = pairs.compactMap { forward ? ($0.1 == item ? place[$0.0] : nil) : ($0.0 == item ? place[$0.1] : nil) }
                    return near.isEmpty ? place[item]! : near.reduce(0, +) / CGFloat(near.count)
                }
                columns[r] = columns[r].enumerated().sorted { (pull($0.element), $0.offset) < (pull($1.element), $1.offset) }.map(\.element)
            }
        }

        let long = down ? h : w, wide = down ? w : h, step = long + (down ? 30 : 42) * z, gap = 16 * z, edge = 3 * z
        func room(_ item: Int) -> CGFloat { item < count ? wide : 10 * z }
        let widths = columns.map { $0.map(room).reduce(0, +) + gap * CGFloat($0.count - 1) }, widest = widths.max()!
        var middle: [Int: CGFloat] = [:], column: [Int: Int] = [:]
        for (r, items) in columns.enumerated() {
            var at = (widest - widths[r]) / 2
            for item in items { middle[item] = at + room(item) / 2; column[item] = r; at += room(item) + gap }
        }
        func point(_ along: CGFloat, _ side: CGFloat) -> CGPoint { down ? CGPoint(x: side + edge, y: along + edge) : CGPoint(x: along + edge, y: side + edge) }
        boxes = (0..<count).map { i in
            let a = point(CGFloat(rank[i]) * step, middle[i]! - wide / 2)
            return CGRect(x: a.x, y: a.y, width: w, height: h)
        }
        let t = 5 * z  // the size of a tip
        func tip(_ at: CGPoint, _ dx: CGFloat, _ dy: CGFloat) -> CGPath {
            let path = CGMutablePath()
            path.move(to: at)
            path.addLine(to: CGPoint(x: at.x - dx * t * 1.5 - dy * t, y: at.y - dy * t * 1.5 - dx * t))
            path.addLine(to: CGPoint(x: at.x - dx * t * 1.5 + dy * t, y: at.y - dy * t * 1.5 + dx * t))
            path.closeSubpath()
            return path
        }
        var loops: CGFloat = 0
        for (k, link) in p.links.enumerated() {
            let path = CGMutablePath(), center: CGPoint, head: CGPath
            if let way = ways[k] {
                var from = CGFloat(rank[link.from]) * step + long, side = middle[link.from]!
                path.move(to: point(from, side))
                var spots: [CGPoint] = []
                for item in way.dropFirst() {
                    let to = CGFloat(column[item]!) * step - (item < count ? t : 0), half = (from + to) / 2, new = middle[item]!
                    path.addCurve(to: point(to, new), control1: point(half, side), control2: point(half, new))
                    spots.append(point(half, (side + new) / 2))
                    from = to; side = new
                    if item >= count { from += long; path.addLine(to: point(from, side)) }
                }
                center = spots[spots.count / 2]
                head = tip(point(CGFloat(rank[link.to]) * step, side), down ? 0 : 1, down ? 1 : 0)
            } else {  // around the outside, back to an earlier box
                loops += 1
                let a = CGFloat(rank[link.from]) * step + long * 0.6, b = CGFloat(rank[link.to]) * step + long * 0.4, out = widest + 16 * z * loops
                path.move(to: point(a, middle[link.from]! + wide / 2))
                path.addLine(to: point(a, out)); path.addLine(to: point(b, out)); path.addLine(to: point(b, middle[link.to]! + wide / 2 + t))
                center = point((a + b) / 2, out)
                head = tip(point(b, middle[link.to]! + wide / 2), down ? -1 : 0, down ? 0 : -1)
            }
            arrows.append((path, head, center))
        }
        let along = CGFloat(columns.count - 1) * step + long + edge * 2, side = widest + loops * 16 * z + (loops > 0 ? 4 * z : 0) + edge * 2
        size = down ? CGSize(width: side, height: along) : CGSize(width: along, height: side)
    }

    // On the page of a note.
    func draw(_ p: Pipeline, at origin: CGPoint, scale: CGFloat, color: NSColor, z: CGFloat) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.translateBy(x: origin.x, y: origin.y)
        context.scaleBy(x: scale, y: scale)
        context.setLineWidth(1.6 * z)
        context.setStrokeColor(Theme.soft.cgColor); context.setFillColor(Theme.soft.cgColor)
        for arrow in arrows {
            context.addPath(arrow.path); context.strokePath()
            context.addPath(arrow.tip); context.fillPath()
        }
        let style = NSMutableParagraphStyle(); style.alignment = .center
        let words: [NSAttributedString.Key: Any] = [.font: Plan.font(z), .foregroundColor: Theme.ink, .paragraphStyle: style]
        for (box, name) in zip(boxes, p.names) {
            let shape = NSBezierPath(roundedRect: box.insetBy(dx: 0.8 * z, dy: 0.8 * z), xRadius: 9 * z, yRadius: 9 * z)
            Theme.sheet.setFill(); shape.fill()
            color.withAlphaComponent(0.1).setFill(); shape.fill()
            color.setStroke(); shape.lineWidth = 1.6 * z; shape.stroke()
            let inside = box.insetBy(dx: 12 * z, dy: 0), need = (name as NSString).boundingRect(with: NSSize(width: inside.width + 1, height: 400), options: .usesLineFragmentOrigin, attributes: words)
            (name as NSString).draw(with: NSRect(x: inside.minX - 0.5, y: box.midY - need.height / 2, width: inside.width + 1, height: need.height), options: .usesLineFragmentOrigin, attributes: words)
        }
        context.restoreGState()
    }
}
