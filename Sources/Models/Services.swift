// Other AI services, and apps on this Mac, that speak the same format as OpenAI. You add the key and pick the model.
import Foundation
import Security

struct Service: Identifiable, Equatable {
    let id, name: String
    var home = "", keyPage = ""
    var speech = ""                     // the model that turns speech into text, if it has one

    static let answers = [
        Service(id: "openai", name: "OpenAI", home: "https://api.openai.com/v1", keyPage: "https://platform.openai.com/api-keys", speech: "gpt-transcribe"),
        Service(id: "deepseek", name: "DeepSeek", home: "https://api.deepseek.com", keyPage: "https://platform.deepseek.com/api_keys"),
        Service(id: "gemini", name: "Gemini", home: "https://generativelanguage.googleapis.com/v1beta/openai", keyPage: "https://aistudio.google.com/apikey"),
        Service(id: "groq", name: "Groq", home: "https://api.groq.com/openai/v1", keyPage: "https://console.groq.com/keys", speech: "whisper-large-v3-turbo"),
        Service(id: "openrouter", name: "OpenRouter", home: "https://openrouter.ai/api/v1", keyPage: "https://openrouter.ai/settings/keys"),
        Service(id: "lmstudio", name: "LM Studio", home: "http://127.0.0.1:1234/v1"),
        Service(id: "custom", name: "Another service"),
    ]
    /// A Whisper server you run yourself. Apart from the others because it only transcribes.
    static let whisper = Service(id: "whisper", name: "Your own server", home: "http://127.0.0.1:8080/v1", speech: "whisper-1")
    /// Whisper or Parakeet, run by Wilma itself. See Whisper.swift.
    static let mac = Service(id: "whisper-mac", name: "Parakeet or Whisper, on this Mac", speech: "whisper")
    static var transcribers: [Service] { [mac] + answers.filter { !$0.speech.isEmpty } + [whisper] }

    // MARK: What you chose

    var editable: Bool { self == Service.whisper || id == "custom" }
    var address: String { let typed = editable ? Pref.text("address." + id) : ""; return typed.isEmpty ? home : typed }
    var model: String { Pref.text("model." + id) }

