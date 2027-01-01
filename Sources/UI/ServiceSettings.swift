// Settings for other AI services, and for how speech becomes text.
import AppKit
import SwiftUI

/// One service's address, key and model. Give it an identity per service so the fields start afresh.
private struct ServiceFields: View {
    let service: Service
    let speaking: Bool
    var changed: () -> Void
    @State private var key = ""
    @State private var saved = false
    @State private var model = ""
    @State private var address = ""
    @State private var pictures = false
    @State private var found: [String] = []
    @State private var status = ""
    @State private var busy = false

    var body: some View {
        if service.editable {
            TextField("Address", text: $address, prompt: Text(service.home.isEmpty ? "https://example.com/v1" : service.home))
                .onChange(of: address) { store(address, "address."); found = []; status = "" }
        }
        if !service.keyPage.isEmpty || service.editable {
            LabeledContent("Key") {
                if saved {
                    Text("Saved in your Keychain").foregroundStyle(.secondary)
                    Button("Remove") { if service.save(key: "") { saved = false; found = []; status = ""; changed() } }
                } else {
                    SecureField("Key", text: $key, prompt: Text(service.editable ? "Only if it needs one" : "Paste your key")).labelsHidden().onSubmit(save)
                    Button("Save", action: save).disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            if !saved, let page = URL(string: service.keyPage), !service.keyPage.isEmpty { Link("Get a key from \(service.name)", destination: page) }
        }
        if !speaking || service.editable {
            LabeledContent("Model") {
                TextField("Model", text: $model, prompt: Text(speaking ? service.speech : "Type a name, or find one")).labelsHidden()
                    .onChange(of: model) { store(model, "model."); pictures = service.seesPictures }
                if !speaking {
                    if found.isEmpty { Button(busy ? "Looking…" : "Find") { Task { await find() } }.disabled(busy) }
                    else { Menu("Choose") { ForEach(found, id: \.self) { name in Button(name) { model = name } } }.fixedSize() }
                }
            }
        }
        if !speaking {
            Toggle("This model can see pictures", isOn: Binding { pictures } set: { pictures = $0; Pref.store.set($0, forKey: "pictures." + service.id) })
        }
        if !status.isEmpty { Text(status).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
    }

    init(service: Service, speaking: Bool = false, changed: @escaping () -> Void) {
        self.service = service; self.speaking = speaking; self.changed = changed
        _address = State(initialValue: service.editable ? Pref.text("address." + service.id) : "")
        _model = State(initialValue: service.model)
        _saved = State(initialValue: !service.key.isEmpty)
        _pictures = State(initialValue: service.seesPictures)
    }

    private func store(_ text: String, _ name: String) { Pref.store.set(text.trimmingCharacters(in: .whitespaces), forKey: name + service.id); changed() }
    private func save() {
        if service.save(key: key) { saved = true; key = ""; status = ""; changed() } else { status = "The Keychain didn't accept the key. Unlock it and try again." }
    }
    private func find() async {
        busy = true; status = ""; defer { busy = false }
        do { found = try await service.models(); if found.isEmpty { status = "\(service.called) listed no models. Type a name instead." } }
        catch { status = error.localizedDescription }
    }
}

/// Who answers, worked out in one place so the settings and the menu always say what really happens.
@MainActor enum Assistant {
    static var claudeInstalled: Bool { FileManager.default.isExecutableFile(atPath: claudePath) }
    static func title(_ choice: String) -> String {
        if choice == "auto" { return "Automatic" }
        if let alias = claudeModels[choice] { return "Claude " + alias.capitalized }
        if let service = Service.answers.first(where: { "service:" + $0.id == choice }) { return service.name + (service.model.isEmpty ? "" : " \u{00B7} " + service.model) }
        return choice
    }
    /// What answers right now, and why. `locals` is nil when Ollama isn't running.
    static func now(_ choice: String, locals: [String]?) -> (who: String, why: String) {
        let local = Pref.localModel, sent = "Your request and a picture of the window go to Anthropic."
        let here = local.isEmpty ? "Nothing yet" : local + ", on this Mac"
        let stays = local.isEmpty ? "Choose a local model below." : locals == nil ? "Ollama isn't running. Open it first." : "Nothing leaves this Mac."
        if let service = Service.picked(choice) {
            if let problem = service.problem() { return ("Nothing yet", problem) }
            return (title(choice), service.isLocal ? "Nothing leaves this Mac." : "Your request and a picture of the window, or the words on it, go to \(service.called).")
        }
        if choice == "auto" {
            if Pref.localOnly || !claudeInstalled { return (here, stays) }
            return ("Claude Sonnet", sent + (local.isEmpty ? "" : " If Claude can't answer, \(local) on this Mac does."))
        }
        if claudeModels[choice] != nil {
            if Pref.localOnly { return (here, "Claude is off, so your local model answers. " + stays) }
            return claudeInstalled ? (title(choice), sent) : ("Nothing yet", "Claude Code isn't installed on this Mac.")
        }
        if let locals, !locals.contains(choice) { return (here, "\(choice) is no longer in Ollama. " + stays) }
        return (choice + ", on this Mac", locals == nil ? "Ollama isn't running. Open it first." : "Nothing leaves this Mac.")
    }
}

/// The first thing on each page: what is in use right now.
private struct InUse: View {
    let who, why: String
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Using now").font(.callout).foregroundStyle(.secondary)
            Text(who).font(.title3.weight(.semibold))
            Text(why).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2).accessibilityElement(children: .combine)
    }
}

struct AssistantSettings: View {
    var changed: () -> Void
    var chooseLocal: () -> Void
    @AppStorage("model", store: Pref.store) private var choice = "auto"
    @AppStorage("localModel", store: Pref.store) private var local = ""
    @AppStorage("localOnly", store: Pref.store) private var localOnly = true
    @AppStorage("otherCloud", store: Pref.store) private var allowed = false
    @AppStorage("assistantName", store: Pref.store) private var name = ""
    @State private var locals: [String]?
    @State private var adding = Pref.text("openSetup")      // the service being set up, if any
    @State private var refresh = 0                          // keys and models are kept outside this page
    private var service: Service? { Service.answers.first { $0.id == adding } }
    private var ready: [Service] { Service.answers.filter { $0.problem() == nil } }

