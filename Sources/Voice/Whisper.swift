// Whisper on this Mac, through whisper.cpp. It runs once per recording: the sound is piped in, never saved, and nothing stays running.
import CryptoKit
import Foundation

enum Whisper {
    struct Model: Identifiable {
        let id, title, detail, sha: String, megabytes: Int
        static let all = [
            Model(id: "ggml-base.bin", title: "Small", detail: "Quickest.", sha: "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe", megabytes: 148),
            Model(id: "ggml-small.bin", title: "Medium", detail: "Fewer mistakes, especially outside English.", sha: "1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b", megabytes: 488),
            Model(id: "ggml-large-v3-turbo-q5_0.bin", title: "Large", detail: "The most accurate of the three.", sha: "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2", megabytes: 574),
        ]
        var file: URL { Whisper.folder.appendingPathComponent(id) }
        var here: Bool { FileManager.default.fileExists(atPath: file.path) }
    }

    static var folder: URL {
        #if TESTHOOKS
        if let path = ProcessInfo.processInfo.environment["TEST_WHISPER"] { return URL(fileURLWithPath: path) }
        #endif
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Wilma/Whisper")
    }
    /// Homebrew's copy, on either kind of Mac.
    static var program: String? { ["/opt/homebrew/bin/whisper-cli", "/usr/local/bin/whisper-cli"].first { FileManager.default.isExecutableFile(atPath: $0) } }
    static var model: Model { Model.all.first { $0.id == Pref.text("whisperModel") } ?? Model.all[0] }

    static var problem: String? {
        if program == nil { return "Install whisper.cpp first. See Settings > Voice." }
        if !model.here { return "Download a Whisper model in Settings > Voice." }
        return nil
    }

    static func transcribe(_ sound: Data, language: String?, names: String) async throws -> String {
        guard let program, model.here else { throw Failure(errorDescription: problem) }
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = ["-m", model.file.path, "-f", "-", "-otxt", "-nt", "-np", "-l", language ?? "auto"] + (names.isEmpty ? [] : ["--prompt", names])
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        // If it stops early, writing to it should fail, not take Wilma down.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
        let limit = Task { try await Task.sleep(for: .seconds(120)); process.terminate() }
        defer { limit.cancel() }
        let said = await withTaskCancellationHandler {
            await Task.detached {
                try? input.fileHandleForWriting.write(contentsOf: sound)
                try? input.fileHandleForWriting.close()
                let said = (try? output.fileHandleForReading.readToEnd()) ?? Data()
                process.waitUntilExit()
                return said
            }.value
        } onCancel: { process.terminate() }
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else { throw Failure(errorDescription: "Whisper could not transcribe that.") }
        return Service.oneLine(String(decoding: said, as: UTF8.self))
    }

    // MARK: Downloading a model

    private final class Watch: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let created: @Sendable (Progress) -> Void
        init(_ created: @escaping @Sendable (Progress) -> Void) { self.created = created }
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) { created(task.progress) }
    }

    /// Fetches a model and keeps it only if it is exactly the file expected.
    static func download(_ model: Model, onProgress: @escaping @MainActor (Double) -> Void) async throws {
        let source = URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/" + model.id)!
        let (stream, found) = AsyncStream<Progress>.makeStream()
        let bar = Task { @MainActor in
            for await progress in stream {
                while !Task.isCancelled { onProgress(progress.fractionCompleted); try? await Task.sleep(for: .milliseconds(300)) }
            }
        }
        defer { bar.cancel(); found.finish() }
        let (file, response) = try await URLSession(configuration: .ephemeral).download(from: source, delegate: Watch { found.yield($0) })
        defer { try? FileManager.default.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure(errorDescription: "Hugging Face did not send the model.") }
        guard try await Task.detached(operation: { try fingerprint(file) }).value == model.sha else { throw Failure(errorDescription: "The download was damaged. Please try again.") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: model.file)
        try FileManager.default.moveItem(at: file, to: model.file)
    }

    static func fingerprint(_ file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let part = try handle.read(upToCount: 4_000_000), !part.isEmpty { hash.update(data: part) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
