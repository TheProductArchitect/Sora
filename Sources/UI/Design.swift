// Design tokens taken from Cecilia's Notes: colours and the pressable style.
import SwiftUI

extension Color {
    init(hex: UInt) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

struct Theme {
    let surface, foreground, muted, recessive, faint, hairline: Color
    static let light = Theme(surface: Color(hex: 0xF2F2F0), foreground: Color(hex: 0x1D1D1B), muted: Color(hex: 0x555555),
                             recessive: Color(hex: 0x8A8A87), faint: Color(hex: 0xBBBBBB), hairline: .black.opacity(0.08))
    static let midnight = Theme(surface: Color(hex: 0x1C1C1A), foreground: Color(hex: 0xF5F5F2), muted: Color(hex: 0xA4A4A2),
                                recessive: Color(hex: 0x8E8E8A), faint: Color(hex: 0x5E5E5C), hairline: .white.opacity(0.10))
}

struct Pressable: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(reduceMotion ? nil : .interactiveSpring(response: 0.15, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

struct Eyebrow: View {
    let text: String, color: Color
    var body: some View { Text(text).font(.system(size: 9)).tracking(0.8).textCase(.uppercase).foregroundStyle(color) }
}
