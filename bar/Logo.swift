// The E&C Note brand in the app: the letters E&C, and the small green pencil that writes them.
// The outlines come from brand/make.py.
import SwiftUI

extension Path {
    // Reads the simple outlines in LogoPaths: M L H V C Q Z, always from the top left corner.
    init(outline: String) {
        self.init()
        let scan = Scanner(string: outline)
        scan.charactersToBeSkipped = CharacterSet(charactersIn: " ,")
        let letters = CharacterSet(charactersIn: "MLHVCQZ")
        var now = CGPoint.zero, command = "M"
        func number() -> CGFloat { CGFloat(scan.scanDouble() ?? 0) }
        func point() -> CGPoint { let x = number(); return CGPoint(x: x, y: number()) }
        while !scan.isAtEnd {
            let before = scan.currentIndex
            if let next = scan.scanCharacters(from: letters) { command = String(next.last!) }
            switch command {
            case "M": now = point(); move(to: now); command = "L"
            case "L": now = point(); addLine(to: now)
            case "H": now.x = number(); addLine(to: now)
            case "V": now.y = number(); addLine(to: now)
            case "C": let a = point(), b = point(); now = point(); addCurve(to: now, control1: a, control2: b)
            case "Q": let a = point(); now = point(); addQuadCurve(to: now, control: a)
            default: closeSubpath()
            }
            if scan.currentIndex == before { break }
        }
    }
}

enum Logo {
    static let cursor = rgb(0x5fae45)  // the green of the pencil: it writes your notes too
    static func green(dark: Bool) -> LinearGradient {
        LinearGradient(colors: dark ? [Color(rgb(0x55b84f)), Color(rgb(0xa8ea6c))] : [Color(rgb(0x2f7d32)), Color(rgb(0x6db842))],
                       startPoint: .bottomLeading, endPoint: .topTrailing)
    }
    // The app shows the logo small, so it uses the drawing with thicker strokes.
    static let mark = (ink: Path(outline: LogoPaths.markSmallInk), pencil: Path(outline: LogoPaths.markSmallPencil), size: LogoPaths.markSmallSize,
                       tip: { let p = Path(outline: LogoPaths.markSmallPencil).boundingRect; return CGPoint(x: p.minX, y: p.maxY) }())  // where it writes

    static let name: (ink: Path, size: CGSize) = {
        let ink = Path(outline: LogoPaths.nameSmallInk), box = ink.boundingRect
        return (ink.offsetBy(dx: -box.minX, dy: -box.minY), box.size)
    }()

