// Lets the open sheet be resized from every side and every corner.
import AppKit

final class Edges: NSView {
    struct Side: OptionSet {
        let rawValue: Int
        static let left = Side(rawValue: 1), right = Side(rawValue: 2), top = Side(rawValue: 4), bottom = Side(rawValue: 8)
    }
    static let edge: CGFloat = 10, corner: CGFloat = 22

    var active: () -> Bool = { false }
    var finished: () -> Void = {}
    var mouse: () -> NSPoint = { NSEvent.mouseLocation }  // tests move their own mouse
    private var drag: (side: Side, from: NSPoint, frame: NSRect)?

    // Which side or corner is under this point. A corner reaches further along both of its sides.
    func side(at p: NSPoint) -> Side {
        guard active(), bounds.contains(p) else { return [] }
        let left = p.x - bounds.minX, right = bounds.maxX - p.x, bottom = p.y - bounds.minY, top = bounds.maxY - p.y
        guard min(left, right, bottom, top) <= Edges.edge || (min(left, right) <= 13 && min(top, bottom) <= 13) else { return [] }
        let nearCorner = min(left, right) <= Edges.corner && min(top, bottom) <= Edges.corner
        let reach = nearCorner ? Edges.corner : Edges.edge
        var side: Side = []
        if left <= reach { side.insert(.left) } else if right <= reach { side.insert(.right) }
        if bottom <= reach { side.insert(.bottom) } else if top <= reach { side.insert(.top) }
        return side
    }

    // The side being pulled moves; the opposite side stays where it is.
    static func resized(_ old: NSRect, _ side: Side, by move: NSPoint, smallest: NSSize, area: NSRect) -> NSRect {
        var left = old.minX, right = old.maxX, bottom = old.minY, top = old.maxY
        if side.contains(.left) { left = min(max(left + move.x, min(area.minX, old.minX)), right - smallest.width) }
        if side.contains(.right) { right = max(min(right + move.x, max(area.maxX, old.maxX)), left + smallest.width) }
        if side.contains(.bottom) { bottom = min(max(bottom + move.y, min(area.minY, old.minY)), top - smallest.height) }
        if side.contains(.top) { top = max(min(top + move.y, max(area.maxY, old.maxY)), bottom + smallest.height) }
        return NSRect(x: left.rounded(), y: bottom.rounded(), width: (right - left).rounded(), height: (top - bottom).rounded())
    }

    private func cursor(_ side: Side) -> NSCursor {
        guard #available(macOS 15, *) else { return side.isSubset(of: [.left, .right]) ? .resizeLeftRight : side.isSubset(of: [.top, .bottom]) ? .resizeUpDown : .crosshair }
        let position: NSCursor.FrameResizePosition
        switch side {
        case [.left, .top]: position = .topLeft
        case [.right, .top]: position = .topRight
        case [.left, .bottom]: position = .bottomLeft
        case [.right, .bottom]: position = .bottomRight
        case .left: position = .left
        case .right: position = .right
        case .top: position = .top
        default: position = .bottom
        }
        return .frameResize(position: position, directions: .all)
    }

    // Everything that is not an edge goes to the page and buttons underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { side(at: convert(point, from: superview)).isEmpty ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
    }
    // Shows at once which side is ready to be pulled, before any click.
    private(set) var lit: Side = []
    private let line = CAShapeLayer()
    private func light(_ side: Side) {
        guard side != lit else { return }
        lit = side
        if line.superlayer == nil {
            wantsLayer = true
            line.fillColor = nil
            line.lineWidth = 3
            line.lineCap = .round
            layer?.addSublayer(line)
        }
        if !side.isEmpty { draw(side) }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.14)
        line.opacity = side.isEmpty ? 0 : 1
        CATransaction.commit()
    }
    private func draw(_ side: Side) {
        let box = bounds.insetBy(dx: 2, dy: 2), r: CGFloat = 14, long: CGFloat = 34, path = CGMutablePath()
        let x = side.contains(.left) ? box.minX : box.maxX, y = side.contains(.bottom) ? box.minY : box.maxY
        let inX: CGFloat = side.contains(.left) ? 1 : -1, inY: CGFloat = side.contains(.bottom) ? 1 : -1
        let sideways = !side.isDisjoint(with: [.left, .right]), upright = !side.isDisjoint(with: [.top, .bottom])
        if sideways && upright {
            path.move(to: CGPoint(x: x, y: y + inY * long))
            path.addLine(to: CGPoint(x: x, y: y + inY * r))
            path.addQuadCurve(to: CGPoint(x: x + inX * r, y: y), control: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: x + inX * long, y: y))
        } else if sideways {
            path.move(to: CGPoint(x: x, y: box.minY + r))
            path.addLine(to: CGPoint(x: x, y: box.maxY - r))
        } else {
            path.move(to: CGPoint(x: box.minX + r, y: y))
            path.addLine(to: CGPoint(x: box.maxX - r, y: y))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance { line.strokeColor = Theme.good.cgColor }
        line.frame = bounds
        line.path = path
        CATransaction.commit()
    }
    override func layout() {
        super.layout()
        if !lit.isEmpty { draw(lit) }
    }

    // macOS only lets the app in front change the pointer. TopNote floats over other apps, so it asks to do it from behind too.
    static func pointerFromBehind() {
        typealias Main = @convention(c) () -> Int32
        typealias Put = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        let all = UnsafeMutableRawPointer(bitPattern: -2)
        guard let main = dlsym(all, "CGSMainConnectionID"), let put = dlsym(all, "CGSSetConnectionProperty") else { return }
        let me = unsafeBitCast(main, to: Main.self)()
        _ = unsafeBitCast(put, to: Put.self)(me, me, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }

    private var showing = false
    private func point(_ event: NSEvent) {
        guard drag == nil else { return }
        let side = side(at: convert(event.locationInWindow, from: nil))
        light(side)
        if !side.isEmpty { cursor(side).set(); showing = true } else if showing { NSCursor.arrow.set(); showing = false }
    }
    override func mouseMoved(with event: NSEvent) { point(event) }
    override func cursorUpdate(with event: NSEvent) { point(event) }
    override func mouseExited(with event: NSEvent) { if drag == nil { light([]) }; if drag == nil && showing { NSCursor.arrow.set(); showing = false } }

    var room: CGFloat = 0  // kept free on the left of the screen, for the logo

    override func mouseDown(with event: NSEvent) {
        let side = side(at: convert(event.locationInWindow, from: nil))
        guard let window, !side.isEmpty else { return }
        drag = (side, mouse(), window.frame)
        light(side)
        cursor(side).set()
    }
    override func mouseDragged(with event: NSEvent) {
        guard let window, let drag, var area = window.screen?.visibleFrame else { return }
        area = NSRect(x: area.minX + room, y: area.minY, width: area.width - room, height: area.height)
        let now = mouse()
        window.setFrame(Edges.resized(drag.frame, drag.side, by: NSPoint(x: now.x - drag.from.x, y: now.y - drag.from.y),
                                      smallest: window.minSize, area: area), display: true)
    }
    override func mouseUp(with event: NSEvent) {
        guard drag != nil else { return }
        drag = nil
        light(side(at: convert(event.locationInWindow, from: nil)))
        finished()
    }
}
