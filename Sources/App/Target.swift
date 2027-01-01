// Where a paste is meant to go, so text never lands somewhere you didn't ask for.
import AppKit

struct Target {
    let pid: pid_t?, app: String, element: AXUIElement?, title: String
    var window: AXUIElement? = nil, role = "", place: CGPoint? = nil

    static func current() -> Target {
        let app = NSWorkspace.shared.frontmostApplication
        func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        let focused = attribute(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute).map { $0 as! AXUIElement }
        var title = "", window: AXUIElement?, place: CGPoint?
        if let pid = app?.processIdentifier, let found = attribute(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute) {
            window = (found as! AXUIElement)
            title = attribute(found as! AXUIElement, kAXTitleAttribute) as? String ?? ""
        }
        if let focused, let value = attribute(focused, kAXPositionAttribute) {
            var point = CGPoint.zero
            if AXValueGetValue(value as! AXValue, .cgPoint, &point) { place = point }
        }
        return Target(pid: app?.processIdentifier, app: app?.bundleIdentifier ?? "", element: focused, title: title, window: window,
                      role: focused.flatMap { attribute($0, kAXRoleAttribute) as? String } ?? "", place: place)
    }

    private static func same(_ a: AXUIElement?, _ b: AXUIElement?) -> Bool? { a.flatMap { a in b.map { CFEqual(a, $0) } } }

    /// A title without the parts that change by themselves: unread counts, spinners, "Edited".
    static func steady(_ title: String) -> String {
        title.replacingOccurrences(of: #"[(\[]\d+\+?[)\]]|\bEdited\b"#, with: "", options: .regularExpression)
            .filter { $0.isLetter || $0.isNumber }.lowercased()
    }

    /// For your own words, which are ready at once: the same app and window is enough. Titles and text boxes change by themselves.
    func sameWindow(_ other: Target) -> Bool { pid != nil && pid == other.pid && Self.same(window, other.window) != false }

    /// For text a model wrote, which takes longer: also the same title (catches another tab or chat) and the same text box.
    func matches(_ other: Target) -> Bool {
        guard sameWindow(other), Self.steady(title) == Self.steady(other.title) else { return false }
        if let same = Self.same(element, other.element) {
            // Web apps rebuild their text box, so the same kind of box in the same spot counts too.
            guard !same else { return true }
            guard role == other.role, !role.isEmpty, let place, let there = other.place else { return false }
            return abs(place.x - there.x) < 8 && abs(place.y - there.y) < 80
        }
        return (element == nil && other.element == nil) || Self.same(window, other.window) == true
    }

    /// Terminals, and editors with a built-in terminal, where a pasted line break can run a command.
    var runsCommands: Bool {
        let ids = ["com.apple.terminal", "com.googlecode.iterm2", "dev.warp", "net.kovidgoyal.kitty", "com.mitchellh.ghostty",
                   "org.alacritty", "io.alacritty", "com.github.wez.wezterm", "co.zeit.hyper", "com.microsoft.vscode",
                   "antigravity", "cursor", "com.todesktop.230313mzl4w4u92", "com.apple.dt.xcode", "com.google.android.studio",
                   "com.jetbrains", "dev.zed", "windsurf", "codeium", "vscodium", "trae", "tabby", "termius", "org.contourterminal", "com.raphaelamorim.rio", "dev.commandline.wave",
                   "com.apple.scripteditor", "com.apple.automator", "com.runningwithcrayons.alfred", "com.raycast", "com.apple.spotlight"]
        return ids.contains { app.lowercased().contains($0) }
    }
}
