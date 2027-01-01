// Microphone to text with Apple's on-device transcribers. The recording is only kept, in memory, if you chose another service to transcribe it.
import AVFoundation
import Speech
import Synchronization

/// Whether any sound has reached the transcriber. Set from the audio thread.
private final class Heard: Sendable {
    private let flag = Atomic(false)
    var any: Bool { flag.load(ordering: .acquiring) }
    func mark() { flag.store(true, ordering: .releasing) }
}

/// What was said, kept in memory for a service that transcribes. Written from the audio thread.
private final class Tape: @unchecked Sendable {
    private let lock = NSLock()
    private var sound = Data(), rate = 0
    func add(_ buffer: AVAudioPCMBuffer) {
        guard let samples = buffer.int16ChannelData?[0], buffer.format.channelCount == 1 else { return }
        lock.withLock { rate = Int(buffer.format.sampleRate); sound.append(Data(bytes: samples, count: Int(buffer.frameLength) * 2)) }
    }
    /// The recording as a WAV file.
    var wav: Data? {
        lock.withLock {
            guard !sound.isEmpty else { return nil }
            func number<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
            var file = Data("RIFF".utf8)
            file += number(UInt32(36 + sound.count)); file += Data("WAVEfmt ".utf8); file += number(UInt32(16))
            file += number(UInt16(1)); file += number(UInt16(1))                     // plain samples, one channel
            file += number(UInt32(rate)); file += number(UInt32(rate * 2)); file += number(UInt16(2)); file += number(UInt16(16))
            file += Data("data".utf8); file += number(UInt32(sound.count)); file += sound
            return file
        }
    }
}

/// Apple's two transcribers: the newer one, and the one behind the keyboard's dictation, which knows more languages.
private enum Ear {
    case newer(SpeechTranscriber), dictation(DictationTranscriber)
    var module: any SpeechModule { switch self { case .newer(let m): m; case .dictation(let m): m } }

    static func find() async -> Ear? {
        let chosen = Pref.text("language")
        for locale in [chosen.isEmpty ? Locale.current : Locale(identifier: chosen), Locale(identifier: "en-US")] {
            #if TESTHOOKS
            let newer = ProcessInfo.processInfo.environment["TEST_DICTATION"] == nil
            #else
            let newer = true
            #endif
            if newer, let found = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
                return .newer(SpeechTranscriber(locale: found, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: []))
            }
            if let found = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
                return .dictation(DictationTranscriber(locale: found, preset: .progressiveLongDictation))
            }
        }
        return nil
    }
}

/// The transcriber never finished.
struct Stuck: LocalizedError { let errorDescription: String? = "Transcription got stuck. Please try again" }

@MainActor final class Voice {
    private(set) var downloading = false
    private let keeps: Bool
    /// Keeps the recording even if Apple is transcribing, to compare others with it.
    init(keeps: Bool = false) { self.keeps = keeps }
    private var engine = AVAudioEngine(), microphone = Voice.microphone()
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<String, Error>?
    private var heard = Heard(), tape: Tape?
    /// The last recording, if a service is going to transcribe it.
    var recording: Data? { tape?.wav }

    /// Which microphone macOS is using, and its sample rate. Asked of macOS each time, as an engine can be out of date.
    private nonisolated static func microphone() -> [Double] {
        func ask<T>(_ object: AudioObjectID, _ what: AudioObjectPropertySelector, _ value: T) -> T {
            var address = AudioObjectPropertyAddress(mSelector: what, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var value = value, size = UInt32(MemoryLayout<T>.size)
            _ = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
            return value
        }
        let device = ask(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice, AudioObjectID(0))
        return [Double(device), ask(device, kAudioDevicePropertyNominalSampleRate, 0.0)]
    }
    /// The language you speak, such as "en".
    nonisolated static var spoken: String? {
        let chosen = Pref.text("language")
        return (chosen.isEmpty ? Locale.current : Locale(identifier: chosen)).language.languageCode?.identifier
    }
    /// Your names and words, as spelling hints.
    nonisolated static var hints: [String] { Pref.names.prefix(50).map { $0.filter { $0 != "<" && $0 != ">" } } }

    private func transcriber() async throws -> Ear {
        guard let ear = await Ear.find() else { throw Failure(errorDescription: "Apple speech recognition is not available") }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [ear.module]) {
            downloading = true; defer { downloading = false }
            try await request.downloadAndInstall()
        }
        return ear
    }

