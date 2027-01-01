// The first thing a new user sees: what Wilma needs and why, one permission at a time, then a place to try it.
import AVFoundation
import SwiftUI

enum Permission: CaseIterable {
    case microphone, accessibility, screen

    var title: String { switch self { case .microphone: "Microphone"; case .accessibility: "Accessibility"; case .screen: "Screen Recording" } }
    var why: String {
        switch self {
        case .microphone: "To hear you while you hold a key."
        case .accessibility: "To notice the keys, and type for you."
        case .screen: "Only for questions about your screen. You can skip it if you just want to dictate. macOS may ask to reopen Wilma."
        }
    }
    var allowed: Bool {
        #if TESTHOOKS
        if ProcessInfo.processInfo.environment["TEST_MISSING"] != nil { return self == .microphone }
        #endif
        return switch self {
        case .microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .accessibility: AXIsProcessTrusted()
        case .screen: CGPreflightScreenCaptureAccess()
        }
    }
    /// What dictation can't work without.
    static var missing: Bool { !Permission.microphone.allowed || !Permission.accessibility.allowed }

    /// macOS asks only once, so after that the button opens the right page of System Settings.
    @MainActor func ask() {
        var page = "Privacy_ScreenCapture"
        switch self {
        case .microphone:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { Task { _ = await AVCaptureDevice.requestAccess(for: .audio) }; return }
            page = "Privacy_Microphone"
        case .accessibility:
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            page = "Privacy_Accessibility"
        case .screen: if CGRequestScreenCaptureAccess() { return }
        }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?" + page)!)
    }
}

struct WelcomeView: View {
    var done: (_ atLogin: Bool) -> Void
    @State private var allowed: [Permission: Bool] = [:]
    @State private var tried = ""
    @State private var atLogin = true
    @FocusState private var trying: Bool
    private var ready: Bool { allowed[.microphone] == true && allowed[.accessibility] == true }
    /// Opened straight from the download, where permissions and opening at login wouldn't last.
    private let misplaced = Bundle.main.bundlePath.hasPrefix("/Volumes/") || Bundle.main.bundlePath.contains("/AppTranslocation/")

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Hello, I'm \(Pref.called)").font(.title.weight(.bold))
                Text("I live in the menu bar, under \(Image(systemName: "sparkles")). Hold a key, say it, and let go.").foregroundStyle(.secondary)
            }
            if misplaced { Label("Please quit, drag Wilma to Applications and open it from there.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            VStack(alignment: .leading, spacing: 10) {
                Text("First, macOS needs your OK").font(.headline)
                ForEach(Permission.allCases, id: \.self) { one in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: allowed[one] == true ? "checkmark.circle.fill" : "circle").foregroundStyle(allowed[one] == true ? .green : .secondary).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(one.title + (one == .screen ? " (optional)" : ""))
                            Text(one.why).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        if allowed[one] == true { Text("Allowed").foregroundStyle(.secondary) } else { Button("Allow\u{2026}") { one.ask() }.accessibilityLabel("Allow \(one.title)") }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Two keys to learn").font(.headline)
                key("Left Option \u{2325}", "Dictate. Your words appear where your cursor is.")
                key("Right Command \u{2318}", "Ask about your screen, or have a reply written.")
                Text("Double-tap either one to talk hands-free, and tap once to finish. Escape cancels.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Try it").font(.headline)
                TextField("Try it", text: $tried, prompt: Text(ready ? "Click here, hold Left Option and say something" : "Allow Microphone and Accessibility first"), axis: .vertical)
                    .lineLimit(2...3).textFieldStyle(.roundedBorder).labelsHidden().disabled(!ready).focused($trying)
                if Handy.isRunning { Text("Handy is running and uses Left Option, so it will answer instead.").font(.callout).foregroundStyle(.secondary) }
            }
            HStack {
                // Once decided, this lives in the menu.
                if !UserDefaults.standard.bool(forKey: "registered") { Toggle("Open at login", isOn: $atLogin) }
                Spacer()
                Button(ready ? "Continue" : "Finish Later") { done(atLogin && ready) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 500)
        .task {
            while !Task.isCancelled {
                let was = ready
                for one in Permission.allCases { allowed[one] = one.allowed }
                if ready && !was { trying = true }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func key(_ name: String, _ does: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(name).font(.callout.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 3).background(.quaternary, in: RoundedRectangle(cornerRadius: 6)).frame(width: 136, alignment: .leading)
            Text(does).fixedSize(horizontal: false, vertical: true)
        }
    }
}
