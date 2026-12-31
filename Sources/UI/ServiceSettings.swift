// Settings for other AI services, and for how speech becomes text.
import AppKit
import SwiftUI

/// One service's address, key and model. Give it an identity per service so the fields start afresh.
private struct ServiceFields: View {
    let service: Service
    let speaking: Bool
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
                    Button("Remove") { if service.save(key: "") { saved = false; found = []; status = "" } }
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

    init(service: Service, speaking: Bool = false) {
        self.service = service; self.speaking = speaking
        _address = State(initialValue: service.editable ? Pref.text("address." + service.id) : "")
        _model = State(initialValue: service.model)
        _saved = State(initialValue: !service.key.isEmpty)
        _pictures = State(initialValue: service.seesPictures)
    }

    private func store(_ text: String, _ name: String) { Pref.store.set(text.trimmingCharacters(in: .whitespaces), forKey: name + service.id) }
    private func save() {
        if service.save(key: key) { saved = true; key = ""; status = "" } else { status = "The Keychain didn't accept the key. Unlock it and try again." }
    }
    private func find() async {
        busy = true; status = ""; defer { busy = false }
        do { found = try await service.models(); if found.isEmpty { status = "\(service.called) listed no models. Type a name instead." } }
        catch { status = error.localizedDescription }
    }
}

struct ModelSettings: View {
    @AppStorage("otherCloud", store: Pref.store) private var allowed = false
    @AppStorage("serviceShown", store: Pref.store) private var shown = "openai"
    private var service: Service { Service.answers.first { $0.id == shown } ?? Service.answers[0] }

    var body: some View {
        Form {
            Section {
                Toggle("Allow other cloud services", isOn: $allowed)
            } footer: {
                Text("When you pick one in the menu, your request and a picture of the window, or the words on it, go to that company under its own terms. It charges you for what you use. Claude has its own switch, in Privacy.")
            }
            Section {
                Picker("Service", selection: $shown) { ForEach(Service.answers) { Text($0.name).tag($0.id) } }
                ServiceFields(service: service).id(service.id)
            } footer: {
                Text(note)
            }
        }
        .formStyle(.grouped)
    }

    private var note: String {
        let pictures = "\n\nIf a model can't see pictures, Wilma reads the words on your screen and sends those."
        return switch service.id {
        case "lmstudio": "Runs on this Mac. In LM Studio, load a model and start its server first." + pictures
        case "custom": "Any service that works like OpenAI's. It has to use https, unless it runs on this Mac." + pictures
        default: "Set up a service here, then pick it under Model in Wilma's menu." + pictures
        }
    }
}

struct VoiceSettings: View {
    var getLanguage: () async -> String?
    @AppStorage("language", store: Pref.store) private var language = ""
    @AppStorage("speech", store: Pref.store) private var speech = "apple"
    @AppStorage("otherCloud", store: Pref.store) private var allowed = false
    @State private var languages: [(id: String, name: String)] = []
    @State private var status = ""
    private var service: Service? { Service.transcribers.first { $0.id == speech } }

    var body: some View {
        Form {
            Section {
                Picker("I speak", selection: $language) {
                    Text("Same as this Mac").tag("")
                    ForEach(languages, id: \.id) { Text($0.name).tag($0.id) }
                }
                if !status.isEmpty { Text(status).font(.callout).foregroundStyle(.secondary) }
            } footer: { Text("Apple's model for a new language is downloaded once.") }
            Section {
                Picker("Transcribe with", selection: $speech) {
                    Text("Apple, on this Mac").tag("apple")
                    ForEach(Service.transcribers) { Text($0.speech.hasPrefix("whisper-large") ? "\($0.name) (Whisper)" : $0.name).tag($0.id) }
                }
                if let service {
                    if !service.isLocal && !allowed { Toggle("Allow other cloud services", isOn: $allowed) }
                    ServiceFields(service: service, speaking: true).id(service.id)
                }
            } footer: { Text(note) }
        }
        .formStyle(.grouped)
        .task { languages = await Voice.languages() }
        .onChange(of: language) {
            status = "Getting this language ready…"
            Task { status = await getLanguage() ?? "Ready." }
        }
    }

    private var note: String {
        guard let service else { return "Your voice never leaves this Mac." }
        let after = " You still see Apple's words while you speak, and get those if it can't be reached. The names in You are sent as spelling hints."
        if service == Service.whisper {
            return "For Whisper and other open models you run yourself. It works with any server that has OpenAI's audio/transcriptions address, such as whisper.cpp started with --inference-path /v1/audio/transcriptions." + after
        }
        return "Each recording is sent to \(service.name) when you finish speaking, and it charges you for it. Wilma can't hide secrets you say out loud." + after
    }
}
