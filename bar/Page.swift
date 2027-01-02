// The page you write on. A rough note sits on ruled paper; a finished note is typeset.
// Only the look changes here: the text itself always stays plain.
import AppKit

private func pattern(_ text: String) -> NSRegularExpression { try! NSRegularExpression(pattern: text) }
private let reference = pattern(#"(?:see )?(Account \d+ in ([^\s()]+_pass\.txt))( \(folder [^()]*(?:\([^()]*\))?[^()]*\))"#)
private let hidden = pattern(#"\[(?:password hidden|account saved)\]"#)
private let arrow = pattern(#"\s(?:->|→|=>)\s"#)
private let bullet = pattern(#"^\s*(?:[-•*]|\d{1,3}[.)])\s+"#)
private let account = pattern(#"(?i)(?<!\S)/account(?!\w).*"#)
private let knownHeading = pattern(#"(?i)^(update|summary|overview|details|decisions|action items|passwords|flow|next steps|schedule|notes|សង្ខេប|ព័ត៌មាន|ការសម្រេច|ការងារត្រូវធ្វើ|សកម្មភាព)"#)

private extension NSRegularExpression {
    func all(_ text: String) -> [NSTextCheckingResult] { matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) }
    func hits(_ text: String) -> Bool { !all(text).isEmpty }
}

// Blocks are ordinary text: "[ ] " a to-do, "# " a heading, "1. " a number, "---" a line.
private let todo = pattern(#"^(\s*(?:[-•*]\s+)?)\[([ xX])\](?:\s+(.*)|\s*)$"#)
private let chosen = pattern(#"^(#{1,3}\s+)\S.*$"#)
private let rule = pattern(#"^\s*-{3,}\s*$"#)
private let numbered = pattern(#"^(\s*)(\d{1,3})([.)])\s+(.*)$"#)

// A to-do on this line: where its tick goes, its words, and if it is done.
func readTodo(_ line: String) -> (mark: Int, words: String, done: Bool)? {
    guard let m = todo.all(line).first else { return nil }
    let text = line as NSString, mark = m.range(at: 2), words = m.range(at: 3)
    return (mark.location, words.location == NSNotFound ? "" : text.substring(with: words).trimmingCharacters(in: .whitespaces), text.substring(with: mark) != " ")
}

// What Return writes after a line of a list: where its words begin, the next sign, and if it has no words yet.
func nextInList(_ line: String) -> (from: Int, sign: String, empty: Bool)? {
    let text = line as NSString
    if let it = readTodo(line) { return (it.mark + 2, text.substring(to: it.mark - 1) + "[ ] ", it.words.isEmpty) }
    if let m = numbered.all(line).first {
        return (m.range(at: 3).location + 1, text.substring(with: m.range(at: 1)) + "\((Int(text.substring(with: m.range(at: 2))) ?? 0) + 1)" + text.substring(with: m.range(at: 3)) + " ", text.substring(with: m.range(at: 4)).trimmingCharacters(in: .whitespaces).isEmpty)
    }
    let words = line.trimmingCharacters(in: .whitespaces), indent = String(line.prefix { $0 == " " })
    if words == "-" || (Int(words.dropLast()) != nil && words.count < 5 && (words.hasSuffix(".") || words.hasSuffix(")"))) { return (0, "", true) }
    return words.hasPrefix("- ") ? (indent.count + 2, indent + "- ", false) : nil
}

// Lines the program keeps for itself: "/private ..." is a command, "/account ..." is part of the note.
func isCommand(_ line: String) -> Bool { line.hasPrefix("/") && !account.hits(line) }

extension NSAttributedString.Key { static let drawn = NSAttributedString.Key("telenote.drawn") }  // the hidden lines of a drawing

final class Page: NSTextView, NSLayoutManagerDelegate {
    var zoom: CGFloat = 1
    var ruled = true
    var accent = Theme.ink
    var lines = Lines.lines
    var letters = Letters.clean
    var clear = false  // a picture shows through
    static let rough: (size: CGFloat, line: CGFloat) = (13, 25)  // small and close, but Khmer signs above and below still fit
    var line: CGFloat { (Page.rough.line * zoom).rounded() }

    // Pipelines on this page. You see the drawing; its lines are there, but hidden.
    private typealias Drawing = (range: NSRange, pipeline: Pipeline, plan: Plan, scale: CGFloat, height: CGFloat, live: Bool, ink: String?)
    private var drawings: [Drawing] = []
    var inks: [String: NSImage] = [:]  // what you wrote by hand, as pictures
    var needInk: (String) -> Void = { _ in }
    var openDrawing: (NSRange) -> Void = { _ in }
    var leaveDrawing: () -> Bool = { true }  // no: the AI is drawing, so the page waits
    static func gutter(_ width: CGFloat, _ zoom: CGFloat) -> CGFloat { max(36 * zoom, ((width - 760 * zoom) / 2).rounded()) }
    private(set) var drawn: [(area: NSRect, range: NSRange, boxes: [NSRect], cross: NSRect)] = []
    var deleteDrawing: (NSRange) -> Void = { _ in }

    // The boxes of to-do lists, and the lines between parts. They are drawn over their own signs.
    private var ticks: [(range: NSRange, done: Bool)] = [], rules: [NSRange] = []
    var ticked: () -> Void = {}
    private func place(of range: NSRange) -> NSRect {
        guard let layout = layoutManager, let box = textContainer else { return .zero }
        let r = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil), in: box)
        return r.offsetBy(dx: textContainerInset.width, dy: textContainerInset.height)
    }
    private func tickBox(_ range: NSRange) -> NSRect {
        guard let layout = layoutManager, range.location < (string as NSString).length else { return .zero }
        let glyph = layout.glyphIndexForCharacter(at: range.location), side = 14 * zoom
        let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil), base = layout.location(forGlyphAt: glyph)  // it stands on the line like the words
        return NSRect(x: textContainerInset.width + line.minX + base.x + 1, y: textContainerInset.height + line.minY + base.y - side + 2 * zoom, width: side, height: side)
    }
    func tickBoxes() -> [NSRect] { ticks.map { tickBox($0.range) } }  // for the tests
    func tick(_ at: Int) {  // the place of its sign: a space or an x
        guard isEditable, at >= 0, at < (string as NSString).length else { return }
        let was = selectedRange(), range = NSRange(location: at, length: 1)
        put((string as NSString).substring(with: range) == " " ? "x" : " ", range)
        setSelectedRange(was)
        ticked()
    }
    func tickLine() -> Bool {
        let whole = string as NSString, line = whole.lineRange(for: NSRange(location: selectedRange().location, length: 0))
        guard let it = readTodo(whole.substring(with: line).trimmingCharacters(in: .newlines)) else { return false }
        tick(line.location + it.mark)
        return true
    }
    private func drawBlocks() {
        for one in ticks {
            let box = tickBox(one.range), shape = NSBezierPath(roundedRect: box.insetBy(dx: 0.8, dy: 0.8), xRadius: 3.5 * zoom, yRadius: 3.5 * zoom)
            (one.done ? Theme.good : Theme.sheet).setFill(); shape.fill()
            (one.done ? Theme.good : Theme.soft).setStroke(); shape.lineWidth = 1.5 * zoom; shape.stroke()
            guard one.done else { continue }
            let sign = NSBezierPath(), s = box.width
            sign.move(to: NSPoint(x: box.minX + s * 0.27, y: box.minY + s * 0.53)); sign.line(to: NSPoint(x: box.minX + s * 0.43, y: box.minY + s * 0.69)); sign.line(to: NSPoint(x: box.minX + s * 0.74, y: box.minY + s * 0.33))
            sign.lineWidth = 1.7 * zoom; sign.lineCapStyle = .round; sign.lineJoinStyle = .round
            Theme.sheet.setStroke(); sign.stroke()
        }
        for range in rules {
            Theme.soft.withAlphaComponent(0.45).setFill()
            NSRect(x: textContainerInset.width + 5, y: place(of: range).midY.rounded(), width: bounds.width - textContainerInset.width * 2 - 10, height: 1.5).fill()
        }
    }
    private func styleBlocks(_ storage: NSTextStorage) {
        ticks = []; rules = []
        var start = 0
        let size: CGFloat = ruled ? Page.rough.size : 15
        for raw in string.components(separatedBy: "\n") {
            let length = (raw as NSString).length, range = NSRange(location: start, length: length)
            start += length + 1
            if let it = readTodo(raw) {
                let sign = NSRange(location: range.location + it.mark - 1, length: 3)
                storage.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: size * 0.82 * zoom, weight: .regular), .foregroundColor: NSColor.clear], range: sign)
                storage.addAttribute(.foregroundColor, value: NSColor.clear, range: NSRange(location: range.location, length: it.mark - 1))
                let from = min(NSMaxRange(sign) + 1, NSMaxRange(range)), rest = NSRange(location: from, length: NSMaxRange(range) - from)
                if it.done { storage.addAttributes([.foregroundColor: Theme.soft, .strikethroughStyle: NSUnderlineStyle.single.rawValue, .strikethroughColor: Theme.soft], range: rest) }
                ticks.append((sign, it.done))
            } else if let m = chosen.all(raw).first {
                let sign = m.range(at: 1).length, small = raw.hasPrefix("##")
                storage.addAttributes([.font: font(ruled ? (small ? 14.5 : 17) : small ? 17 : 21, .bold), .foregroundColor: Theme.ink], range: range)
                storage.addAttributes([.foregroundColor: Theme.soft.withAlphaComponent(0.45), .font: font(size)], range: NSRange(location: range.location, length: sign))
            } else if rule.hits(raw) {
                storage.addAttribute(.foregroundColor, value: NSColor.clear, range: range)
                rules.append(range)
            } else if ruled, let m = numbered.all(raw).first {
                storage.addAttribute(.font, value: font(size, .semibold), range: NSRange(location: range.location, length: m.range(at: 4).location))
            }
        }
    }

    // The drawing you are working on lies in the page, in the place of its picture.
    private(set) var board: NSView?
    private var boardPlace = 0, boardWants: CGFloat = 0, boardCard = NSRect.zero
    private weak var sketch: Sketch?
    private var pressed: (start: CGPoint, down: NSPoint)?  // you took a box while it was still a picture

    func open(_ view: NSView, _ sketch: Sketch) {
        board = view
        self.sketch = sketch
        boardPlace = sketch.place; boardWants = 0
        addSubview(view)
        restyle()
        scrollToVisible(boardCard.insetBy(dx: 0, dy: -6))
        sketch.resize(CGSize(width: boardCard.width, height: boardCard.height - SketchView.bar * zoom), zoom)
    }
    func closeBoard() {
        board?.removeFromSuperview()
        board = nil; sketch = nil; pressed = nil
        restyle()
    }
    private func placeBoard() {
        guard let board, let d = drawings.first(where: { $0.live }) else { return }
        boardCard = card(d)
        if board.frame != boardCard { board.frame = boardCard }
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        let at = convert(event.locationInWindow, from: nil)
        if let sketch, event.clickCount > 1, sketch.startOpened() { return }  // the second click of a double click
        var hit = drawn.first { $0.area.contains(at) }
        if board != nil {  // a click beside the drawing ends it, and the cursor goes where you clicked
            var index = characterIndexForInsertion(at: at)
            let place = boardPlace, before = (string as NSString).length
            guard leaveDrawing() else { return }
            let more = (string as NSString).length - before
            if index > place { index = max(place, index + more) }
            if let range = hit?.range, range.location > place { hit!.range.location += more }
            if hit == nil {
                window?.makeFirstResponder(self)
                return setSelectedRange(NSRange(location: min(max(index, 0), (string as NSString).length), length: 0))
            }
        }
        if isEditable, let hit {
            if hit.cross.contains(at) { return deleteDrawing(hit.range) }
            openDrawing(hit.range)
            guard let sketch, let box = hit.boxes.firstIndex(where: { $0.contains(at) }), sketch.spots.indices.contains(box) else { return }
            let start = sketch.at(sketch.spots[box])  // the same press can move the box
            pressed = (start, event.locationInWindow)
            sketch.opened = (box, Date())
            sketch.drag(from: start, to: start)
            return
        }
        if isEditable, let one = ticks.first(where: { tickBox($0.range).insetBy(dx: -4 * zoom, dy: -4 * zoom).contains(at) }) { return tick(one.range.location + 1) }
        super.mouseDown(with: event)
    }
    private func dragged(_ event: NSEvent) -> CGPoint? {
        pressed.map { CGPoint(x: $0.start.x + event.locationInWindow.x - $0.down.x, y: $0.start.y - event.locationInWindow.y + $0.down.y) }
    }
    override func mouseDragged(with event: NSEvent) {
        if let pressed, let to = dragged(event) { sketch?.drag(from: pressed.start, to: to) } else { super.mouseDragged(with: event) }
    }
    override func mouseUp(with event: NSEvent) {
        guard let held = pressed, let to = dragged(event) else { return super.mouseUp(with: event) }
        pressed = nil
        sketch?.drop(from: held.start, at: to, clicks: 1)
    }
    override func mouseMoved(with event: NSEvent) {
        let at = convert(event.locationInWindow, from: nil)
        if board != nil, boardCard.contains(at) { return }  // the drawing has its own
        if drawn.contains(where: { $0.area.contains(at) }) || ticks.contains(where: { tickBox($0.range).insetBy(dx: -4 * zoom, dy: -4 * zoom).contains(at) }) { NSCursor.pointingHand.set() } else { super.mouseMoved(with: event) }
    }

    override func draw(_ rect: NSRect) {
        super.draw(rect)
        drawBlocks()
        drawPipelines()  // on top, so a selection never hides a drawing
    }
    override func drawBackground(in rect: NSRect) {
        if !clear {
            Theme.sheet.setFill()
            rect.fill()
        }
        guard ruled && lines != .plain else { return }
        (clear ? Theme.soft.withAlphaComponent(0.28) : Theme.rule).setFill()
        let left = textContainerInset.width + 5
        let top = textContainerInset.height
        var y = top + line * max(1, ((rect.minY - 3 * zoom - top) / line).rounded(.down))
        let right = bounds.width - left
        let columns = stride(from: left, through: right, by: line)
        if lines == .grid { for x in columns { NSRect(x: x, y: max(rect.minY, top), width: 1, height: rect.maxY - max(rect.minY, top)).fill() } }
        if lines == .margin {
            Lines.red.setFill()
            NSRect(x: left - 9 * zoom, y: rect.minY, width: 1, height: rect.height).fill()
            (clear ? Theme.soft.withAlphaComponent(0.28) : Theme.rule).setFill()
        }
        while y <= min(rect.maxY, bounds.height) {
            if lines == .dots {
                Theme.soft.withAlphaComponent(0.45).setFill()
                for x in columns { NSBezierPath(ovalIn: NSRect(x: x - 1, y: y + 3 * zoom - 1, width: 2.4, height: 2.4)).fill() }
            } else {
                NSRect(x: left, y: y + 3 * zoom, width: right - left, height: 1).fill()
            }
            y += line
        }
    }

    // Khmer letters come from another font, with more room below. On ruled paper every line still stands on its rule.
    func layoutManager(_ layout: NSLayoutManager, shouldSetLineFragmentRect rect: UnsafeMutablePointer<NSRect>, lineFragmentUsedRect used: UnsafeMutablePointer<NSRect>,
                       baselineOffset: UnsafeMutablePointer<CGFloat>, in container: NSTextContainer, forGlyphRange glyphs: NSRange) -> Bool {
        guard let storage = textStorage, storage.length > 0 else { return false }
        let at = min(layout.characterIndexForGlyph(at: glyphs.location), storage.length - 1)
        let hidden = storage.attribute(.drawn, at: at, effectiveRange: nil) != nil
        guard ruled || hidden else { return false }
        let text = storage.string as NSString, style = storage.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle
        let last = NSMaxRange(layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
        let starts = at > 0 && text.character(at: at - 1) == 10, ends = last >= text.length || text.character(at: max(last - 1, 0)) == 10
        let above = starts ? style?.paragraphSpacingBefore ?? 0 : 0, below = ends ? style?.paragraphSpacing ?? 0 : 0
        let line = !hidden || last >= text.length ? self.line : 0.01  // room for the cursor if nothing comes after it
        rect.pointee.size.height = above + line + below
        used.pointee.origin.y = rect.pointee.minY + above
        used.pointee.size.height = line
        baselineOffset.pointee = above + max(0, line + font(Page.rough.size).descender)
        return true
    }

    private func card(_ d: Drawing) -> NSRect {
        guard let layout = layoutManager, let box = textContainer else { return .zero }
        layout.ensureLayout(for: box)
        let glyph = layout.glyphIndexForCharacter(at: d.range.location > 0 ? d.range.location : NSMaxRange(d.range) - 1)
        let y = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + textContainerInset.height + (ruled ? 3 * zoom : 0)
        return NSRect(x: textContainerInset.width + 5, y: y + 4 * zoom, width: bounds.width - textContainerInset.width * 2 - 10, height: d.height - 8 * zoom)
    }

    private func inkWidth(_ card: CGFloat) -> CGFloat { min(card - 20 * zoom, 1000 * zoom) }

    private func drawCross(_ cross: NSRect) {
        let c = NSPoint(x: cross.midX, y: cross.midY), arm = 3.6 * zoom, x = NSBezierPath()
        Theme.sheet.setFill(); NSBezierPath(ovalIn: cross).fill()
        x.move(to: NSPoint(x: c.x - arm, y: c.y - arm)); x.line(to: NSPoint(x: c.x + arm, y: c.y + arm))
        x.move(to: NSPoint(x: c.x + arm, y: c.y - arm)); x.line(to: NSPoint(x: c.x - arm, y: c.y + arm))
        x.lineWidth = 2 * zoom; x.lineCapStyle = .round
        rgb(0xc0362c).setStroke(); x.stroke()
    }

    private func drawPipelines() {
        drawn = []
        for d in drawings where !d.live {
            let card = card(d), shape = NSBezierPath(roundedRect: card, xRadius: 10, yRadius: 10)
            (d.ink == nil ? Theme.side : .white).setFill(); shape.fill()
            let picked = selectedRange().length > 0 && NSIntersectionRange(selectedRange(), d.range).length == d.range.length
            (picked ? Theme.good : Theme.edge).setStroke(); shape.lineWidth = picked ? 2.5 : 1; shape.stroke()
            let size = CGSize(width: d.plan.size.width * d.scale, height: d.plan.size.height * d.scale)
            let cross = NSRect(x: card.maxX - 27 * zoom, y: card.minY + 6 * zoom, width: 21 * zoom, height: 21 * zoom)
            defer { if d.ink == nil { drawCross(cross) } }
            if let ink = d.ink {
                if let picture = inks[ink], picture.size.width > 0 {
                    let wide = inkWidth(card.width)
                    picture.draw(in: NSRect(x: card.midX - wide / 2, y: card.minY + 10 * zoom, width: wide, height: wide * picture.size.height / picture.size.width),
                                 from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                } else {
                    let words = NSAttributedString(string: "Click to write with a pen", attributes: [.font: NSFont.systemFont(ofSize: 13 * zoom), .foregroundColor: NSColor.gray]), size = words.size()
                    words.draw(at: NSPoint(x: card.midX - size.width / 2, y: card.midY - size.height / 2))
                }
                drawn.append((card, d.range, [], cross.insetBy(dx: -4 * zoom, dy: -4 * zoom)))
                drawCross(cross)
                continue
            }
            let corner = CGPoint(x: card.midX - size.width / 2, y: card.midY - size.height / 2)
            d.plan.draw(d.pipeline, at: corner, scale: d.scale, color: ruled ? Theme.good : accent, z: zoom)
            drawn.append((card, d.range, d.plan.boxes.map { NSRect(x: corner.x + $0.minX * d.scale, y: corner.y + $0.minY * d.scale, width: $0.width * d.scale, height: $0.height * d.scale) }, cross.insetBy(dx: -4 * zoom, dy: -4 * zoom)))
        }
    }

    // Hides the lines of each drawing and leaves room for it. While you type such lines yourself, the drawing waits.
    private func stylePipelines(_ storage: NSTextStorage, _ whole: NSString, _ base: NSParagraphStyle) {
        drawings = []
        let had = known
        known = []
        let lines = string.components(separatedBy: "\n")
        var starts = [0]
        for text in lines { starts.append(starts.last! + (text as NSString).length + 1) }
        let caret = selectedRange().location, width = bounds.width - textContainerInset.width * 2 - 10 - 64 * zoom  // the x has its own place
        guard width > 60 else { return }
        let blocks = Pipeline.find(lines), texts = blocks.map { lines[$0].joined(separator: "\n") }
        known = texts.map { text in (text, Layout.of(Pipeline(text))) }
        if blocks.count < had.count, let gone = had.first(where: { !texts.contains($0.text) && Pipeline($0.text).names.count > 1 }) { DispatchQueue.main.async { [weak self] in self?.lost(gone.text, gone.layout) } }
        let live = board == nil ? nil : blocks.min { abs(starts[$0.lowerBound] - boardPlace) < abs(starts[$1.lowerBound] - boardPlace) }
        for block in blocks {
            let range = NSRange(location: starts[block.lowerBound], length: starts[block.upperBound + 1] - 1 - starts[block.lowerBound])
            if block != live && typed && window?.firstResponder === self && caret >= range.location && caret <= NSMaxRange(range) { continue }
            let pipeline = Pipeline(whole.substring(with: range)), plan = Plan.of(pipeline, width: width, z: zoom)
            let scale = min(1, width / plan.size.width)
            var height = plan.size.height * scale + 36 * zoom
            if block == live {  // as much room as you can see, and it does not change while you draw
                boardPlace = range.location
                if boardWants == 0 { boardWants = plan.size.height * scale / zoom + 150 }
                height = min(max(420, boardWants) * zoom, max((enclosingScrollView?.contentSize.height ?? 0) - 14 * zoom, 200 * zoom))
                if ruled { height = (height / line).rounded(.down) * line }
            }
            if ruled { height = (height / line).rounded(.up) * line }
            hide(storage, whole, base, range, height)
            drawings.append((range, pipeline, plan, scale, height, block == live, nil))
        }
        for (i, text) in lines.enumerated() {
            guard let id = Ink.id(text) else { continue }
            if inks[id] == nil { inks[id] = NSImage(); needInk(id) }  // its picture comes in a moment
            let size = inks[id]!.size, wide = inkWidth(width + 64 * zoom)
            var height = (size.width > 0 ? wide * size.height / size.width : 50 * zoom) + 28 * zoom
            if ruled { height = (height / line).rounded(.up) * line }
            let range = NSRange(location: starts[i], length: (text as NSString).length)
            hide(storage, whole, base, range, height)
            drawings.append((range, Pipeline(), Page.nothing, 1, height, false, id))
        }
    }
    private static let nothing = Plan.of(Pipeline("Step ->"), width: 400, z: 1)

    private func hide(_ storage: NSTextStorage, _ whole: NSString, _ base: NSParagraphStyle, _ range: NSRange, _ height: CGFloat) {
        let flat = base.mutableCopy() as! NSMutableParagraphStyle
        flat.minimumLineHeight = 0; flat.maximumLineHeight = 0; flat.lineSpacing = 0; flat.paragraphSpacing = 0; flat.paragraphSpacingBefore = 0
        storage.setAttributes([.font: NSFont.systemFont(ofSize: 0.1), .foregroundColor: NSColor.clear, .drawn: true], range: range)
        storage.addAttribute(.paragraphStyle, value: flat, range: whole.paragraphRange(for: range))
        let room = flat.mutableCopy() as! NSMutableParagraphStyle, above = range.location > 0
        if above { room.paragraphSpacingBefore = height } else { room.paragraphSpacing = height }
        storage.addAttribute(.paragraphStyle, value: room, range: whole.paragraphRange(for: NSRange(location: above ? range.location : NSMaxRange(range) - 1, length: 0)))
    }

    // MARK: writing around a drawing. The cursor goes past it, and its hidden lines cannot be broken.

    var lost: (String, Layout?) -> Void = { _, _ in }  // a drawing left the page
    private var known: [(text: String, layout: Layout?)] = []
    private var typed = false  // the last change came from your keys
    private var own = false    // this change comes from TopNote
    private var plain: [NSAttributedString.Key: Any] = [:]

    func put(_ text: String, _ range: NSRange) {
        own = true
        typed = false
        breakUndoCoalescing()  // a step of its own for ⌘Z
        let seen = board == nil ? nil : enclosingScrollView?.documentVisibleRect.origin
        insertText(text, replacementRange: range)
        breakUndoCoalescing()
        own = false
        if let seen { restyle(); scroll(seen) }  // saving a drawing does not move the page under your hands
    }
    override func didChangeText() {
        if !own { typed = true }
        super.didChangeText()
        let caret = selectedRange().location
        if caret > 0, caret <= (string as NSString).length, (string as NSString).character(at: caret - 1) == 10 { breakUndoCoalescing() }  // ⌘Z takes back one line, not the whole page
    }

    private func drawing(at p: Int) -> NSRange? {  // the hidden lines that have or touch this place
        guard let storage = textStorage else { return nil }
        for i in [p, p - 1] where i >= 0 && i < storage.length {
            var range = NSRange()
            if storage.attribute(.drawn, at: i, longestEffectiveRange: &range, in: NSRange(location: 0, length: storage.length)) != nil { return range }
        }
        return nil
    }

    private func outside(_ r: NSRange) -> NSRange {
        let length = (string as NSString).length
        if r.length == 0 {
            guard let d = drawing(at: r.location) else { return r }
            let after = min(NSMaxRange(d) + 1, length)
            return NSRange(location: r.location > selectedRange().location || d.location == 0 ? after : d.location - 1, length: 0)
        }
        var all = r
        if let d = drawing(at: r.location), NSMaxRange(d) > r.location { all = NSUnionRange(all, d) }
        if let d = drawing(at: NSMaxRange(r)), d.location < NSMaxRange(r) { all = NSUnionRange(all, d) }
        return all
    }
    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges.map { NSValue(range: outside($0.rangeValue)) }, affinity: affinity, stillSelecting: stillSelecting)
        if !plain.isEmpty { typingAttributes = plain }
        if !drawings.isEmpty { needsDisplay = true }
    }

    override func shouldChangeText(in range: NSRange, replacementString text: String?) -> Bool {
        guard let text, !own, undoManager?.isUndoing != true, undoManager?.isRedoing != true else { return super.shouldChangeText(in: range, replacementString: text) }
        let whole = string as NSString, end = NSMaxRange(range)
        if range.length > 1 { breakUndoCoalescing() }
        // No key deletes a drawing, only its x. What you selected around it goes; the drawing stays.
        var kept: [NSRange] = [], all = range, p = range.location
        while range.length > 0, p < end {
            if let d = drawing(at: p), NSMaxRange(d) > p, d.location < end { kept.append(d); all = NSUnionRange(all, d); p = NSMaxRange(d) } else { p += 1 }
        }
        if !kept.isEmpty {
            func newline(_ at: Int) -> Bool { at < 0 || at >= whole.length || whole.character(at: at) == 10 }
            var new = text
            for (n, d) in kept.enumerated() {
                if new.isEmpty ? !newline(all.location - 1) : !new.hasSuffix("\n") { new += "\n" }
                if n > 0 && !new.hasSuffix("\n\n") { new += "\n" }  // two drawings stay two
                new += whole.substring(with: d) + (n < kept.count - 1 ? "\n" : "")
            }
            if NSMaxRange(all) >= whole.length || !newline(NSMaxRange(all)) { new += "\n" }
            if new != whole.substring(with: all) && new != whole.substring(with: all) + "\n" {
                put(new, all)
                setSelectedRange(NSRange(location: all.location + (text as NSString).length, length: 0))
            }
            return false
        }
        for d in [drawing(at: range.location), drawing(at: end)].compactMap({ $0 }) {
            let last = NSMaxRange(d)
            if range.length == 0 && range.location > d.location && range.location < last { return false }
            if end == d.location {  // just before it
                let before = text.isEmpty ? (range.location > 0 ? whole.substring(with: NSRange(location: range.location - 1, length: 1)) : "\n") : String(text.suffix(1))
                if before == "\n" { continue }
                if text.isEmpty { return false }
                put(text + "\n", range); setSelectedRange(NSRange(location: range.location + (text as NSString).length, length: 0))
                return false
            }
            if range.location == last {  // just after it
                let after = text.isEmpty ? (end < whole.length ? whole.substring(with: NSRange(location: end, length: 1)) : "\n") : String(text.prefix(1))
                if text.isEmpty && (range.length == 1 || after != "\n") { return false }
                if after == "\n" { continue }
                put("\n" + text, range)
                return false
            }
        }
        return super.shouldChangeText(in: range, replacementString: text)
    }

    override func moveUp(_ sender: Any?) {  // a new line above a drawing that comes first
        let whole = string as NSString, caret = selectedRange()
        if caret.length == 0, let d = drawing(at: 0), d.location == 0, NSMaxRange(d) < whole.length, whole.lineRange(for: caret).location == NSMaxRange(d) + 1 {
            put("\n", NSRange(location: 0, length: 0))
            setSelectedRange(NSRange(location: 0, length: 0))
            return
        }
        super.moveUp(sender)
    }

    private var lastWidth: CGFloat = 0
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        guard abs(size.width - lastWidth) > 1 else { return }
        lastWidth = size.width
        let side = Page.gutter(size.width, zoom) - 5
        if textContainerInset.width != side { textContainerInset = NSSize(width: side, height: 4 * zoom) }
        if !drawings.isEmpty { DispatchQueue.main.async { [weak self] in self?.restyle() } }
    }

    // Put a whole new text in. Undo is cleared, so a hidden password cannot be brought back.
    func show(_ text: String, caret: Int) {
        typed = false
        known = []
        textStorage?.setAttributedString(NSAttributedString(string: text))
        restyle()
        undoManager?.removeAllActions()
        setSelectedRange(NSRange(location: min(max(caret, 0), (text as NSString).length), length: 0))
        needsDisplay = true
    }

    override var isOpaque: Bool { !clear }

    private func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        letters.font(size * zoom, weight)
    }

    func restyle() {
        guard let storage = textStorage, !hasMarkedText() else { return }
        let inset = NSSize(width: Page.gutter(bounds.width, zoom) - 5, height: 4 * zoom)
        if textContainerInset != inset { textContainerInset = inset }
        insertionPointColor = Logo.cursor  // the cursor from the logo
        let paragraph = NSMutableParagraphStyle()
        var normal: [NSAttributedString.Key: Any] = [.foregroundColor: Theme.ink, .font: font(ruled ? Page.rough.size : 15)]
        if ruled {
            paragraph.minimumLineHeight = line
            paragraph.maximumLineHeight = line
        } else {
            paragraph.lineSpacing = 4 * zoom
            paragraph.paragraphSpacing = 5 * zoom
        }
        normal[.paragraphStyle] = paragraph
        let whole = string as NSString
        storage.beginEditing()
        storage.setAttributes(normal, range: NSRange(location: 0, length: whole.length))
        if ruled { styleRough(storage) } else { styleFinished(storage, whole, paragraph) }
        styleBlocks(storage)
        plain = normal
        stylePipelines(storage, whole, paragraph)
        storage.endEditing()
        typingAttributes = normal
        linkTextAttributes = [.foregroundColor: Theme.secret, .cursor: NSCursor.pointingHand]
        placeBoard()
        needsDisplay = true
    }

    private func styleRough(_ storage: NSTextStorage) {
        for match in hidden.all(string) + account.all(string) {
            storage.addAttributes([.foregroundColor: Theme.secret, .backgroundColor: Theme.secretFill], range: match.range)
        }
    }

    // The same idea of headings, lists and flows as the PDF, so the page and the PDF agree.
    private func styleFinished(_ storage: NSTextStorage, _ whole: NSString, _ base: NSParagraphStyle) {
        let lines = string.components(separatedBy: "\n")
        var start = 0
        for (i, raw) in lines.enumerated() {
            let range = NSRange(location: start, length: (raw as NSString).length)
            start += range.length + 1
            let text = raw.trimmingCharacters(in: .whitespaces)
            if text.isEmpty {  // a gap, not a whole empty line
                storage.addAttribute(.font, value: font(8), range: NSRange(location: range.location, length: min(range.length + 1, whole.length - range.location)))
                continue
            }
            if readTodo(raw) != nil || chosen.hits(raw) || rule.hits(raw) {
                let style = base.mutableCopy() as! NSMutableParagraphStyle
                if chosen.hits(raw) { style.paragraphSpacingBefore = i == 0 ? 0 : 8 * zoom } else if readTodo(raw) != nil { style.headIndent = 31 * zoom }
                storage.addAttribute(.paragraphStyle, value: style, range: range)
                continue
            }
            let startsBlock = i == 0 || lines[i - 1].trimmingCharacters(in: .whitespaces).isEmpty
            let next = i + 1 < lines.count && !lines[i + 1].trimmingCharacters(in: .whitespaces).isEmpty
            let short = text.count <= 45 && !bullet.hits(text) && !".!?។,".contains(text.last!) && !arrow.hits(text)
            if short && (text.hasSuffix(":") || knownHeading.hits(text) || (startsBlock && next && !text.contains(":"))) {
                let style = base.mutableCopy() as! NSMutableParagraphStyle
                style.paragraphSpacingBefore = i == 0 ? 0 : 6 * zoom
                style.paragraphSpacing = 3 * zoom
                storage.addAttributes([.font: font(15, .bold), .foregroundColor: accent, .paragraphStyle: style], range: range)
                continue
            }
            if let mark = bullet.all(raw).first {
                let style = base.mutableCopy() as! NSMutableParagraphStyle
                style.headIndent = (whole.substring(with: NSRange(location: range.location, length: mark.range.length)) as NSString)
                    .size(withAttributes: [.font: font(15, .bold)]).width
                storage.addAttribute(.paragraphStyle, value: style, range: range)
                storage.addAttributes([.foregroundColor: accent, .font: font(15, .bold)],
                                      range: NSRange(location: range.location, length: mark.range.length))
            }
            let arrows = arrow.all(raw)
            if arrows.count >= 2 { storage.addAttribute(.font, value: font(15, .medium), range: range) }
            for match in arrows where arrows.count >= 2 {
                storage.addAttributes([.foregroundColor: accent, .font: font(15, .heavy)],
                                      range: NSRange(location: range.location + match.range.location, length: match.range.length))
            }
        }
        for match in reference.all(string) {  // click it to open the password file
            storage.addAttributes([.link: whole.substring(with: match.range(at: 2)), .backgroundColor: Theme.secretFill,
                                   .font: font(14, .medium)], range: match.range(at: 1))
            storage.addAttributes([.foregroundColor: Theme.soft, .font: font(10.5)], range: match.range(at: 3))
        }
    }
}
