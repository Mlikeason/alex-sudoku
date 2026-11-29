import SwiftUI

private extension Color {
    init(rgb: UInt32) {
        self.init(red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }
}

struct PlayStyle: Equatable {
    let field, board, ink, line, accent, highlight, face, error: Color

    init(_ level: Level, _ scheme: ColorScheme) {
        typealias Colors = (UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32)
        let c: Colors
        switch (level, scheme == .dark) {
        case (.easy, _):      c = (0xFFF2CB, 0xFFF8E3, 0x453715, 0xAD955F, 0x81550D, 0xF6DC85, 0xF7CF6B, 0x9F234C)
        case (.medium, false): c = (0xD8EDDC, 0xF6FFF0, 0x143E37, 0x447E6B, 0x125039, 0xAAD2B0, 0x94BF87, 0xA11946)
        case (.medium, true):  c = (0x183D35, 0x17322E, 0xE6F9D9, 0x78A58F, 0x85DAC0, 0x35624D, 0x94BF87, 0xFFA4B2)
        // 方向 1：墨蓝配金，跟随系统深浅色。
        case (.hard, false):  c = (0x1E2B48, 0x243552, 0xF3E6C4, 0xC9A046, 0xF0C056, 0x4A3C18, 0xE0B14A, 0xFF8AA0)
        case (.hard, true):   c = (0x0C0503, 0x141018, 0xFFE8B0, 0xD4A03A, 0xFFB040, 0x3A2A10, 0xFFC14D, 0xFFA4B2)
        }
        (field, board, ink, line) = (Color(rgb: c.0), Color(rgb: c.1), Color(rgb: c.2), Color(rgb: c.3))
        (accent, highlight, face, error) = (Color(rgb: c.4), Color(rgb: c.5), Color(rgb: c.6), Color(rgb: c.7))
    }

    static func drawer(_ scheme: ColorScheme) -> PlayStyle {
        if scheme == .dark {
            return PlayStyle(
                field: Color(rgb: 0x171412),
                board: Color(rgb: 0x231F1B),
                ink: Color(rgb: 0xF3E6C4),
                line: Color(rgb: 0x8C7340),
                accent: Color(rgb: 0xF0C056),
                highlight: Color(rgb: 0x3A2E18),
                face: Color(rgb: 0xE0B14A),
                error: Color(rgb: 0xFF8AA0)
            )
        }
        return PlayStyle(.easy, .light)
    }

    private init(field: Color, board: Color, ink: Color, line: Color, accent: Color, highlight: Color, face: Color, error: Color) {
        self.field = field; self.board = board; self.ink = ink; self.line = line
        self.accent = accent; self.highlight = highlight; self.face = face; self.error = error
    }
}

// Tilted enamel tokens with a quiet, upward-looking expression.
struct LevelMark: View {
    let level: Level
    let color: Color
    var body: some View {
        Canvas { ctx, size in
            let unit = min(size.width, size.height) / 48
            ctx.translateBy(x: size.width / 2, y: size.height / 2)
            ctx.scaleBy(x: unit, y: unit)
            ctx.rotate(by: .degrees(level == .easy ? -24 : level == .medium ? 22 : -35))
            let ink = Color.black.opacity(level == .hard ? 0.84 : 0.55)
            let rim = Path(ellipseIn: CGRect(x: -17, y: -20, width: 36, height: 41))
            ctx.fill(rim, with: .color(ink))
            let face = Path(ellipseIn: CGRect(x: -19, y: -21, width: 33, height: 39))
            ctx.fill(face, with: .color(color))
            ctx.stroke(face, with: .color(ink), lineWidth: 2.4)
            for x in [-5.0, 3.0] {
                let h: Double = level == .medium ? 6 : 8
                ctx.fill(Path(roundedRect: CGRect(x: x, y: -10, width: 3.7, height: h), cornerRadius: 2), with: .color(ink))
            }
        }.accessibilityHidden(true)
    }
}

struct KeyStyle: ButtonStyle {
    let style: PlayStyle
    var locked = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(locked ? style.accent : style.board, in: RoundedRectangle(cornerRadius: 13))
            .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(locked ? style.ink.opacity(0.6) : style.line.opacity(0.7), lineWidth: locked ? 1.5 : 1) }
            .background { RoundedRectangle(cornerRadius: 13).fill(style.line.opacity(0.65)).offset(y: configuration.isPressed || locked ? 0 : 3) }
            .offset(y: (configuration.isPressed || locked) && !reduceMotion ? 2 : 0)
    }
}