    var body: some View {
        let now = Assistant.now(choice, locals: locals), _ = refresh
        Form {
            Section {
                InUse(who: now.who, why: now.why)
                Picker("Answers come from", selection: $choice) {
                    Text("Automatic").tag("auto")
                    Section("On this Mac") { ForEach(shownLocals, id: \.self) { Text($0).tag($0) } }
                    Section("Claude") { ForEach(["claude-sonnet", "claude-haiku", "claude-opus"], id: \.self) { Text(Assistant.title($0)).tag($0) } }
                    if !shownServices.isEmpty { Section("Other services") { ForEach(shownServices) { Text(Assistant.title("service:" + $0.id)).tag("service:" + $0.id) } } }
                }
                LabeledContent("Local model") {
                    Text(local.isEmpty ? "None" : local).foregroundStyle(.secondary)
                    Button("Change\u{2026}", action: chooseLocal)
                }
                Toggle("Allow Claude", isOn: Binding { !localOnly } set: { localOnly = !$0 })
            } header: { Text("Answers your questions and writes for you") } footer: {
                Text("Automatic uses Claude Sonnet if you allow Claude and have Claude Code, and your local model otherwise. This doesn't change who transcribes your voice.")
            }
            Section {
                TextField("Name", text: $name, prompt: Text("Wilma"))
            } footer: { Text("Call your assistant whatever you like. Leave it empty for Wilma. macOS still lists the app as Wilma, for example when it asks for permission.") }
            Section {
                Picker("Set up", selection: $adding) {
                    Text("Choose a service").tag("")
                    ForEach(Service.answers) { one in Text(one.name + (one.problem() == nil ? " \u{00B7} ready" : "")).tag(one.id) }
                }
                if let service {
                    if !service.isLocal && service.url != nil { Toggle("Allow other cloud services", isOn: $allowed) }
                    ServiceFields(service: service) { refresh += 1 }.id(service.id)
                    if choice == "service:" + service.id { Text("In use").foregroundStyle(.secondary) }
                    else if service.problem() == nil { Button("Use \(service.name) for Answers") { choice = "service:" + service.id } }
                }
            } header: { Text("Add another service (optional)") } footer: { Text(note) }
        }
        .formStyle(.grouped)
        .task { while !Task.isCancelled { locals = await Ollama.installed()?.map(\.name); try? await Task.sleep(for: .seconds(5)) } }
        .onAppear(perform: openUnfinished)
        .onChange(of: choice) { changed(); openUnfinished() }
        .onChange(of: localOnly) { changed() }
    }