    // One colour, so macOS can make it fit a light or dark menu bar.
    static let menuIcon: NSImage = {
        let scale = 11.5 / mark.size.height, wide = (mark.size.width * scale).rounded(.up)
        let image = NSImage(size: NSSize(width: wide, height: 18), flipped: true) { _ in
            let context = NSGraphicsContext.current!.cgContext
            context.translateBy(x: 0, y: (18 - mark.size.height * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            context.addPath(mark.ink.cgPath)
            context.addPath(mark.pencil.cgPath)
            context.fillPath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "E&C Note"
        return image
    }()
}

// The logo beside the bar. The pencil writes E&C, stroke by stroke, when E&C Note starts, opens or closes.
// It scribbles while E&C Note works, and moves like grass in the wind now and then.
struct LivingLogo: View {
    @ObservedObject var model: Model
    var toggle: () -> Void
    var moved: () -> Void
    @StateObject private var beat = Beat()

    final class Beat: ObservableObject {
        @Published var write = 0
        @Published var sway = 0
        @Published var scribble = 0
        @Published var over = false
        var ticks = 0
    }
    struct Pose { var drawn: CGFloat = 1, home: CGFloat = 1, x: CGFloat = 0, turn = 0.0 }
    private static let clock = Timer.publish(every: 0.8, tolerance: 0.1, on: .main, in: .common).autoconnect()
    private static let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    // The way the pencil goes: down the E, around the &, along the C, and to its place.
    private static let way: Path = {
        let w = Logo.mark.size.width, h = Logo.mark.size.height
        let at = { (x: CGFloat, y: CGFloat) in CGPoint(x: x * w, y: y * h) }
        var p = Path()
        p.move(to: at(0.20, 0.05))
        p.addCurve(to: at(0.16, 0.95), control1: at(0.02, 0.10), control2: at(0.00, 0.95))
        p.addCurve(to: at(0.42, 0.10), control1: at(0.34, 0.95), control2: at(0.26, 0.10))
        p.addCurve(to: at(0.48, 0.95), control1: at(0.56, 0.10), control2: at(0.32, 0.95))
        p.addCurve(to: at(0.80, 0.05), control1: at(0.62, 0.95), control2: at(0.56, 0.05))
        p.addCurve(to: Logo.mark.tip, control1: at(0.70, 0.60), control2: at(0.74, 1.00))
        return p
    }()

    var body: some View {
        KeyframeAnimator(initialValue: Pose(), trigger: beat.write) { write in
            KeyframeAnimator(initialValue: Pose(), trigger: beat.scribble) { work in
                KeyframeAnimator(initialValue: Pose(), trigger: beat.sway) { wind in
                    drawing(write, x: work.x, turn: write.turn + work.turn + wind.turn)
                } keyframes: { _ in
                    KeyframeTrack(\.turn) {
                        CubicKeyframe(8, duration: 0.5)
                        CubicKeyframe(-4, duration: 0.55)
                        CubicKeyframe(2, duration: 0.5)
                        SpringKeyframe(0, duration: 0.5)
                    }
                }
            } keyframes: { _ in
                KeyframeTrack(\.x) {
                    CubicKeyframe(0.12, duration: 0.2)
                    CubicKeyframe(-0.05, duration: 0.2)
                    CubicKeyframe(0.10, duration: 0.2)
                    CubicKeyframe(0, duration: 0.18)
                }
                KeyframeTrack(\.turn) {
                    CubicKeyframe(12, duration: 0.2)
                    CubicKeyframe(-8, duration: 0.2)
                    CubicKeyframe(9, duration: 0.2)
                    CubicKeyframe(0, duration: 0.18)
                }
            }
        } keyframes: { _ in
            KeyframeTrack(\.drawn) {
                MoveKeyframe(0.001)
                LinearKeyframe(0.52, duration: 0.36, timingCurve: .easeInOut)
                LinearKeyframe(1, duration: 0.40, timingCurve: .easeInOut)
            }
            KeyframeTrack(\.home) {
                MoveKeyframe(0)
                LinearKeyframe(0, duration: 0.76)
                SpringKeyframe(1, duration: 0.55, spring: .smooth)
            }
            KeyframeTrack(\.turn) {
                CubicKeyframe(14, duration: 0.36)
                CubicKeyframe(-4, duration: 0.40)
                SpringKeyframe(0, duration: 0.55, spring: .smooth)
            }
        }
        .scaleEffect(beat.over ? 1.05 : 1)
        .animation(Self.still ? nil : .smooth(duration: 0.3), value: beat.over)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(DragArea(clicked: toggle, moved: moved, menu: model.menu))
        .onAppear { if !Self.still { beat.write += 1 } }
        .onChange(of: model.open) { if !Self.still { beat.write += 1 } }
        .onHover { beat.over = $0; if $0 && !Self.still { beat.sway += 1 } }
        .onReceive(Self.clock) { _ in tick() }
        .help(model.open ? "Close E&C Note (⌥ Space)" : "Open E&C Note (⌥ Space)")
        .accessibilityElement(children: .ignore).accessibilityLabel("E&C Note").accessibilityAddTraits(.isButton).accessibilityAction { toggle() }
    }

    private func tick() {
        beat.ticks += 1
        if Self.still { return }
        if model.working != nil || model.asking { beat.scribble += 1 }
        else if beat.ticks % 38 == 0 { beat.sway += 1 }
    }

    private func drawing(_ write: Pose, x: CGFloat, turn: Double) -> some View {
        let height = 21 * model.zoom, scale = height / Logo.mark.size.height, width = Logo.mark.size.width * scale
        let fit = CGAffineTransform(scaleX: scale, y: scale), tip = Logo.mark.tip
        let now = Self.way.trimmedPath(from: 0, to: min(max(write.drawn, 0.001), 1)).currentPoint ?? tip
        let away = 1 - write.home
        return ZStack {
            Logo.mark.ink.applying(fit)
                .fill(.white)
                .mask {
                    if write.drawn < 1 {
                        Self.way.applying(fit).trim(from: 0, to: write.drawn).stroke(style: StrokeStyle(lineWidth: 430 * scale, lineCap: .round, lineJoin: .round))
                    } else { Rectangle().padding(-4) }
                }
            Logo.mark.pencil.applying(fit).fill(Logo.green(dark: true))
                .rotationEffect(.degrees(turn), anchor: UnitPoint(x: tip.x / Logo.mark.size.width, y: tip.y / Logo.mark.size.height))
                .offset(x: x * width + (now.x - tip.x) * scale * away, y: (now.y - tip.y) * scale * away)
        }
        .frame(width: width, height: height)
        // White on any background: a tight dark edge of shadow, then a soft one.
        .shadow(color: .black.opacity(0.6), radius: 1).shadow(color: .black.opacity(0.35), radius: 4, y: 1.5)
    }
}

// The name in the small bar, without its pencil: that one is beside the bar.
// A wave runs through it from left to right when it appears, and again every few seconds.
// The Mac's own animation draws it, from a finished list of shapes, so E&C Note itself can rest meanwhile.
struct Name: View {
    var height: CGFloat
    var resting: Bool
    var body: some View {
        Water(resting: resting).frame(width: Logo.name.size.width * height / Logo.name.size.height, height: height)
    }

    private struct Water: NSViewRepresentable {
        var resting: Bool
        func makeNSView(context: Context) -> Letters { Letters() }
        func updateNSView(_ view: Letters, context: Context) { view.resting = resting }
    }

    final class Letters: NSView {
        private let ink = CAShapeLayer()
        private var steps: [CGPath] = [], drawn = CGSize.zero, clock: Timer?
        var resting = false { didSet { if resting != oldValue { rest() } } }

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layer?.masksToBounds = false
            ink.fillColor = .white
            layer?.addSublayer(ink)
        }
        required init?(coder: NSCoder) { nil }
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            guard bounds.size != drawn, bounds.width > 0 else { return }
            drawn = bounds.size
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ink.frame = bounds
            ink.contentsScale = window?.backingScaleFactor ?? 2
            ink.path = Wave(passed: 1).path(in: bounds).cgPath
            CATransaction.commit()
            steps = (0...56).map { Wave(passed: min(0.9999, max(0.0001, CGFloat($0) / 56))).path(in: bounds).cgPath }
            wave()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            rest()
        }

        private func rest() {
            clock?.invalidate()
            clock = nil
            guard resting, window != nil else { ink.removeAllAnimations(); return }
            wave()
            let clock = Timer(timeInterval: 6, repeats: true) { [weak self] _ in self?.wave() }
            clock.tolerance = 0.5
            RunLoop.main.add(clock, forMode: .common)
            self.clock = clock
        }

        private func wave() {
            guard resting, !steps.isEmpty, window?.occlusionState.contains(.visible) == true,
                  !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
            let move = CAKeyframeAnimation(keyPath: "path")
            move.values = steps
            move.duration = 2.8
            move.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 60, preferred: 40)
            ink.add(move, forKey: "wave")
        }
    }
}

