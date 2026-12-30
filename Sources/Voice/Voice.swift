// Microphone to text with Apple's on-device transcriber. Audio never leaves the Mac.
import AVFoundation
import Speech
import Synchronization

/// Whether any sound has reached the transcriber. Set from the audio thread.
private final class Heard: Sendable {
    private let flag = Atomic(false)
    var any: Bool { flag.load(ordering: .acquiring) }
    func mark() { flag.store(true, ordering: .releasing) }
}

/// The transcriber never finished.
struct Stuck: LocalizedError { let errorDescription: String? = "Transcription got stuck. Please try again" }

@MainActor final class Voice {
    private(set) var downloading = false
    private let engine = AVAudioEngine()
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<String, Error>?
    private var heard = Heard()

    private func transcriber() async throws -> SpeechTranscriber {
        var locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current)
        if locale == nil { locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) }
        guard let locale else { throw Failure(errorDescription: "Apple speech recognition is not available") }
        let module = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            downloading = true; defer { downloading = false }
            try await request.downloadAndInstall()
        }
        return module
    }

    /// Downloads the speech model if needed, so the first real use is quick.
    func prepare() async { do { _ = try await transcriber() } catch { print("speech:", error) } }

    private func begin(_ onText: @escaping @MainActor (String) -> Void) async throws -> AVAudioFormat {
        let module = try await transcriber()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
        else { throw Failure(errorDescription: "No usable audio format") }
        let analyzer = SpeechAnalyzer(modules: [module])
        if !Pref.names.isEmpty {
            let context = AnalysisContext(); context.contextualStrings[.general] = Pref.names
            try await analyzer.setContext(context)
        }
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        input = continuation; self.analyzer = analyzer; heard = Heard()
        results = Task { @MainActor in
            var final = "", pending = ""
            for try await result in module.results {
                let text = String(result.text.characters)
                if result.isFinal { final += text; pending = "" } else { pending = text }
                onText(final + pending)
            }
            return (final + pending).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        try await analyzer.start(inputSequence: stream)
        return format
    }

    private nonisolated static func convert(_ buffer: AVAudioPCMBuffer, _ converter: AVAudioConverter, _ format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var used = false, error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if used { status.pointee = .noDataNow; return nil }
            used = true; status.pointee = .haveData; return buffer
        }
        return error == nil ? out : nil
    }

    private nonisolated static func tap(_ node: AVAudioInputNode, _ source: AVAudioFormat, _ converter: AVAudioConverter,
                                        _ target: AVAudioFormat, _ input: AsyncStream<AnalyzerInput>.Continuation, _ heard: Heard,
                                        _ onLevel: @escaping @MainActor (CGFloat) -> Void) {
        node.installTap(onBus: 0, bufferSize: 2048, format: source) { buffer, _ in
            if let out = convert(buffer, converter, target) { input.yield(AnalyzerInput(buffer: out)); heard.mark() }
            guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            var sum: Float = 0
            for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
            let level = CGFloat(min(1, (sum / Float(buffer.frameLength)).squareRoot() * 12))
            Task { @MainActor in onLevel(level) }
        }
    }

    func start(onLevel: @escaping @MainActor (CGFloat) -> Void, onText: @escaping @MainActor (String) -> Void) async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw Failure(errorDescription: "Allow Microphone for Wilma in System Settings") }
        let format = try await begin(onText)
        try Task.checkCancellation()
        let node = engine.inputNode, source = node.outputFormat(forBus: 0)
        guard source.sampleRate > 0, let converter = AVAudioConverter(from: source, to: format), let input
        else { throw Failure(errorDescription: "No microphone found") }
        Voice.tap(node, source, converter, format, input, heard, onLevel)
        engine.prepare()
        try engine.start()
    }

    /// Stops listening and returns everything that was said.
    func finish() async throws -> String {
        stopMicrophone()
        // Apple's analyzer never finishes if it was given no sound, and the next recording waits for this one.
        guard let analyzer, heard.any else { await cancel(); return "" }
        let results = self.results
        self.analyzer = nil; self.results = nil
        // Never let one stuck recording block every later one: after ten seconds, give up on it and move on.
        return try await withCheckedThrowingContinuation { (reply: CheckedContinuation<String, Error>) in
            var waiting = true
            func answer(_ result: Result<String, Error>) { if waiting { waiting = false; reply.resume(with: result) } }
            let limit = Task { @MainActor in
                try await Task.sleep(for: .seconds(10))
                answer(.failure(Stuck()))
                results?.cancel(); await analyzer.cancelAndFinishNow()
            }
            Task { @MainActor in
                do {
                    try await analyzer.finalizeAndFinishThroughEndOfInput()
                    answer(.success(try await results?.value ?? ""))
                } catch { answer(.failure(error)) }
                limit.cancel()
            }
        }
    }

    /// Stops listening and throws away what was said.
    func cancel() async {
        stopMicrophone()
        results?.cancel()
        await analyzer?.cancelAndFinishNow()
        analyzer = nil; results = nil
    }

    private func stopMicrophone() {
        if engine.isRunning { engine.inputNode.removeTap(onBus: 0); engine.stop() }
        input?.finish(); input = nil
    }

    #if TESTHOOKS
    /// Test builds only: transcribe an audio file through the same pipeline.
    func transcribe(file url: URL) async throws -> String {
        let format = try await begin { _ in }
        let file = try AVAudioFile(forReading: url)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              let converter = AVAudioConverter(from: file.processingFormat, to: format) else { return "" }
        try file.read(into: buffer)
        if let out = Voice.convert(buffer, converter, format) { input?.yield(AnalyzerInput(buffer: out)); heard.mark() }
        return try await finish()
    }

    /// Test builds only: feed a file at speaking speed and report when the first words appear.
    func timeFirstWords(file url: URL) async throws {
        let began = Date()
        var first: Double?, updates = 0
        let format = try await begin { text in if !text.isEmpty { updates += 1; if first == nil { first = Date().timeIntervalSince(began) } } }
        let setup = Date().timeIntervalSince(began)
        let file = try AVAudioFile(forReading: url)
        guard let converter = AVAudioConverter(from: file.processingFormat, to: format) else { return }
        while file.framePosition < file.length, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 2048) {
            try file.read(into: buffer)
            if let out = Voice.convert(buffer, converter, format) { input?.yield(AnalyzerInput(buffer: out)); heard.mark() }
            try await Task.sleep(for: .seconds(Double(buffer.frameLength) / file.processingFormat.sampleRate))
        }
        let spoken = Date().timeIntervalSince(began)
        _ = try await finish()
        print(String(format: "setup %.2fs, first words %.2fs, %d updates during %.1fs of speech", setup, first ?? -1, updates, spoken))
    }
    #endif
}
