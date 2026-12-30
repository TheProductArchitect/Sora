// The pill shown while you speak and while Wilma thinks.
import SwiftUI

@MainActor final class HUDModel: ObservableObject {
    @Published var state = OrbState.idle
    @Published var text = ""
    @Published var level: CGFloat = 0
    @Published var hint = ""
}

struct HUDView: View {
    @ObservedObject var model: HUDModel
    @Environment(\.colorScheme) private var scheme
    @AppStorage("accent") private var accentName = "mono"
    @AppStorage("glass") private var glass = true
    @AppStorage("pillPosition") private var position = "bottom"

    var body: some View {
        let theme = scheme == .dark ? Theme.midnight : Theme.light
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        HStack(spacing: 10) {
            Orb(state: model.state, size: 40, level: model.level, tint: Pref.accent(accentName) ?? theme.foreground)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.text).font(.system(size: 13, weight: .medium)).foregroundStyle(theme.muted)
                    .lineLimit(3).truncationMode(.head).fixedSize(horizontal: false, vertical: true)
                if !model.hint.isEmpty { Eyebrow(text: model.hint, color: theme.recessive) }
            }
        }
        .padding(.leading, 8).padding(.trailing, 20).padding(.vertical, 6).frame(minHeight: 52)
        .background(theme.surface.opacity(glass ? 0.72 : 1), in: shape).glassEffect(glass ? .regular : .identity, in: shape)
        .overlay(shape.strokeBorder(theme.hairline, lineWidth: 0.5))
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: position == "top" ? .top : .bottom)
    }
}
