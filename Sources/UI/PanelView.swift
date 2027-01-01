import SwiftUI

struct Turn: Identifiable { let id = UUID(); let question: String; var answer = ""; var note = ""; var searched: [String] = []; var sources: [URL] = []; var context = ""; var proposed: [String] = [] }

@MainActor final class ChatModel: ObservableObject {
    @Published var turns: [Turn] = []
    @Published var busy = false
    @Published var modelName = ""
    @Published var needsPermission = false
    var ask: (String) -> Void = { _ in }
    var decide: (Bool) -> Void = { _ in }
    var stop: () -> Void = {}
    var close: () -> Void = {}
}

struct PanelView: View {
    @ObservedObject var model: ChatModel
    var solid = false
    @Environment(\.colorScheme) private var scheme
    @AppStorage("textSize") private var textSize = 15.0
    @AppStorage("accent") private var accentName = "mono"
    @AppStorage("glass") private var glass = true
    @State private var draft = ""
    @ObservedObject private var clip = Clip.shared
    @FocusState private var typing: Bool
    private var theme: Theme { scheme == .dark ? .midnight : .light }
    private var accent: Color { Pref.accent(accentName) ?? .accentColor }
    private var tint: Color { Pref.accent(accentName) ?? theme.foreground }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        chat
            .background(theme.surface.opacity(solid || !glass ? 1 : 0.72), in: shape)
            .glassEffect(glass ? .regular : .identity, in: shape)
            .overlay(shape.strokeBorder(theme.hairline, lineWidth: 0.5))
    }

    private var chat: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                Orb(state: model.busy ? .thinking : .idle, size: 40, tint: tint)
                VStack(alignment: .leading, spacing: 4) {
                    Eyebrow(text: Date().formatted(.dateTime.weekday(.wide).day().month(.wide)), color: theme.recessive)
                    Text(Pref.called(name).lowercased()).font(.system(size: 22, weight: .heavy)).tracking(-0.5).foregroundStyle(theme.foreground).lineLimit(1).minimumScaleFactor(0.6)
                }
                Spacer()
                Button("done") { model.close() }.buttonStyle(Pressable())
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(accent)
            }
            .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 12)
            rule
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if model.needsPermission { permission }
                        ForEach(model.turns) { turn in turnView(turn) }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(.horizontal, 24).padding(.vertical, 18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: model.turns.last?.answer) { proxy.scrollTo("end") }
                .onChange(of: model.turns.count) { proxy.scrollTo("end") }
            }
            footer
            rule
            input
        }
    }

    @AppStorage("assistantName", store: Pref.store) private var name = ""
    private var rule: some View { Rectangle().fill(theme.hairline).frame(height: 0.5) }

    private func turnView(_ turn: Turn) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(turn.question).font(.system(size: textSize, weight: .semibold)).foregroundStyle(theme.foreground)
                .copies(turn.question == "your dictation" ? turn.answer : turn.question)
            Text(turn.answer.isEmpty ? "…" : turn.answer)
                .font(.system(size: textSize)).lineSpacing(3).copies(turn.answer)
                .foregroundStyle(turn.answer.isEmpty ? theme.faint : theme.muted)
            if !turn.proposed.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Eyebrow(text: "send this to duckduckgo?", color: theme.recessive)
                    ForEach(turn.proposed, id: \.self) { Text($0).font(.system(size: 13, design: .monospaced)).foregroundStyle(theme.foreground).textSelection(.enabled) }
                    HStack(spacing: 8) { capsule("search") { model.decide(true) }; capsule("don't search") { model.decide(false) } }
                }
            }
            if !turn.searched.isEmpty { Eyebrow(text: "searched: " + turn.searched.joined(separator: " \u{00B7} "), color: theme.recessive) }
            if !turn.sources.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Eyebrow(text: "sources", color: theme.recessive)
                    ForEach(Array(turn.sources.enumerated()), id: \.offset) { index, url in
                        capsule("\(index + 1)  \(url.host ?? "")") { NSWorkspace.shared.open(url) }.help(url.absoluteString)
                    }
                }
            }
            if !turn.note.isEmpty { Text(turn.note).font(.system(size: 12).italic()).foregroundStyle(accent) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var permission: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("turn on screen recording for Wilma, then ask again.").font(.system(size: 13).italic()).foregroundStyle(theme.muted)
            Button("open settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
            }.buttonStyle(Pressable()).foregroundStyle(accent)
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Eyebrow(text: model.modelName, color: theme.recessive)
            Spacer()
            if model.busy {
                capsule("stop") { model.stop() }
                if clip.showing { Eyebrow(text: "copied", color: theme.recessive) }
            } else if let answer = model.turns.last?.answer, !answer.isEmpty {
                capsule(clip.showing ? "copied" : "copy") { clip.copy(answer) }
            }
        }
        .padding(.horizontal, 24).padding(.bottom, 10)
    }

    private func capsule(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.system(size: 11)).foregroundStyle(theme.muted).padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().strokeBorder(theme.hairline, lineWidth: 0.5)).contentShape(Capsule())
        }.buttonStyle(Pressable())
    }

    private var input: some View {
        HStack(spacing: 8) {
            TextField("ask a follow-up", text: $draft).textFieldStyle(.plain).font(.system(size: 14))
                .focused($typing).onSubmit(send)
            Button(action: send) {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 22))
                    .foregroundStyle(draft.isEmpty || model.busy ? theme.faint : accent)
            }.buttonStyle(Pressable()).disabled(draft.isEmpty || model.busy)
        }
        .padding(.horizontal, 24).padding(.vertical, 14)
    }

    private func send() {
        let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !model.busy else { return }
        draft = ""; model.ask(question)
    }
}
