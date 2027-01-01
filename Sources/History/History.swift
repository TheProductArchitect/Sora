// What Wilma did, encrypted on this Mac before it is written anywhere. One sealed line per request, one file per month.
import CryptoKit
import Foundation
import Security

struct Record: Codable, Identifiable {
    var id = UUID(), date = Date()
    var kind: String                    // dictation, written, answer, search
    var request: String, result: String
    var model = "", app = "", seconds = 0.0
    var tools: [String] = []            // what was used: screen, scroll, web search, pages read, secrets hidden
}

enum History {
    static let local: URL = {
        #if TESTHOOKS
        if let path = ProcessInfo.processInfo.environment["TEST_HISTORY"] { return URL(fileURLWithPath: path + "-fallback") }
        #endif
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Wilma/History")
    }()

    /// The chosen folder (for example on an external drive), or nil if it isn't available right now.
    static var chosen: URL? {
        #if TESTHOOKS
        if let path = ProcessInfo.processInfo.environment["TEST_HISTORY"] { return URL(fileURLWithPath: path) }
        #endif
        let path = Pref.text("historyFolder")
        guard !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path)
        // Never create a stand-in folder under /Volumes when the drive is unplugged.
        return FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path) ? url : nil
    }

    private static var cachedKey: SymmetricKey?
    private static func key() -> SymmetricKey? {
        if let cachedKey { return cachedKey }
        #if TESTHOOKS
        cachedKey = SymmetricKey(data: SHA256.hash(data: Data("test only".utf8))); return cachedKey
        #else
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.voiceassistant.history", kSecAttrAccount as String: "key"]
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { a, _ in a } as CFDictionary, &found)
        if status == errSecSuccess, let data = found as? Data { cachedKey = SymmetricKey(data: data) }
        else if status == errSecItemNotFound {
            // Only make a key when there is none: replacing one would make old history unreadable.
            let new = SymmetricKey(size: .bits256), data = new.withUnsafeBytes { Data($0) }
            if SecItemAdd(query.merging([kSecValueData as String: data]) { a, _ in a } as CFDictionary, nil) == errSecSuccess { cachedKey = new }
        }
        return cachedKey
        #endif
    }

    /// Whether the Keychain gives Wilma its key at the moment.
    static var ready: Bool { key() != nil }
    static func seal(_ data: Data) -> Data? { key().flatMap { try? AES.GCM.seal(data, using: $0).combined } }
    static func open(_ data: Data) -> Data? { key().flatMap { key in (try? AES.GCM.SealedBox(combined: data)).flatMap { try? AES.GCM.open($0, using: key) } } }

    /// Secrets are removed first, then the record is sealed. Without a key, nothing is written.
    static func add(_ record: Record) {
        guard Pref.flag("keepHistory"), let key = key() else { return }
        var safe = record
        safe.request = Secrets.redact(record.request).text; safe.result = Secrets.redact(record.result).text
        safe.tools = record.tools.map { Secrets.redact($0).text }
        guard let data = try? JSONEncoder().encode(safe), let sealed = try? AES.GCM.seal(data, using: key).combined else { return }
        let line = Data((sealed.base64EncodedString() + "\n").utf8)
        let month = safe.date.formatted(.iso8601.year().month()) + ".wilma"
        // In the background: an external drive can take seconds to wake up, or never answer.
        writing.async { for folder in [chosen, local].compactMap({ $0 }) where append(line, to: folder.appendingPathComponent(month)) { return } }
    }
    private static let writing = DispatchQueue(label: "wilma.history")
    #if TESTHOOKS
    static func settle() { writing.sync {} }
    #endif

    private static func append(_ line: Data, to file: URL) -> Bool {
        let manager = FileManager.default
        try? manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !manager.fileExists(atPath: file.path) { manager.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        guard let handle = try? FileHandle(forWritingTo: file) else { return false }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd() else { return false }
        // If the disk fills up halfway, take the half line back, or it would spoil the next one too.
        do { try handle.write(contentsOf: line); return true } catch { try? handle.truncate(atOffset: end); return false }
    }

    private static var files: [URL] {
        [chosen, local].compactMap { $0 }.flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
            // .sora files are from before the app was renamed.
            .filter { ["wilma", "sora"].contains($0.pathExtension) && !$0.lastPathComponent.hasPrefix("._") }
    }

    static func all() -> [Record] {
        guard let key = key() else { return [] }
        return files.flatMap { file in
            ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { line -> Record? in
                guard let data = Data(base64Encoded: String(line)), let box = try? AES.GCM.SealedBox(combined: data),
                      let plain = try? AES.GCM.open(box, using: key) else { return nil }
                return try? JSONDecoder().decode(Record.self, from: plain)
            }
        }.sorted { $0.date > $1.date }
    }

    /// Removes whole months that ended longer ago than you chose to keep.
    static func prune() {
        let days = Pref.store.integer(forKey: "keepDays")
        guard days > 0 else { return }
        let oldest = Date().addingTimeInterval(-Double(days) * 86400).formatted(.iso8601.year().month())
        for file in files where file.deletingPathExtension().lastPathComponent < oldest { try? FileManager.default.removeItem(at: file) }
    }

    static func deleteAll() { files.forEach { try? FileManager.default.removeItem(at: $0) } }
}
