// Whisper and NVIDIA's Parakeet on this Mac, both through whisper.cpp. It runs once per recording: the sound is piped in, never saved, and nothing stays running.
import CryptoKit
import Foundation

enum Whisper {
    struct Model: Identifiable {
        let id, title, detail, sha: String, megabytes: Int
        static let parakeet = Model(id: "ggml-parakeet-tdt-0.6b-v3-q8_0.bin", title: "Parakeet", detail: "By NVIDIA. Knows English and 24 other European languages.",
                                    sha: "4d64e9e96c2792186d072fde0034df0ad670cf680a2f53069052ead827fd600e", megabytes: 669)
        static let all = [
            parakeet,
            Model(id: "ggml-base.bin", title: "Whisper Small", detail: "The smallest download.", sha: "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe", megabytes: 148),
            Model(id: "ggml-small.bin", title: "Whisper Medium", detail: "Fewer mistakes than Small, especially outside English.", sha: "1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b", megabytes: 488),
            Model(id: "ggml-large-v3-turbo-q5_0.bin", title: "Whisper Large", detail: "The most accurate Whisper here, in any language listed above.", sha: "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2", megabytes: 574),
        ]
        var file: URL { Whisper.folder.appendingPathComponent(id) }
        var here: Bool { FileManager.default.fileExists(atPath: file.path) }
        var isParakeet: Bool { id == Model.parakeet.id }
        private var source: String { isParakeet ? "ggml-org/parakeet-GGUF" : "ggerganov/whisper.cpp" }
        var address: URL { URL(string: "https://huggingface.co/\(source)/resolve/main/\(id)")! }
        /// Homebrew's copy, on either kind of Mac.
        var program: String? {
            #if TESTHOOKS
            if let path = ProcessInfo.processInfo.environment["TEST_TRANSCRIBER"] { return path }
            #endif
            return ["/opt/homebrew/bin/", "/usr/local/bin/"].map { $0 + (isParakeet ? "parakeet-cli" : "whisper-cli") }.first { FileManager.default.isExecutableFile(atPath: $0) }
        }
        func knows(_ language: String?) -> Bool { !isParakeet || language.map(Whisper.european.contains) ?? true }
        /// Why it can't be used yet, or nil if it can.
        var problem: String? {
            if program == nil { return "Install whisper.cpp first. See Settings > Transcription." }
            if !here { return "Download \(title) in Settings > Transcription." }
            if !knows(Voice.spoken) { return "\(title) doesn't know the language you chose. Pick a Whisper model in Settings > Transcription." }
            return nil
        }
    }
    private static let european: Set = ["en", "es", "fr", "de", "bg", "hr", "cs", "da", "nl", "et", "fi", "el", "hu", "it", "lv", "lt", "mt", "pl", "pt", "ro", "sk", "sl", "sv", "ru", "uk"]

    static var folder: URL {
        #if TESTHOOKS
        if let path = ProcessInfo.processInfo.environment["TEST_WHISPER"] { return URL(fileURLWithPath: path) }
        #endif
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Wilma/Whisper")
    }
    /// The best first try for the language you speak.
    static var suggested: Model { Model.parakeet.knows(Voice.spoken) ? .parakeet : Model.all.last! }
    /// The one you picked. Until then, one that is already here, or the suggestion.
    static var model: Model { Model.all.first { $0.id == Pref.text("whisperModel") } ?? Model.all.first { $0.here && $0.knows(Voice.spoken) } ?? suggested }

    static func transcribe(_ sound: Data, with model: Model = Whisper.model) async throws -> String {
        guard let program = model.program, model.problem == nil else { throw Failure(errorDescription: model.problem) }
        let learned = await MainActor.run { Pref.flag("learn") ? Learn.shared.words.suffix(50) : [] }
        let names = (Voice.hints + learned).joined(separator: ", ")
        var arguments = ["-m", model.file.path, "-f", "-", "-np"]
        // Parakeet works out the language itself and takes no spelling hints.
        if !model.isParakeet { arguments += ["-otxt", "-l", Voice.spoken ?? "auto"] + (names.isEmpty ? [] : ["--prompt", names]) }
        // It can read its model and nothing else of yours, write nothing, and reach no network, so what you say really does stay here.
        let child = try Child(program, arguments, offline: [model.file.path])
        // Far longer than it needs, even on a slow Mac, without leaving you waiting for one that hangs.
        let (code, said, late) = await child.answer(to: sound, within: 30 + Double(sound.count) / 32_000)
        try Task.checkCancellation()
        if late { throw Failure(errorDescription: "\(model.title) took too long.") }
        if code == 128 + SIGKILL { throw Failure(errorDescription: "macOS stopped \(model.title), probably because memory ran out.") }
        // Whisper's times are taken off here: told to leave them out (-nt), it skips parts of anything longer than 30 seconds.
        let plain = String(decoding: said, as: UTF8.self).replacingOccurrences(of: #"(?m)^\[[\d:.]+ --> [\d:.]+\]"#, with: "", options: .regularExpression)
        let text = Service.oneLine(plain)
        // Parakeet says all went well even when it didn't, but then it prints nothing.
        guard code == 0, !text.isEmpty else { throw Failure(errorDescription: "\(model.title) could not transcribe that.") }
        return text
    }

    // MARK: Downloading a model

    private final class Watch: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let created: @Sendable (Progress) -> Void
        init(_ created: @escaping @Sendable (Progress) -> Void) { self.created = created }
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) { created(task.progress) }
    }

    /// Fetches a model and keeps it only if it is exactly the file expected.
    static func download(_ model: Model, onProgress: @escaping @MainActor (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        if let free, free < (model.megabytes + 1_000) * 1_000_000 { throw Failure(errorDescription: "Not enough free space. \(model.title) needs \(model.megabytes) MB and some room to spare.") }
        let (stream, found) = AsyncStream<Progress>.makeStream()
        let bar = Task { @MainActor in
            for await progress in stream {
                while !Task.isCancelled { onProgress(progress.fractionCompleted); try? await Task.sleep(for: .milliseconds(300)) }
            }
        }
        defer { bar.cancel(); found.finish() }
        let (file, response) = try await URLSession(configuration: .ephemeral).download(from: model.address, delegate: Watch { found.yield($0) })
        defer { try? FileManager.default.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure(errorDescription: "Hugging Face did not send the model.") }
        guard try await Task.detached(operation: { try fingerprint(file) }).value == model.sha else { throw Failure(errorDescription: "The download was damaged. Please try again.") }
        // Put in place in one step, so a full disk can't leave half a model behind.
        let part = folder.appendingPathComponent(model.id + ".part")
        try? FileManager.default.removeItem(at: part)
        do {
            try FileManager.default.moveItem(at: file, to: part)
            guard rename(part.path, model.file.path) == 0 else { throw Failure(errorDescription: "The model could not be saved.") }
        } catch { try? FileManager.default.removeItem(at: part); throw error }
    }

    static func fingerprint(_ file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let part = try handle.read(upToCount: 4_000_000), !part.isEmpty { hash.update(data: part) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
