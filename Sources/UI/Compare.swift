// Helps you pick a transcriber: speak once, and see what each one on this Mac heard.
import SwiftUI

@MainActor final class Comparison: ObservableObject {
    struct Heard: Identifiable {
        let id, name: String
        var text = "", problem = "", seconds: Double?
    }
    enum Phase { case idle, recording, working }
    @Published private(set) var phase = Phase.idle
    @Published private(set) var results: [Heard] = []
    @Published private(set) var problem = ""
    @Published private(set) var level: CGFloat = 0
    private var voice: Voice?, work: Task<Void, Never>?

    /// The models here that know your language.
    static var ready: [Whisper.Model] { Whisper.Model.all.filter { $0.problem == nil } }

    func record() {
        guard phase == .idle else { return }
        let voice = Voice(keeps: true)
        self.voice = voice; phase = .recording; results = []; problem = ""
        work = Task {
            do {
                try await voice.start(onLevel: { [weak self] in self?.level = $0 }, onText: { _ in })
                try await Task.sleep(for: .seconds(60))
                if phase == .recording { finish() }
            } catch {
                if Task.isCancelled { return }
                problem = error.localizedDescription; await voice.cancel(); phase = .idle
            }
        }
    }

    func finish() {
        guard phase == .recording, let voice else { return }
        phase = .working; level = 0
        let opening = work; opening?.cancel()
        work = Task {
            await opening?.value
            do { try await compare(voice) } catch { if !Task.isCancelled { problem = error.localizedDescription; await voice.cancel() } }
            if !Task.isCancelled { phase = .idle; self.voice = nil }
        }
    }

    /// Apple's words come first. The rest take turns, so each time shown is its own.
    func compare(_ voice: Voice) async throws {
        let began = Date(), apple = try await voice.finish()
        guard !apple.isEmpty, let sound = voice.recording else { problem = "Nothing was heard. Please try again."; return }
        results = [Heard(id: "apple", name: "Apple", text: Speech_.clean(apple), seconds: Date().timeIntervalSince(began))]
        for model in Comparison.ready {
            results.append(Heard(id: model.id, name: model.title))
            let began = Date(), place = results.count - 1
            do { results[place].text = Speech_.clean(try await Whisper.transcribe(sound, with: model)) }
            catch { try Task.checkCancellation(); results[place].problem = error.localizedDescription }
            results[place].seconds = Date().timeIntervalSince(began)
        }
    }

    /// Settings closed: stop listening and forget what was said.
    func stop() {
        let voice = voice, work = work
        work?.cancel(); self.voice = nil; self.work = nil; phase = .idle; results = []; level = 0
        if let voice { Task { await work?.value; await voice.cancel() } }
    }
}

struct CompareSection: View {
    @Binding var speech: String
    @StateObject private var comparison = Comparison()
    @AppStorage("whisperModel", store: Pref.store) private var chosen = ""

    var body: some View {
        Section {
            LabeledContent("Say a few sentences") {
                switch comparison.phase {
                case .idle: Button(comparison.results.isEmpty ? "Record" : "Record Again") { comparison.record() }
                case .recording:
                    Orb(state: .listening, size: 24, level: comparison.level, tint: .primary)
                    Button("Done") { comparison.finish() }
                case .working: ProgressView().controlSize(.small)
                }
            }
            if !comparison.problem.isEmpty { Text(comparison.problem).font(.callout).foregroundStyle(.red) }
            ForEach(comparison.results) { heard in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(heard.name + (heard.seconds.map { String(format: " \u{00B7} %.1f seconds", $0) } ?? "")).font(.callout).foregroundStyle(.secondary)
                        if heard.problem.isEmpty { Text(heard.text).textSelection(.enabled) } else { Text(heard.problem).foregroundStyle(.red) }
                    }
                    Spacer()
                    if uses(heard) { Text("In use").foregroundStyle(.secondary) }
                    else if heard.seconds != nil && heard.problem.isEmpty { Button("Use") { use(heard) }.accessibilityLabel("Use \(heard.name)") }
                }
            }
            if Comparison.ready.isEmpty && speech != Service.mac.id {
                LabeledContent("Only Apple is set up so far") { Button("Set Up \(Whisper.suggested.title)") { speech = Service.mac.id } }
            }
        } header: { Text("Which one hears you best?") } footer: {
            Text("Use the names and words that usually come out wrong. Every model you have downloaded writes down the same recording, so you can pick the best. It all stays on this Mac, and the recording isn't saved.")
        }
        .onDisappear { comparison.stop() }
        #if TESTHOOKS
        .task {
            guard let path = ProcessInfo.processInfo.environment["TEST_COMPARE"] else { return }
            let voice = Voice(keeps: true)
            do { try await voice.feed(file: URL(fileURLWithPath: path)); try await comparison.compare(voice) } catch { print("compare:", error.localizedDescription) }
            for heard in comparison.results { print("\(heard.name) | \(heard.seconds ?? -1) | \(heard.problem) | \(heard.text)") }
            print("problem: \(comparison.problem) | in use: \(comparison.results.filter(uses).map(\.name))"); fflush(stdout)
        }
        #endif
    }

    private func uses(_ heard: Comparison.Heard) -> Bool {
        let now = Service.transcriber
        return heard.id == "apple" ? now == nil : now == Service.mac && Whisper.model.id == heard.id
    }
    private func use(_ heard: Comparison.Heard) {
        if heard.id == "apple" { speech = "apple" } else { chosen = heard.id; speech = Service.mac.id }
    }
}