    /// If the chosen service still needs something, show where to add it.
    private func openUnfinished() { if let picked = Service.picked(choice), picked.problem() != nil { adding = picked.id } }

    /// Whatever is chosen stays in the list, even if it isn't available at the moment.
    private var shownLocals: [String] {
        let found = locals ?? (local.isEmpty ? [] : [local])
        return choice == "auto" || claudeModels[choice] != nil || choice.hasPrefix("service:") || found.contains(choice) ? found : found + [choice]
    }
    private var shownServices: [Service] { Service.answers.filter { $0.problem() == nil || "service:" + $0.id == choice } }

    private var note: String {
        guard let service else { return "Only needed if you want answers from OpenAI, DeepSeek, Gemini or others, with your own key." }
        let pictures = " If a model can't see pictures, \(Pref.called) reads the words on your screen and sends those."
        return switch service.id {
        case "lmstudio": "Runs on this Mac. In LM Studio, load a model and start its server first." + pictures
        case "custom": "Any service that works like OpenAI's. It has to use https, unless it runs on this Mac." + pictures
        default: "Your request and a picture of the window, or the words on it, go to \(service.name) under its own terms. It charges you for what you use." + pictures
        }
    }
}

/// Getting whisper.cpp and a model for it.
private struct ModelFields: View {
    var changed: () -> Void
    @AppStorage("whisperModel", store: Pref.store) private var chosen = ""
    @AppStorage("language", store: Pref.store) private var language = ""
    @State private var installed = Whisper.model.program != nil
    @State private var here = false
    @State private var progress: Double?
    @State private var status = ""
    @State private var download: Task<Void, Never>?
    /// An older whisper.cpp has Whisper but not Parakeet.
    private var command: String { Whisper.Model.all.contains { $0.program != nil } ? "brew upgrade whisper-cpp" : "brew install whisper-cpp" }

    var body: some View {
        if !installed {
            LabeledContent("Paste this into Terminal first") {
                Text(command).font(.callout.monospaced()).textSelection(.enabled)
                Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(command, forType: .string) }
            }
            // Notices it being installed while this is showing.
            .task { while !installed && !Task.isCancelled { try? await Task.sleep(for: .seconds(2)); installed = Whisper.model.program != nil } }
        }
        LabeledContent(Whisper.model.detail) {
            if let progress {
                ProgressView(value: progress).frame(width: 120)
                Button("Stop") { download?.cancel() }
            } else if here {
                Text("Ready").foregroundStyle(.secondary)
                Button("Remove") { try? FileManager.default.removeItem(at: Whisper.model.file); here = Whisper.model.here; changed() }
            } else {
                Button("Download", action: get)
            }
        }
        .task(id: chosen + "|" + language) { here = Whisper.model.here; installed = Whisper.model.program != nil; status = "" }
        if !Whisper.model.knows(Voice.spoken) { Text("\(Whisper.model.title) doesn't know the language you chose below. Until you pick a Whisper model, you get Apple's words.").font(.callout).foregroundStyle(.red) }
        if !status.isEmpty { Text(status).font(.callout).foregroundStyle(.red) }
    }

    private func get() {
        let model = Whisper.model
        progress = 0; status = ""
        download = Task {
            do { try await Whisper.download(model) { if progress != nil { progress = $0 } } }
            catch { if !Task.isCancelled { status = error.localizedDescription } }
            progress = nil; here = Whisper.model.here
            // Keeps the one you waited for, even if you never touched the list.
            if here && chosen.isEmpty { chosen = model.id }
            changed()
        }
    }
}

/// Which microphone to use. Kept up to date as they come and go.
private struct MicrophoneSection: View {
    @AppStorage("microphone", store: Pref.store) private var chosen = ""
    @AppStorage("microphoneName", store: Pref.store) private var name = ""
    @State private var connected = Microphone.connected
    @State private var standard = Microphone.standard

