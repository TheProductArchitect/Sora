// Choosing the model that answers on this Mac: one you already have, a download, any other from ollama.com, or none.
import AppKit
import SwiftUI

/// A model Ollama can download. All of these can see a screenshot. Models that can't are given the words on it.
struct ModelOffer: Identifiable {
    let id, title, detail: String, gigabytes, memory: Int
    static let all = [
        ModelOffer(id: "qwen3.5:4b", title: "Small", detail: "Quickest to download. Good for short replies and summaries.", gigabytes: 4, memory: 8),
        ModelOffer(id: "qwen3.5:9b", title: "Medium", detail: "Better answers, a little slower.", gigabytes: 8, memory: 16),
        ModelOffer(id: "qwen3.6:35b", title: "Large", detail: "The best answers. A very big download.", gigabytes: 23, memory: 32),
    ]
    /// Never the large one: people can choose that for themselves.
    static func recommended(memory: Int) -> String { memory >= 16 ? "qwen3.5:9b" : "qwen3.5:4b" }

    func problem(memory have: Int, free: Int) -> String? {
        if have < memory { return "Needs \(memory) GB of memory. This Mac has \(have) GB." }
        if free < gigabytes + 5 { return "Not enough free space. This Mac has \(free) GB left." }
        return nil
    }
}

@MainActor final class PickerModel: ObservableObject {
    enum Phase: Equatable { case checking, noOllama(installed: Bool), ready, downloading }
    @Published var phase = Phase.checking
    @Published var installed: [Ollama.Local] = []
    @Published var selected = ""
    @Published var other = ""          // a model typed in by name
    static let typed = "(typed)"
    var name: String { selected == Self.typed ? other.trimmingCharacters(in: .whitespaces) : selected }
    @Published var progress = 0.0
    @Published var error = ""
    /// Called with the chosen model once it is ready to use.
    var chosen: (String) -> Void = { _ in }
    private var download: Task<Void, Never>?

    let memory = Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded())
    var free: Int {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let bytes = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        return Int((bytes ?? 0) / 1_000_000_000)
    }
    var ollamaApp: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.electron.ollama") }
    var offers: [ModelOffer] { ModelOffer.all.filter { offer in !installed.contains { $0.name == offer.id } } }

    /// False when nothing is picked, or this Mac has no room for it.
    var usable: Bool {
        // Ollama's "cloud" models don't run on this Mac.
        if selected == Self.typed { return !name.isEmpty && !name.hasSuffix("cloud") }
        guard let offer = offers.first(where: { $0.id == selected }) else { return !selected.isEmpty }
        return offer.problem(memory: memory, free: free) == nil
    }

    func refresh() async {
        if phase == .downloading { return }
        let result = await Ollama.installed()
        // Stopping a download or closing the window cuts this check short, which says nothing about Ollama.
        if Task.isCancelled { return }
        guard let found = result else {
            if phase != .downloading { phase = .noOllama(installed: ollamaApp != nil) }
            return
        }
        if phase == .downloading { return }
        installed = found; phase = .ready
        let choices = found.map(\.name) + offers.map(\.id) + [Self.typed]
        if !choices.contains(selected) {
            selected = found.first { $0.name == Pref.localModel }?.name ?? found.first?.name ?? ModelOffer.recommended(memory: memory)
        }
    }

    func use() {
        error = ""
        let name = name.contains(":") ? name : name + ":latest"   // the full name Ollama lists it under
        if installed.contains(where: { $0.name == name }) { return chosen(name) }
        phase = .downloading; progress = 0
        download = Task {
            do {
                try await Ollama.pull(name) { [weak self] in self?.progress = $0 }
                try Task.checkCancellation()
                phase = .ready
                await refresh()
                guard installed.contains(where: { $0.name == name }) else { throw Failure(errorDescription: "\(name) can't answer questions on this Mac.") }
                chosen(name)
            } catch {
                phase = .ready
                // Stopping is not a failure. Ollama keeps what it has, so starting again carries on.
                if !Task.isCancelled { self.error = "The download stopped. " + error.localizedDescription }
                await refresh()
            }
        }
    }
    func stop() { download?.cancel() }
}

