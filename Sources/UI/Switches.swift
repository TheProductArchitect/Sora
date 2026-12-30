// On/off switches in the menu bar, in the style of macOS's own Wi-Fi menu.
import AppKit
import SwiftUI

enum Handy {
    static let id = "com.pais.handy"
    static var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty }
    static func set(_ on: Bool) {
        if !on { NSRunningApplication.runningApplications(withBundleIdentifier: id).forEach { $0.terminate() }; return }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

struct SwitchRow: View {
    let title: String, detail: String
    @State var on: Bool
    let changed: (Bool) -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle(title, isOn: $on).toggleStyle(.switch).controlSize(.small).labelsHidden()
                .onChange(of: on) { changed(on) }
        }
        .padding(.horizontal, 14).padding(.vertical, 5).frame(minWidth: 270, maxWidth: .infinity)
    }

    @MainActor static func item(_ title: String, _ detail: String, _ on: Bool, _ changed: @escaping (Bool) -> Void) -> NSMenuItem {
        let item = NSMenuItem(), view = NSHostingView(rootView: SwitchRow(title: title, detail: detail, on: on, changed: changed))
        view.frame.size = view.fittingSize
        view.autoresizingMask = [.width]   // stretch with the menu, so the switches stay at its right edge
        item.view = view
        return item
    }
}