    /// Only encrypted connections, except to this Mac.
    var url: URL? {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespaces)), let host = url.host, !host.isEmpty, url.user == nil else { return nil }
        return url.scheme == "https" || (url.scheme == "http" && Service.thisMac(host)) ? url : nil
    }
    private static func thisMac(_ host: String) -> Bool { ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host.lowercased()) }
    var isLocal: Bool {
        if self == Service.mac { return true }
        #if TESTHOOKS
        if ProcessInfo.processInfo.environment["TEST_CLOUD"] != nil { return false }
        #endif
        return thisMacOnly
    }
    private var thisMacOnly: Bool { url?.host.map(Service.thisMac) ?? false }

    /// What to call it in a sentence.
    var called: String { editable ? url?.host ?? "This service" : name }

    /// Why this can't be used yet, or nil if it can.
    func problem(speaking: Bool = false) -> String? {
        if self == Service.mac { return Whisper.model.problem }
        let page = speaking ? "Transcription" : "Assistant"
        if url == nil { return "\(called) needs an address that starts with https." }
        if !isLocal && !Pref.flag("otherCloud") { return "Other cloud services are off. Turn them on in Settings > \(page)." }
        if !isLocal && key.isEmpty { return "Add your \(called) key in Settings > \(page)." }
        if !speaking && model.isEmpty { return "Choose a \(called) model in Settings > Assistant." }
        return nil
    }
    static func picked(_ choice: String) -> Service? { answers.first { "service:" + $0.id == choice } }
    /// Who transcribes right now, and why.
    static var nowTranscribing: (who: String, why: String) {
        let here = "Your voice never leaves this Mac."
        guard let picked = transcribers.first(where: { $0.id == Pref.text("speech") }) else { return ("Apple, on this Mac", here) }
        if let problem = picked.problem(speaking: true) { return ("Apple, on this Mac", problem + " Until then, Apple transcribes.") }
        if picked == mac { return (Whisper.model.title + ", on this Mac", here + " You see Apple's words while you speak, then \(Whisper.model.title)'s take their place.") }
        return (picked.called, picked.isLocal ? here : "Each recording is sent to \(picked.called) when you finish speaking.")
    }
    /// The service that transcribes, or nil for Apple's transcriber.
    static var transcriber: Service? { transcribers.first { $0.id == Pref.text("speech") && $0.problem(speaking: true) == nil } }

    /// Whether to send a picture of the window. Models that can't see get the words Wilma reads on it instead.
    var seesPictures: Bool { Pref.store.object(forKey: "pictures." + id) as? Bool ?? Service.guessSight(id, model) }
    static func guessSight(_ id: String, _ model: String) -> Bool {
        switch id { case "openai", "gemini": true; case "deepseek": model.contains("flash"); default: false }
    }

    // MARK: Keys, kept in the Keychain

    private static var keys: [String: String] = [:]
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.voiceassistant.services", kSecAttrAccount as String: id]
    }
    var key: String {
        if let known = Service.keys[id] { return known }
        #if TESTHOOKS
        let found = ProcessInfo.processInfo.environment["TEST_KEY"] ?? ""
        #else
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { a, _ in a } as CFDictionary, &item)
        // If the Keychain is locked, ask again next time.
        guard status == errSecSuccess || status == errSecItemNotFound else { return "" }
        let found = (item as? Data).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        #endif
        Service.keys[id] = found
        return found
    }
    /// Saves a key, or removes it if empty. False if the Keychain refused.
    func save(key: String) -> Bool {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        #if !TESTHOOKS
        let gone = SecItemDelete(query as CFDictionary)
        guard gone == errSecSuccess || gone == errSecItemNotFound else { return false }
        Service.keys[id] = ""
        if !key.isEmpty, SecItemAdd(query.merging([kSecValueData as String: Data(key.utf8)]) { a, _ in a } as CFDictionary, nil) != errSecSuccess { return false }
        #endif
        Service.keys[id] = key
        return true
    }

    // MARK: Requests

    /// Never follows a redirect, so a key, picture or recording can't be passed on to another address.
    private final class StayPut: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
    }
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 90; config.httpCookieStorage = nil; config.urlCache = nil
        return URLSession(configuration: config, delegate: StayPut(), delegateQueue: nil)
    }()

    private func request(_ path: String) throws -> URLRequest {
        guard let url else { throw Failure(errorDescription: "\(called) needs an address that starts with https.") }
        var request = URLRequest(url: url.appendingPathComponent(path))
        if !key.isEmpty { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        return request
    }

    private func failure(_ status: Int, _ body: Data, picture: Bool = false) -> Failure {
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let said = (json?["error"] as? [String: Any])?["message"] as? String ?? json?["error"] as? String ?? json?["message"] as? String ?? ""
        let why = switch status {
            case 401, 403: "\(called) didn't accept the key. Check it in Settings > Assistant."
            case 402: "Your \(called) account has no credit left."
            case 429: "\(called) says you have reached a limit. Try again later, or check your account."
            case 300..<400: "\(called) tried to send Wilma to another address, so nothing more was sent."
            default: "\(called) could not answer (error \(status))."
        }
        let hint = picture && (status == 400 || status == 404 || status == 422) ? " If this model can't see pictures, turn that off in Settings > Assistant." : ""
        // Some services repeat part of the key in their message.
        return Failure(errorDescription: why + hint + (said.isEmpty || status == 401 || status == 403 ? "" : "\n" + Secrets.redact(String(said.prefix(300))).text))
    }

    private func connect<T>(_ work: () async throws -> T) async throws -> T {
        do { return try await work() }
        catch let error as URLError where error.code != .cancelled {
            throw Failure(errorDescription: isLocal ? "\(called) isn't answering. Is it running?" : "Could not reach \(called). \(error.localizedDescription)")
        }
    }

    /// The names of the models on offer, without the ones that can't chat.
    func models() async throws -> [String] {
        try await connect {
            let (data, response) = try await Service.session.data(for: request("models"))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw failure(status, data) }
            let list = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["data"] as? [[String: Any]] ?? []
            let others = #"embed|whisper|tts|transcribe|moderation|dall-e|image|audio|realtime|sora|veo|imagen|guard"#
            return list.compactMap { $0["id"] as? String }.map { $0.hasPrefix("models/") ? String($0.dropFirst(7)) : $0 }
                .filter { $0.range(of: others, options: [.regularExpression, .caseInsensitive]) == nil }.sorted()
        }
    }

    func stream(_ prompt: String, image: Data?, onText: @escaping @MainActor (String) -> Void) async throws {
        var request = try request("chat/completions")
        request.httpMethod = "POST"; request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let content: Any = image.map { [["type": "text", "text": prompt], ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + $0.base64EncodedString()]]] } ?? prompt
        var body: [String: Any] = ["model": model, "stream": true, "messages": [["role": "system", "content": systemPrompt], ["role": "user", "content": content]]]
        // DeepSeek thinks at length unless told not to, which is slow for a quick question.
        if id == "deepseek" { body["thinking"] = ["type": "disabled"] }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        try await connect {
            let (bytes, response) = try await Service.session.bytes(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                var said = Data()
                for try await byte in bytes { said.append(byte); if said.count > 20_000 { break } }
                throw failure(status, said, picture: image != nil)
            }
            var got = false
            for try await line in bytes.lines where line.hasPrefix("data:") {
                let part = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if part == "[DONE]" { break }
                guard let event = (try? JSONSerialization.jsonObject(with: Data(part.utf8))) as? [String: Any] else { continue }
                if event["error"] != nil { throw failure(500, Data(part.utf8)) }
                let delta = (event["choices"] as? [[String: Any]])?.first?["delta"] as? [String: Any]
                if let text = delta?["content"] as? String, !text.isEmpty { got = true; await onText(text) }
            }
            try Task.checkCancellation()
            if !got { throw Failure(errorDescription: "\(called) sent an empty answer.") }
        }
    }

    /// Transcribes again what Apple already heard. Whisper sometimes repeats one phrase and drops the rest, so a result missing much of it is refused.
    func improve(_ heard: String, _ sound: Data) async throws -> String {
        let text = try await transcribe(sound)
        // Counted in groups of three letters, which works in languages without spaces too.
        func variety(_ text: String) -> Int { let c = Array(text.lowercased()); return c.count < 3 ? 0 : Set((0...c.count - 3).map { String(c[$0..<$0 + 3]) }).count }
        if text.isEmpty || (heard.count > 100 && (text.count * 3 < heard.count * 2 || variety(text) * 2 < variety(heard))) {
            throw Failure(errorDescription: (self == Service.mac ? Whisper.model.title : called) + " missed some of that.")
        }
        return text
    }

    /// Turns a recording into text.
    private func transcribe(_ sound: Data) async throws -> String {
        if self == Service.mac { return try await Whisper.transcribe(sound) }
        let language = Voice.spoken, names = Voice.hints
        // The limit OpenAI and Groq set, which is about 13 minutes.
        guard sound.count < 25_000_000 else { throw Failure(errorDescription: "That was too long for \(called).") }
        var request = try request("audio/transcriptions"), body = Data()
        let edge = "wilma-" + UUID().uuidString
        func field(_ name: String, _ value: String) { body.append(Data("--\(edge)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8)) }
        let model = self.model.isEmpty || self != Service.whisper ? speech : self.model
        field("model", model); field("response_format", "json")
        let newer = model == "gpt-transcribe"   // takes lists where the others take one value
        if let language, language.count == 2 { field(newer ? "languages[]" : "language", language) }
        if newer { names.forEach { field("keywords[]", $0) } } else if !names.isEmpty { field("prompt", names.joined(separator: ", ")) }
        body.append(Data("--\(edge)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(sound); body.append(Data("\r\n--\(edge)--\r\n".utf8))
        request.httpMethod = "POST"; request.setValue("multipart/form-data; boundary=" + edge, forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return try await connect {
            let (data, response) = try await Service.session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw failure(status, data) }
            guard let text = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["text"] as? String else { throw Failure(errorDescription: "\(called) sent something unexpected.") }
            return Service.oneLine(text)
        }
    }

    /// Whisper breaks lines in the middle of sentences. Typed into a chat, that could send half a message.
    static func oneLine(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}
