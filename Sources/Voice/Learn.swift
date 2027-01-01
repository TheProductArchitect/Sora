// Learns from your corrections. After typing what you dictated, Wilma looks at that text for a short while. If you change a word
// to one that sounds like it, it was probably misheard, so Wilma remembers it. Only the two words are kept, encrypted, on this Mac.
import AppKit

struct Correction: Codable, Identifiable, Equatable {
    var heard, meant: String
    var times = 1
    var fixes = false                   // whether Wilma swaps it by itself
    var id: String { heard.lowercased() + "\u{2192}" + meant }
}

@MainActor final class Learn: ObservableObject {
    static let shared = Learn()
    @Published private(set) var all: [Correction]
    private var watching: Task<Void, Never>?
    /// Told when Wilma starts fixing a word.
    var learned: (Correction) -> Void = { _ in }

    private static var file: URL {
        #if TESTHOOKS
        return FileManager.default.temporaryDirectory.appendingPathComponent("wilma-test-corrections")
        #else
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Wilma/Corrections.wilma")
        #endif
    }
    private init() {
        all = []; load()
    }
    private var unread = false      // there are corrections, but the Keychain is locked or the file is damaged
    private func load() {
        guard let sealed = try? Data(contentsOf: Self.file) else { unread = FileManager.default.fileExists(atPath: Self.file.path); return }
        if let found = History.open(sealed).flatMap({ try? JSONDecoder().decode([Correction].self, from: $0) }) { all = found + all; unread = false } else { unread = true }
    }
    private func save() {
        // Never write over corrections that couldn't be read. Keep a damaged file aside instead.
        if unread { load() }
        if unread && History.ready { try? FileManager.default.moveItem(at: Self.file, to: Self.file.appendingPathExtension("damaged-\(Int(Date().timeIntervalSince1970))")); unread = false }
        if unread { return }
        if all.isEmpty { try? FileManager.default.removeItem(at: Self.file); return }
        guard let data = try? JSONEncoder().encode(all), let sealed = History.seal(data) else { return }
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? sealed.write(to: Self.file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
    }
    func set(_ one: Correction, fixes: Bool) { if let i = all.firstIndex(where: { $0.id == one.id }) { all[i].fixes = fixes; save() } }
    func forget(_ one: Correction) { all.removeAll { $0.id == one.id }; save() }
    func forgetAll() { all = []; save() }

    // MARK: Using what was learned

    /// Words to listen for. Everyday words would only mislead.
    var words: [String] { all.map(\.meant).filter { !Self.everyday($0) } }

    func fix(_ text: String) -> String {
        guard Pref.flag("learn") else { return text }
        let active = all.filter(\.fixes)
        guard !active.isEmpty else { return text }
        // All in one pass, longest first, so one fix never changes another's result.
        let options = active.map(\.heard).sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern).joined(separator: "|")
        guard let search = try? NSRegularExpression(pattern: #"(?<![\p{L}\p{N}])(?:"# + options + #")(?![\p{L}\p{N}])"#, options: .caseInsensitive) else { return text }
        var out = text
        for match in search.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: text), let place = Range(match.range, in: out) else { continue }
            let said = text[range].lowercased()
            if let one = active.last(where: { $0.heard.lowercased() == said }) { out.replaceSubrange(place, with: one.meant) }
        }
        return out
    }

    // MARK: Learning

    /// Follows the text box Wilma just typed in, until you send it, leave it, dictate again or two minutes pass.
    func watch(_ typed: String, in target: Target) {
        watching?.cancel()
        guard Pref.flag("learn"), !Keys.inPasswordField, !Pref.excluded.contains(target.app), target.app != Bundle.main.bundleIdentifier, let box = target.element else { return }
        AXUIElementSetMessagingTimeout(box, 0.3)     // a busy app must not hold anything up
        let before = watching
        watching = Task {
            await before?.value
            var edit: Edit?, last = "", final = typed, misses = 0
            for _ in 0..<240 {
                try? await Task.sleep(for: .milliseconds(500))
                if Task.isCancelled || Keys.inPasswordField { break }
                // A busy app sometimes doesn't answer. Gone for good, or not showing its text at all, is different.
                guard let now = await Self.read(box) else { misses += 1; if misses > 6 { break } else { continue } }
                misses = 0
                guard let found = edit else { edit = Edit(typed, in: now); continue }
                guard let words = found.middle(of: now) else { break }      // sent, cleared, or changed elsewhere
                // Half-typed words don't count: it has to stay the same for a moment.
                if words == last { final = words }
                last = words
            }
            if edit != nil { note(typed, final) }
        }
    }

    private nonisolated static func read(_ box: AXUIElement) async -> String? {
        await Task.detached {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(box, kAXValueAttribute as CFString, &value) == .success, let text = value as? String, text.utf16.count < 50_000 else { return nil }
            return text
        }.value
    }

    /// Where the typed words sit in the box: everything before and after them stays put while you correct them.
    struct Edit {
        let before, after: String
        init?(_ typed: String, in box: String) {
            guard let place = box.range(of: typed, options: .backwards) else { return nil }
            before = String(box[..<place.lowerBound]); after = String(box[place.upperBound...])
        }
        func middle(of box: String) -> String? {
            guard box.count > before.count + after.count, box.hasPrefix(before), box.hasSuffix(after) else { return nil }
            return String(box.dropFirst(before.count).dropLast(after.count))
        }
    }

    func note(_ typed: String, _ final: String) {
        for (heard, meant) in Self.changes(from: typed, to: final) {
            // Changing a word back means the fix was wrong.
            if let wrong = all.firstIndex(where: { $0.fixes && $0.meant.lowercased() == heard.lowercased() && $0.heard.lowercased() == meant.lowercased() }) { all[wrong].fixes = false; all[wrong].times = 0; continue }
            var one = all.first { $0.heard.lowercased() == heard.lowercased() && $0.meant == meant } ?? Correction(heard: heard, meant: meant, times: 0)
            one.times += 1
            let was = one.fixes
            // "Kamil" to "Camille" is safe at once, as nobody means "Kamil". "Cloud" to "Claude" has to happen twice.
            // One everyday word for another, such as "there" and "their", is only fixed if you turn it on.
            if !Self.everyday(heard) || (!Self.everyday(meant) && one.times >= 2) { one.fixes = true }
            if one.fixes { for i in all.indices where all[i].heard.lowercased() == heard.lowercased() { all[i].fixes = false } }
            all.removeAll { $0.id == one.id }; all.append(one)
            if all.count > 300 { all.removeFirst() }
            if one.fixes && !was { learned(one) }
        }
        save()
    }

    /// Whether every word is in the dictionary without a capital, so not a name.
    static func everyday(_ text: String) -> Bool {
        let checker = NSSpellChecker.shared, language = Voice.spoken
        return text.lowercased().split(separator: " ").allSatisfy { word in
            checker.checkSpelling(of: String(word), startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).length == 0
        }
    }

    /// Words swapped for ones that look alike. Anything else is you changing your mind, not a mistake.
    nonisolated static func changes(from old: String, to new: String) -> [(heard: String, meant: String)] {
        let edges = CharacterSet.punctuationCharacters.union(.symbols)
        func words(_ text: String) -> [String] { text.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: edges) }.filter { !$0.isEmpty } }
        let a = words(old), b = words(new), x = a.map { $0.lowercased() }, y = b.map { $0.lowercased() }
        guard a != b, !a.isEmpty, !b.isEmpty, a.count <= 600, b.count <= 900 else { return [] }
        var common = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in a.indices.reversed() { for j in b.indices.reversed() { common[i][j] = x[i] == y[j] ? common[i + 1][j + 1] + 1 : max(common[i + 1][j], common[i][j + 1]) } }
        var found: [(String, String)] = [], i = 0, j = 0, gone: [String] = [], came: [String] = []
        func close() {
            defer { gone = []; came = [] }
            if gone.count == came.count { zip(gone, came).forEach { add($0, $1) } }
            else if gone.count <= 3 && came.count <= 3 && !gone.isEmpty && !came.isEmpty { add(gone.joined(separator: " "), came.joined(separator: " ")) }
        }
        func add(_ heard: String, _ meant: String) {
            // Languages written without spaces would give whole sentences, not words.
            guard (heard + meant).range(of: #"[\p{Han}\p{Hiragana}\p{Katakana}\p{Thai}\p{Lao}\p{Khmer}\p{Myanmar}]"#, options: .regularExpression) == nil else { return }
            guard heard != meant, heard.count > 1, meant.count > 1, heard.count < 60, meant.count < 60, meant.contains(where: \.isLetter), !heard.contains(where: \.isNumber), !meant.contains(where: \.isNumber) else { return }
            // A capital at the start of a word is often just a new sentence.
            guard heard.lowercased() != meant.lowercased() || meant.dropFirst().contains(where: \.isUppercase) else { return }
            guard alike(heard, meant) >= 0.5, Secrets.redact(meant).text == meant else { return }
            found.append((heard, meant))
        }
        while i < a.count || j < b.count {
            if i < a.count, j < b.count, x[i] == y[j] { close(); add(a[i], b[j]); i += 1; j += 1 }
            else if j == b.count || (i < a.count && common[i + 1][j] >= common[i][j + 1]) { gone.append(a[i]); i += 1 }
            else { came.append(b[j]); j += 1 }
        }
        close()
        return found
    }

    /// 1 when the letters are the same, 0 when nothing is.
    nonisolated static func alike(_ one: String, _ two: String) -> Double {
        func letters(_ text: String) -> [Character] { Array(text.lowercased().folding(options: .diacriticInsensitive, locale: nil).filter { !$0.isWhitespace }) }
        let a = letters(one), b = letters(two)
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var corner = row[0]; row[0] = i
            for j in 1...b.count { (corner, row[j]) = (row[j], min(row[j] + 1, row[j - 1] + 1, corner + (a[i - 1] == b[j - 1] ? 0 : 1))) }
        }
        return 1 - Double(row[b.count]) / Double(max(a.count, b.count))
    }
}