struct ModelPicker: View {
    @ObservedObject var model: PickerModel
    var skip: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Choose a model").font(.title2.weight(.semibold))
            Text("It answers questions about your screen and writes for you, all on this Mac. Dictation works without one.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            switch model.phase {
            case .checking: ProgressView().frame(maxWidth: .infinity, minHeight: 160)
            case .noOllama(let installed): noOllama(installed)
            case .ready, .downloading: list.disabled(model.phase == .downloading)
            }
            if model.phase == .downloading {
                ProgressView(value: model.progress) { Text("Downloading \(model.name)") } currentValueLabel: { Text("\(Int(model.progress * 100))%").monospacedDigit() }
            }
            if !model.error.isEmpty { Text(model.error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("Just Dictation", action: skip).disabled(model.phase == .downloading)
                Spacer()
                if model.phase == .downloading { Button("Stop") { model.stop() } }
                if model.phase == .ready {
                    Button(model.installed.contains { $0.name == model.selected } ? "Use This Model" : "Download and Use") { model.use() }
                        .keyboardShortcut(.defaultAction).disabled(!model.usable)
                }
            }
        }
        .padding(22).frame(width: 460)
        // Notices Ollama being opened or installed while this is showing.
        .task { while !Task.isCancelled { await model.refresh(); try? await Task.sleep(for: .seconds(3)) } }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.installed.isEmpty {
                Text("Already on this Mac").font(.headline)
                ForEach(model.installed) { row($0.name, $0.name, "\(Self.size($0.bytes)). No download needed." + ($0.vision ? "" : " Reads the words on your screen, not pictures."), nil) }
            }
            if !model.offers.isEmpty {
                Text(model.installed.isEmpty ? "Download one" : "Or download another").font(.headline).padding(.top, model.installed.isEmpty ? 0 : 6)
                ForEach(model.offers) { offer in
                    let best = model.installed.isEmpty && offer.id == ModelOffer.recommended(memory: model.memory)
                    row(offer.id, "\(offer.title) \u{00B7} about \(offer.gigabytes) GB" + (best ? " \u{00B7} suggested for this Mac" : ""),
                        "\(offer.detail) (\(offer.id))", offer.problem(memory: model.memory, free: model.free))
                }
            }
            row(PickerModel.typed, "Any other open model", "Type its name from ollama.com/library.", nil)
            if model.selected == PickerModel.typed {
                TextField("Model name", text: $model.other, prompt: Text("gemma3:4b or deepseek-r1:8b")).textFieldStyle(.roundedBorder).labelsHidden()
                if model.name.hasSuffix("cloud") { Text("That one runs in Ollama's cloud, not on this Mac.").font(.callout).foregroundStyle(.red) }
            }
        }
    }

    private func row(_ id: String, _ title: String, _ detail: String, _ problem: String?) -> some View {
        Button { model.selected = id } label: {
            HStack(spacing: 10) {
                Image(systemName: model.selected == id ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(model.selected == id ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(problem ?? detail).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(10).contentShape(Rectangle())
            .background(.quaternary.opacity(model.selected == id ? 0.9 : 0.4), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain).disabled(problem != nil).opacity(problem == nil ? 1 : 0.5)
        .accessibilityAddTraits(model.selected == id ? .isSelected : [])
    }

    private func noOllama(_ installed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(installed ? "Ollama isn't running" : "You need Ollama first").font(.headline)
            Text(installed ? "Open it and your models will appear here." : "It's a free app that runs models on your Mac. Install and open it, then come back here.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button(installed ? "Open Ollama" : "Get Ollama") {
                NSWorkspace.shared.open(installed ? model.ollamaApp ?? Self.website : Self.website)
            }.keyboardShortcut(.defaultAction)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    }
    private static let website = URL(string: "https://ollama.com/download")!
    private static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}
