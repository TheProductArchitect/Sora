// Copies text from Wilma's windows as soon as you highlight it, or when you click a piece of text.
import AppKit
import SwiftUI

@MainActor final class Clip: ObservableObject {
    static let shared = Clip()
    @Published private(set) var copied = 0     // goes up with each copy, so views can say so
    @Published private(set) var showing = false
    var board = NSPasteboard.general
    private var before = "", down = NSPoint.zero, frame = NSRect.zero, monitor: Any?

    func copy(_ text: String) {
        guard !text.isEmpty else { return }
        board.clearContents(); board.setString(text, forType: .string)
        copied += 1; showing = true
        let mine = copied
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if self.copied == mine { self.showing = false } }
    }

    /// Text highlighted in a window. Boxes you type in don't count: there, highlighting usually means replacing.
    static func selection(in window: NSWindow) -> String {
        guard let responder = window.firstResponder, (responder as? NSTextView)?.isEditable != true,
              let source = responder.validRequestor(forSendType: .string, returnType: nil) as? NSServicesMenuRequestor else { return "" }
        let scratch = NSPasteboard.withUniqueName()
        defer { scratch.releaseGlobally() }
        return source.writeSelection?(to: scratch, types: [.string]) == true ? scratch.string(forType: .string) ?? "" : ""
    }

    func watch() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }
    }
    private func handle(_ event: NSEvent) {
        guard let window = event.window else { return }
        if event.type == .leftMouseDown { before = Self.selection(in: window); down = event.locationInWindow; frame = window.frame; return }
        let end = event.locationInWindow
        let selecting = hypot(end.x - down.x, end.y - down.y) > 3 || event.clickCount > 1 || event.modifierFlags.contains(.shift)
        guard selecting, window.frame == frame else { return }      // dragging the window is not highlighting
        DispatchQueue.main.async { self.copy(Self.selection(in: window)) }
    }
    /// A click that only clears a highlight must not replace what was just copied.
    fileprivate func clicked(_ text: String) { if before.isEmpty { copy(text) } }
}

extension View {
    /// Highlight any part to copy it, or click to copy all of `text`.
    func copies(_ text: String) -> some View {
        textSelection(.enabled).simultaneousGesture(TapGesture().onEnded { Clip.shared.clicked(text) }).help("Click to copy, or highlight a part")
    }
}
