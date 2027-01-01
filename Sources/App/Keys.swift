// Hold Left Option to dictate, Right Command for the assistant. Also pasting at the cursor.
import AppKit
import Carbon

enum Mode { case dictate, assist }

@MainActor final class Keys {
    var onStart: (Mode) -> Void = { _ in }
    var onStop: (Mode) -> Void = { _ in }
    var onCancel: () -> Void = {}
    var onEscape: () -> Void = {}
    var dictationEnabled: () -> Bool = { true }
    private var held: Mode?, started = false, pending: Task<Void, Never>?
    private var latched: Mode?, pressedAt = 0.0, lastTap: (mode: Mode, at: Double)?, dirty = false
    private var monitors: [Any] = []

    func install() {
        monitors.forEach { NSEvent.removeMonitor($0) }; monitors = []
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in MainActor.assumeIsolated { self?.handle(e) } }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in MainActor.assumeIsolated { self?.handle(e) }; return e }) { monitors.append(m) }
    }

    /// Hold to talk, or double-tap to keep listening hands-free and tap once to finish.
    func handle(_ event: NSEvent) {
        if event.type == .keyDown && event.keyCode == 53 { reset(); onEscape(); return }
        guard event.type == .flagsChanged else {
            dirty = true; lastTap = nil
            if isShortcut(event) { abort() }
            return
        }
        let mode: Mode? = event.keyCode == 58 ? .dictate : event.keyCode == 54 ? .assist : nil
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        guard let mode else { if held != nil && !flags.isEmpty { dirty = true; if isShortcut(event) { abort() } }; return }
        let own: NSEvent.ModifierFlags = mode == .dictate ? .option : .command
        let down = flags.contains(own)
        if down && held == nil {
            guard flags == own, !(mode == .dictate && !dictationEnabled()), latched == nil || latched == mode else { return }
            held = mode; pressedAt = event.timestamp; dirty = false; started = latched != nil
            if latched == nil {
                pending = Task { try? await Task.sleep(for: .milliseconds(180)); if !Task.isCancelled { started = true; onStart(mode) } }
            }
        } else if !down && held == mode {
            pending?.cancel(); held = nil
            let tapped = event.timestamp - pressedAt < 0.3 && !dirty
            if latched == mode {
                if !dirty { latched = nil; started = false; onStop(mode) }      // the press that ends hands-free
            } else if tapped {
                if started { started = false; onCancel() }
                if let lastTap, lastTap.mode == mode, event.timestamp - lastTap.at < 0.45 {
                    self.lastTap = nil; latched = mode; started = true; onStart(mode)
                } else { lastTap = (mode, event.timestamp) }
            } else if started { started = false; onStop(mode) }
        }
    }

    /// A key or click right after pressing means a shortcut such as Command+C. Later ones are you working while you talk,
    /// and never end listening: only Escape or the same key does.
    private func isShortcut(_ event: NSEvent) -> Bool { held != nil && latched == nil && event.timestamp - pressedAt < 0.4 }

    var handsFree: Bool { latched != nil }
    func reset() { pending?.cancel(); held = nil; latched = nil; started = false; lastTap = nil }
    private func abort() { let was = started; reset(); if was { onCancel() } }

    static var inPasswordField: Bool { IsSecureEventInputEnabled() }

    /// Puts text at the cursor, then gives you your clipboard back.
    private static var original: (items: [NSPasteboardItem], change: Int)?     // your clipboard, while a paste is under way
    static func paste(_ text: String, board: NSPasteboard = .general, restoreAfter: Double = 1.5, send: @MainActor () -> Bool = pressPaste) -> Bool {
        // A second paste straight after the first must save your clipboard, not the first paste.
        let saved = original?.change == board.changeCount ? original!.items : (board.pasteboardItems ?? []).map { item -> NSPasteboardItem in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        // Stays on this Mac (no Universal Clipboard) and asks clipboard managers not to keep it.
        board.prepareForNewContents(with: .currentHostOnly); board.setString(text, forType: .string)
        board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        let change = board.changeCount
        guard send() else { return false }
        original = (saved, change)
        // Busy apps can take a while to read the clipboard, so don't take the text back too soon.
        DispatchQueue.main.asyncAfter(deadline: .now() + restoreAfter) {
            guard original?.change == change else { return }
            original = nil
            if board.changeCount == change { board.prepareForNewContents(with: .currentHostOnly); if !saved.isEmpty { board.writeObjects(saved) } }
        }
        return true
    }
    private static func pressPaste() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: down)
            event?.flags = .maskCommand; event?.post(tap: .cghidEventTap)
        }
        return true
    }
}