    var body: some View {
        Section {
            Picker("Microphone", selection: Binding { chosen } set: { id in Microphone.choose(connected.first { $0.id == id }) }) {
                Text("Same as this Mac" + (standard.map { " (\($0.name))" } ?? "")).tag("")
                ForEach(connected) { Text($0.name).tag($0.id) }
                if missing { Text(name + " (not connected)").tag(chosen) }
            }
            if connected.isEmpty { Text("No microphone is connected.").font(.callout).foregroundStyle(.red) }
            else if missing { Text("\(name) isn't connected, so \(Pref.called) is using \(standard?.name ?? "another microphone").").font(.callout).foregroundStyle(.secondary) }
        } footer: { Text("If you connect or disconnect one while you talk, \(Pref.called) switches and carries on.") }
        .onReceive(NotificationCenter.default.publisher(for: Microphone.changed).receive(on: RunLoop.main)) { _ in connected = Microphone.connected; standard = Microphone.standard }
        .onAppear { Microphone.watch(); connected = Microphone.connected; standard = Microphone.standard }
    }
    private var missing: Bool { !chosen.isEmpty && !connected.contains { $0.id == chosen } }
}

struct TranscriptionSettings: View {
    var getLanguage: () async -> String?
    @AppStorage("language", store: Pref.store) private var language = ""
    @AppStorage("speech", store: Pref.store) private var speech = "apple"
    @AppStorage("whisperModel", store: Pref.store) private var model = ""
    @AppStorage("otherCloud", store: Pref.store) private var allowed = false
    @State private var languages: [(id: String, name: String)] = []
    @State private var status = ""
    @State private var refresh = 0
    private var service: Service? { Service.transcribers.first { $0.id == speech } }

    /// One list for everything: "apple", "mac:" and a model, or a service.
    private var choice: Binding<String> {
        Binding { speech == Service.mac.id ? "mac:" + Whisper.model.id : speech } set: { new in
            if new.hasPrefix("mac:") { model = String(new.dropFirst(4)); speech = Service.mac.id } else { speech = new }
        }
    }

    var body: some View {
        let now = Service.nowTranscribing, _ = refresh
        Form {
            Section {
                InUse(who: now.who, why: now.why)
                Picker("Transcribed by", selection: choice) {
                    Section("On this Mac") {
                        Text("Apple \u{00B7} built in").tag("apple")
                        ForEach(Whisper.Model.all) { Text(name($0)).tag("mac:" + $0.id) }
                    }
                    Section("Online, with your own key") { ForEach(Service.transcribers.filter { !$0.keyPage.isEmpty }) { Text($0.speech.hasPrefix("whisper-large") ? "\($0.name) (Whisper)" : $0.name).tag($0.id) } }
                    Section("Advanced") { Text(Service.whisper.name).tag(Service.whisper.id) }
                }
                if let service {
                    if !service.isLocal && !allowed { Toggle("Allow other cloud services", isOn: $allowed) }
                    if service == Service.mac { ModelFields { refresh += 1 } } else { ServiceFields(service: service, speaking: true) { refresh += 1 }.id(service.id) }
                }
            } header: { Text("Turns your voice into text") } footer: { Text(note) }
            MicrophoneSection()
            CompareSection(speech: $speech)
            Section {
                Picker("I speak", selection: $language) {
                    Text("Same as this Mac").tag("")
                    ForEach(languages, id: \.id) { Text($0.name).tag($0.id) }
                }
                if !status.isEmpty { Text(status).font(.callout).foregroundStyle(.secondary) }
            } header: { Text("Language") } footer: { Text("Apple's model for a new language is downloaded once.") }
        }
        .formStyle(.grouped)
        .task { languages = await Voice.languages() }
        .onChange(of: language) {
            status = "Getting this language ready\u{2026}"
            Task { status = await getLanguage() ?? "Ready." }
        }
    }

    private func name(_ model: Whisper.Model) -> String {
        model.title + " \u{00B7} " + (model.here ? "downloaded" : "\(model.megabytes) MB") + (model.id == Whisper.suggested.id ? " \u{00B7} suggested" : "")
    }

    private var note: String {
        let apart = "This doesn't change who answers your questions."
        guard let service, service != Service.mac else { return apart }
        let after = "You see Apple's words while you speak, and get those if it can't be reached. The names in You are sent as spelling hints. " + apart
        if service == Service.whisper { return "Works with any server that has OpenAI's audio/transcriptions address, such as whisper.cpp started with --inference-path /v1/audio/transcriptions. " + after }
        return "It charges you for each recording, and \(Pref.called) can't hide secrets you say out loud. The same \(service.name) key works for Assistant. " + after
    }
}