// The name with a wave at some point of its way: 0 is before the first letter, 1 is after the last.
struct Wave: Shape {
    var passed: CGFloat
    func path(in all: CGRect) -> Path {
        let scale = all.height / Logo.name.size.height
        let still = Logo.name.ink.applying(CGAffineTransform(translationX: all.minX, y: all.minY).scaledBy(x: scale, y: scale))
        if passed <= 0 || passed >= 1 { return still }
        let middle = -1 + 3 * passed, high = all.height * 0.35
        func lift(_ p: CGPoint) -> CGPoint {
            let away = (p.x - all.minX) / all.width - middle
            return CGPoint(x: p.x, y: p.y - high * cos(away * 8) * exp(-away * away * 5))
        }
        var bent = Path()
        still.forEach { part in
            switch part {
            case .move(let to): bent.move(to: lift(to))
            case .line(let to): bent.addLine(to: lift(to))
            case .quadCurve(let to, let a): bent.addQuadCurve(to: lift(to), control: lift(a))
            case .curve(let to, let a, let b): bent.addCurve(to: lift(to), control1: lift(a), control2: lift(b))
            case .closeSubpath: bent.closeSubpath()
            }
        }
        return bent
    }
}

// Words that appear as if they were being written.
struct Written: ViewModifier {
    @StateObject private var ink = Ink()
    final class Ink: ObservableObject { @Published var amount: CGFloat = 0 }
    func body(content: Content) -> some View {
        content
            .mask { GeometryReader { all in
                LinearGradient(stops: [.init(color: .black, location: 0.88), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: all.size.width * 1.16).offset(x: all.size.width * 1.16 * (ink.amount - 1))
            }.padding(.vertical, -8) }  // room for the wave
            .onAppear(perform: write)
    }
    private func write() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { ink.amount = 1; return }
        ink.amount = 0
        withAnimation(.easeInOut(duration: 1.1).delay(0.12)) { ink.amount = 1 }
    }
}
