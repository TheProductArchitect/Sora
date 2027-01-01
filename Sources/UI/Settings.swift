import AppKit
import SwiftUI

/// Every preference, stored on this Mac in the app's own settings.
enum Pref {
    #if TESTHOOKS
    static let store = UserDefaults(suiteName: "local.voiceassistant.test")!   // never your real settings
    #else
    static let store = UserDefaults.standard
    #endif
    static let defaults: [String: Any] = [
        "corner": "topRight", "windowSize": "regular", "textSize": 15.0, "appearance": "system", "accent": "mono",
        "glass": true, "pillPosition": "bottom", "showWords": true, "clearOnClose": false,
        "localOnly": true, "otherCloud": false, "language": "", "speech": "apple", "microphone": "", "microphoneName": "", "whisperModel": "", "web": true, "askSearch": true, "hideSecrets": true, "keepHistory": true, "keepDays": 0, "historyFolder": "", "askedAboutClaude": false, "welcomed": false, "askedAboutModel": false, "localModel": "", "selfRepair": true, "allowWholeScreen": true, "myNames": "", "myStyle": "", "learn": false, "assistantName": "",
        "excluded": ["com.apple.Passwords", "com.apple.keychainaccess", "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop"],
    ]
    static func register() { store.register(defaults: defaults) }
    static func text(_ key: String) -> String { store.string(forKey: key) ?? "" }
    static func flag(_ key: String) -> Bool { store.bool(forKey: key) }
    /// The model that answers on this Mac. Empty until one is chosen.
    static var localModel: String { text("localModel") }
    static var localOnly: Bool { flag("localOnly") }
    static var excluded: [String] { store.stringArray(forKey: "excluded") ?? [] }
    static var names: [String] { text("myNames").split(whereSeparator: { $0 == "," || $0 == "\n" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
    /// What you call your assistant. Wilma, unless you named it something else.
    static var called: String { called(text("assistantName")) }
    static func called(_ typed: String) -> String {
        let name = Plain.text(typed).filter { !$0.isNewline && !"<>\"".contains($0) }.trimmingCharacters(in: .whitespaces).prefix(30).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Wilma" : name
    }
    static var size: NSSize {
        switch text("windowSize") { case "compact": NSSize(width: 360, height: 440); case "large": NSSize(width: 520, height: 700); default: NSSize(width: 420, height: 560) }
    }
    static var appearance: NSAppearance? {
        switch text("appearance") { case "light": NSAppearance(named: .aqua); case "dark": NSAppearance(named: .darkAqua); default: nil }
    }
    static func accent(_ name: String) -> Color? {
        switch name { case "system": .accentColor; case "blue": .blue; case "purple": .purple; case "pink": .pink; case "orange": .orange; case "green": .green; default: nil }
    }
}

struct SettingsView: View {
    var changed: () -> Void
    var getLanguage: () async -> String?
    var chooseLocal: () -> Void
    @AppStorage("settingsTab", store: Pref.store) private var tab = "look"
    var body: some View {
        TabView(selection: $tab) {
            LookSettings(changed: changed).tabItem { Label("Appearance", systemImage: "paintbrush") }.tag("look")
            YouSettings().tabItem { Label("You", systemImage: "person") }.tag("you")
            AssistantSettings(changed: changed, chooseLocal: chooseLocal).tabItem { Label("Assistant", systemImage: "sparkles") }.tag("models")
            TranscriptionSettings(getLanguage: getLanguage).tabItem { Label("Transcription", systemImage: "waveform") }.tag("voice")
            PrivacySettings(changed: changed).tabItem { Label("Privacy", systemImage: "lock") }.tag("privacy")
            HistorySettings().tabItem { Label("History", systemImage: "clock") }.tag("history")
        }
        .frame(width: 560, height: 560)
    }
}

private struct LookSettings: View {
    var changed: () -> Void
    @AppStorage("corner") var corner = "topRight"
    @AppStorage("windowSize") var windowSize = "regular"
    @AppStorage("textSize") var textSize = 15.0
    @AppStorage("appearance") var appearance = "system"
    @AppStorage("accent") var accent = "mono"
    @AppStorage("glass") var glass = true
    @AppStorage("pillPosition") var pill = "bottom"
    @AppStorage("showWords") var showWords = true

    var body: some View {
        Form {
            Section("Window") {
                Picker("Position", selection: $corner) {
                    Text("Top right").tag("topRight"); Text("Top left").tag("topLeft"); Text("Centre").tag("center")
                    Text("Bottom right").tag("bottomRight"); Text("Bottom left").tag("bottomLeft")
                }
                Picker("Size", selection: $windowSize) { Text("Compact").tag("compact"); Text("Regular").tag("regular"); Text("Large").tag("large") }.pickerStyle(.segmented)
                LabeledContent("Text size") { Slider(value: $textSize, in: 12...20, step: 1); Text("\(Int(textSize))").monospacedDigit() }
            }
            Section("Style") {
                Picker("Appearance", selection: $appearance) { Text("Auto").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark") }.pickerStyle(.segmented)
                Picker("Orb and accent", selection: $accent) {
                    Text("Monochrome").tag("mono"); Text("System accent").tag("system"); Text("Blue").tag("blue"); Text("Purple").tag("purple")
                    Text("Pink").tag("pink"); Text("Orange").tag("orange"); Text("Green").tag("green")
                }
                Toggle("Glass background", isOn: $glass)
            }
            Section("While you speak") {
                Picker("Orb position", selection: $pill) { Text("Bottom").tag("bottom"); Text("Top").tag("top") }.pickerStyle(.segmented)
                Toggle("Show my words as I say them", isOn: $showWords)
            }
        }
        .formStyle(.grouped)
        .onChange(of: [corner, windowSize, appearance, pill]) { changed() }
    }
}

private struct YouSettings: View {
    @AppStorage("myNames") var names = ""
    @AppStorage("myStyle") var style = ""
    @AppStorage("learn", store: Pref.store) private var learn = false
    @ObservedObject private var learned = Learn.shared
    var body: some View {
        Form {
            Section { TextField("Names", text: $names, prompt: Text("Ada Lovelace, Kubernetes, Xcode"), axis: .vertical).lineLimit(2...4) }
                header: { Text("Words \(Pref.called) should recognise") } footer: { Text("Separate with commas.") }
            Section {
                Toggle("Learn from my corrections", isOn: $learn)
                ForEach(learned.all.reversed()) { one in
                    HStack {
                        Text("\(one.heard) \u{2192} \(one.meant)").textSelection(.enabled)
                        Spacer()
                        Toggle("Fix", isOn: Binding { one.fixes } set: { learned.set(one, fixes: $0) }).toggleStyle(.checkbox).disabled(!learn).accessibilityLabel("Fix \(one.heard)")
                        Button("Forget", systemImage: "minus.circle") { learned.forget(one) }.labelStyle(.iconOnly).buttonStyle(.plain)
                    }
                }
                if learned.all.count > 1 { Button("Forget All") { learned.forgetAll() } }
            } footer: {
                Text("After typing what you dictated, \(Pref.called) looks at that text box for up to two minutes. If you change a word to one like it, \(Pref.called) remembers both words, encrypted on this Mac, and gets it right next time. It skips password fields and the apps you keep private.")
            }
            Section { TextField("Style", text: $style, prompt: Text("Keep it short and friendly. Sign off with my first name."), axis: .vertical).lineLimit(3...6) }
                header: { Text("How you write") } footer: { Text("Used when \(Pref.called) writes for you.") }
        }
        .formStyle(.grouped)
    }
}

private struct HistorySettings: View {
    @AppStorage("keepHistory") var keep = true
    @AppStorage("keepDays") var days = 0
    @AppStorage("historyFolder") var folder = ""
    var body: some View {
        Form {
            Section { Toggle("Keep a history", isOn: $keep) } footer: { Text("Requests, answers, dictation and what was searched. No screenshots or audio.") }
            Section("Where") {
                LabeledContent("Folder") { Text(folder.isEmpty ? "On this Mac" : folder).textSelection(.enabled) }
                HStack {
                    Button("Choose Folder…", action: choose)
                    Button("Use This Mac") { folder = "" }.disabled(folder.isEmpty)
                }
                Picker("Keep for", selection: $days) { Text("Forever").tag(0); Text("30 days").tag(30); Text("90 days").tag(90); Text("1 year").tag(365) }
            }
        }
        .formStyle(.grouped)
    }
    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: "/Volumes")
        if panel.runModal() == .OK, let url = panel.url { folder = url.appendingPathComponent("Wilma History").path }
    }
}

private struct PrivacySettings: View {
    var changed: () -> Void
    @AppStorage("localOnly") var localOnly = true
    @AppStorage("selfRepair") var selfRepair = true
    @AppStorage("web") var web = true
    @AppStorage("askSearch") var askSearch = true
    @AppStorage("hideSecrets") var hideSecrets = true
    @AppStorage("allowWholeScreen") var wholeScreen = true
    @AppStorage("clearOnClose") var clearOnClose = false
    @State private var excluded = Pref.excluded

    var body: some View {
        Form {
            Section {
                Toggle("Keep Claude off", isOn: $localOnly)
            } footer: {
                Text(localOnly ? "Nothing goes to Claude. Other cloud services have their own switch, in Assistant."
                     : "When a Claude model is used, your request and a picture of the window are sent to Anthropic's cloud. Settings > Transcription decides who transcribes.")
            }
            Section {
                Toggle("Let Claude prepare fixes", isOn: $selfRepair).disabled(localOnly)
            } footer: {
                Text("After a freeze, crash or stuck recording, Wilma's source code and a technical report go to Anthropic. The report has no audio, screenshots or anything you said. You decide whether to install a fix.")
            }
            Section {
                Toggle("Web search", isOn: $web)
                Toggle("Ask before searching", isOn: $askSearch).disabled(!web)
            } footer: {
                Text("Only when you ask, for example \u{201C}fact check this\u{201D}. Search terms, which may come from what's on screen, go to DuckDuckGo, and the pages found are downloaded. With web search, Claude and other cloud services all off, nothing you say or see is sent anywhere.")
            }
            Section("Screen") {
                Toggle("Black out secrets before anything goes to the cloud", isOn: $hideSecrets)
                Toggle("Allow \u{201C}whole screen\u{201D} requests", isOn: $wholeScreen)
                Toggle("Forget the conversation when the window closes", isOn: $clearOnClose)
            }
            Section {
                ForEach(excluded, id: \.self) { id in
                    HStack {
                        Text(name(id))
                        Spacer()
                        Button("Remove", systemImage: "minus.circle") { save(excluded.filter { $0 != id }) }.labelStyle(.iconOnly).buttonStyle(.plain)
                    }
                }
                Button("Add App…", action: add)
            } header: { Text("Never look at these apps") } footer: { Text("\(Pref.called) also stays out of password fields.") }
        }
        .formStyle(.grouped)
        .onChange(of: localOnly) { changed() }
    }

    private func name(_ id: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent ?? id
    }
    private func save(_ list: [String]) { excluded = list; Pref.store.set(list, forKey: "excluded") }
    private func add() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications"); panel.allowedContentTypes = [.application]
        if panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier, !excluded.contains(id) { save(excluded + [id]) }
    }
}