    /// Downloads the speech model if needed, so the first real use is quick.
    func prepare() async { do { _ = try await transcriber() } catch { print("speech:", error) } }

    /// Downloads the model for the chosen language. Returns what went wrong, or nil.
    func getLanguage() async -> String? { do { _ = try await transcriber(); return nil } catch { return error.localizedDescription } }

    /// Languages Apple can transcribe on this Mac, as (identifier, name).
    static func languages() async -> [(id: String, name: String)] {
        let all = Set(await SpeechTranscriber.supportedLocales + DictationTranscriber.supportedLocales).map(\.identifier).filter { !$0.hasPrefix("mul") }
        return all.map { ($0, Locale.current.localizedString(forIdentifier: $0) ?? $0) }.sorted { $0.1 < $1.1 }
    }

    /// Collects words as they are recognised, and returns everything once the recording ends.
    private func collect<R: AsyncSequence>(_ found: R, _ read: @escaping (R.Element) -> (AttributedString, Bool), _ onText: @escaping @MainActor (String) -> Void) -> Task<String, Error> {
        Task { @MainActor in
            var final = "", pending = ""
            for try await result in found {
                let (words, done) = read(result), text = String(words.characters)
                if done { final += text; pending = "" } else { pending = text }
                onText(final + pending)
            }
            return (final + pending).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func begin(_ onText: @escaping @MainActor (String) -> Void) async throws -> AVAudioFormat {
        let ear = try await transcriber(), module = ear.module
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
        else { throw Failure(errorDescription: "No usable audio format") }
        let analyzer = SpeechAnalyzer(modules: [module])
        let words = Voice.hints + (Pref.flag("learn") ? Learn.shared.words.suffix(50) : [])
        if !words.isEmpty {
            let context = AnalysisContext(); context.contextualStrings[.general] = words
            try await analyzer.setContext(context)
        }
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        input = continuation; self.analyzer = analyzer; heard = Heard()
        tape = keeps || Service.transcriber != nil ? Tape() : nil
        switch ear {
        case .newer(let m): results = collect(m.results, { ($0.text, $0.isFinal) }, onText)
        case .dictation(let m): results = collect(m.results, { ($0.text, $0.isFinal) }, onText)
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
                                        _ target: AVAudioFormat, _ input: AsyncStream<AnalyzerInput>.Continuation, _ heard: Heard, _ tape: Tape?,
                                        _ onLevel: @escaping @MainActor (CGFloat) -> Void) {
        node.installTap(onBus: 0, bufferSize: 2048, format: source) { buffer, _ in
            if let out = convert(buffer, converter, target) { tape?.add(out); input.yield(AnalyzerInput(buffer: out)); heard.mark() }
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
        // An engine remembers the microphone it first saw. If you have since connected headphones, using it again would quit Wilma, so make a new one.
        let now = Voice.microphone()
        if now != microphone { engine.stop(); engine = AVAudioEngine(); microphone = now }
        engine.inputNode.removeTap(onBus: 0)         // one may be left if the last recording never got going
        let node = engine.inputNode, source = node.outputFormat(forBus: 0)
        guard source.sampleRate == node.inputFormat(forBus: 0).sampleRate else { throw Failure(errorDescription: "The microphone just changed. Please try again") }
        guard source.sampleRate > 0, let converter = AVAudioConverter(from: source, to: format), let input
        else { throw Failure(errorDescription: "No microphone found") }
        Voice.tap(node, source, converter, format, input, heard, tape, onLevel)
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
        results?.cancel(); tape = nil
        await analyzer?.cancelAndFinishNow()
        analyzer = nil; results = nil
    }

    private func stopMicrophone() {
        if engine.isRunning { engine.inputNode.removeTap(onBus: 0); engine.stop() }
        input?.finish(); input = nil
    }

    #if TESTHOOKS
    /// Test builds only: transcribe an audio file through the same pipeline.
    func transcribe(file url: URL) async throws -> String { try await feed(file: url); return try await finish() }

    func feed(file url: URL) async throws {
        let format = try await begin { _ in }
        let file = try AVAudioFile(forReading: url)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              let converter = AVAudioConverter(from: file.processingFormat, to: format) else { return }
        try file.read(into: buffer)
        if let out = Voice.convert(buffer, converter, format) { tape?.add(out); input?.yield(AnalyzerInput(buffer: out)); heard.mark() }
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
