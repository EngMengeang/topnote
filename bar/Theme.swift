// Colours and sizes. The app itself is ink and paper; colour always means a folder,
// and amber always means "private".
import SwiftUI

func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func isDark(_ look: NSAppearance) -> Bool { look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

func pair(_ light: NSColor, _ dark: NSColor) -> NSColor {
    NSColor(name: nil) { isDark($0) ? dark : light }
}

// A colour for the whole page, by day and by night. The ink stays the same, so text is always easy to read.
struct Paper {
    let name: String
    let sheet, side, rule, edge: NSColor
    let spot: NSColor  // what you see in the settings

    init(_ name: String, _ day: [Int], _ night: [Int], spot: NSColor? = nil) {
        self.name = name
        let colors = zip(day, night).map { pair(rgb($0), rgb($1)) }
        (sheet, side, rule, edge) = (colors[0], colors[1], colors[2], colors[3])
        self.spot = spot ?? pair(rgb(day[2]), rgb(night[2]).blended(withFraction: 0.25, of: rgb(day[2]))!)
    }

    static let all = [
        Paper("White", [0xffffff, 0xf9f8f7, 0xe9e7e3, 0xeceae7], [0x191919, 0x202020, 0x2e2d2c, 0x2f2e2d], spot: pair(rgb(0xffffff), rgb(0x191919))),
        Paper("Cream", [0xfdf8ec, 0xf5eedc, 0xe8dcbd, 0xe8dfca], [0x24211b, 0x1c1914, 0x393329, 0x38332a]),
        Paper("Rose", [0xfff6f6, 0xf9eaeb, 0xf0d3d6, 0xefdcde], [0x261e21, 0x1e1719, 0x3c2d32, 0x3a2d31]),
        Paper("Mint", [0xf3faf5, 0xe6f2ea, 0xcbe3d3, 0xd7e6dc], [0x1b2420, 0x151c18, 0x2a3931, 0x29362f]),
        Paper("Sky", [0xf2f8fd, 0xe4eef7, 0xc6dcee, 0xd5e2ed], [0x1a222b, 0x141a21, 0x293744, 0x283541]),
        Paper("Lavender", [0xf8f5fd, 0xeee8f8, 0xdacdf0, 0xe0d8ee], [0x211e2a, 0x191720, 0x352f44, 0x332e41]),
        Paper("Forest", [0xf4f8ec, 0xe8f0dc, 0xcfdfba, 0xd9e5ca], [0x141d16, 0x0f1611, 0x26372b, 0x25352a]),
        Paper("Midnight", [0xf3f5fc, 0xe6eaf7, 0xccd5ef, 0xd6ddf0], [0x0f1424, 0x0a0e1b, 0x212a47, 0x202944]),
        Paper("Peach", [0xfff5ee, 0xfbe8dc, 0xf3cfb9, 0xf0dccf], [0x271e1a, 0x1e1714, 0x402f27, 0x3c2d26]),
        Paper("Lemon", [0xfffced, 0xf8f3d6, 0xebe0a6, 0xe9e2bf], [0x232217, 0x1a1a11, 0x38361f, 0x37351f]),
        Paper("Teal", [0xf0fafa, 0xe0f1f1, 0xbfdfdf, 0xcfe4e4], [0x142323, 0x0f1b1b, 0x253b3b, 0x243939]),
        Paper("Berry", [0xfdf3f8, 0xf6e4ee, 0xebc8da, 0xebd5e1], [0x26161f, 0x1d1018, 0x402635, 0x3d2533]),
        Paper("Coffee", [0xf7f0e8, 0xecdfd0, 0xd8c2a8, 0xddccb8], [0x231b15, 0x1a140f, 0x3d2f24, 0x3a2d23]),
        Paper("Stone", [0xf6f5f3, 0xebe9e5, 0xd8d4cd, 0xdcd9d3], [0x222120, 0x1a1918, 0x373533, 0x353331]),
        Paper("Black", [0xf4f4f5, 0xe9e9eb, 0xd5d5d9, 0xd9d9dd], [0x000000, 0x0a0a0b, 0x232326, 0x262629], spot: pair(rgb(0xc4c4ca), rgb(0x000000)))]
    static func named(_ name: String) -> Paper { all.first { $0.name == name } ?? all[0] }
}

enum Theme {
    static var paper = Paper.all[0]
    static var sheet: NSColor { paper.sheet }
    static var side: NSColor { paper.side }
    static var rule: NSColor { paper.rule }  // lines on the rough page
    static var edge: NSColor { paper.edge }
    static let ink = pair(rgb(0x2c2b29), rgb(0xe9e7e4))
    static let soft = pair(rgb(0x6b6863), rgb(0xa5a29d))  // second-level text
    static let hover = pair(rgb(0x37352f, 0.055), rgb(0xffffff, 0.06))
    static let picked = pair(rgb(0x37352f, 0.095), rgb(0xffffff, 0.11))
    static let raised = pair(rgb(0xffffff), rgb(0xffffff, 0.12))  // the chosen one of a few, side by side
    static let onInk = pair(rgb(0xffffff), rgb(0x1f1e1d))  // words on a dark button
    static let secret = pair(rgb(0x8a5800), rgb(0xf0c26a))
    static let good = pair(rgb(0x1a7f4b), rgb(0x5fd39a))
    static let secretFill = pair(rgb(0xfff1d6), rgb(0x3b2f17))

    // A folder's colour, the same one its PDFs use. Lighter on a dark page so it stays readable.
    static func folder(_ text: String) -> NSColor {
        let color = rgb(Int(text.dropFirst(), radix: 16) ?? 0x5b6172)
        return pair(color.blended(withFraction: 0.12, of: .black)!, color.blended(withFraction: 0.42, of: .white)!)
    }
}

extension Color {
    init(_ color: NSColor) { self.init(nsColor: color) }
}
