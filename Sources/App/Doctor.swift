// Notices freezes, crashes and stuck recordings, gets Wilma going again, and has Claude Code prepare a fix.
// Claude works on a copy of the source, without a shell. Nothing is installed until you agree.
import AppKit
import Synchronization

@MainActor enum Doctor {
    nonisolated static let folder: URL = {
        #if TESTHOOKS
        if let path = ProcessInfo.processInfo.environment["TEST_REPAIR"] { return URL(fileURLWithPath: path) }
        #endif
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Wilma/Repair")
    }()
    nonisolated private static let incidents = folder.appendingPathComponent("incidents")
    nonisolated private static let trail = Mutex<[String]>([])
    nonisolated private static let beats = Atomic(0)
    static var changed: () -> Void = {}

    // MARK: What happened

    /// Remembers a step for the next report. Only fixed text fits here, so your words can never end up in one.
    nonisolated static func note(_ step: StaticString) {
        let line = Date().formatted(.iso8601) + " \(step)"
        trail.withLock { $0.append(line); if $0.count > 60 { $0.removeFirst() } }
    }

    /// Writes down what went wrong. Errors are kept as a domain and number, not their message.
    @discardableResult nonisolated static func report(_ kind: StaticString, _ detail: StaticString, error: Error? = nil, attach: String = "") -> URL? {
        let stamp = Date().formatted(Date.VerbatimFormatStyle(format: "\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)", timeZone: .current, calendar: Calendar(identifier: .gregorian)))
        let place = incidents.appendingPathComponent("\(stamp)-\(kind)")
        var text = "Kind: \(kind)\nWhat: \(detail)\nmacOS: \(ProcessInfo.processInfo.operatingSystemVersionString)\n"
        if let error { let e = error as NSError; text += "Error: \(e.domain) \(e.code)\n" }
        text += "\nSteps before it:\n" + trail.withLock { $0.joined(separator: "\n") } + "\n"
        if !attach.isEmpty { text += "\nDiagnostics:\n" + attach.prefix(60_000) + "\n" }
        text = text.replacingOccurrences(of: NSHomeDirectory(), with: "~").replacingOccurrences(of: NSUserName(), with: "user")
        do {
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try text.write(to: place.appendingPathComponent("incident.txt"), atomically: true, encoding: .utf8)
            return place
        } catch { return nil }
    }

    // MARK: Getting going again

    /// Call once at launch.
    static func start() {
        try? FileManager.default.createDirectory(at: incidents, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        findCrash()
        // Outlives Wilma, and reopens it after a freeze or a crash but not after you quit.
        run("guard", ["\(getpid())", Bundle.main.bundlePath])
        watch()
        repairNext()
    }

    private static func findCrash() {
        let reports = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
        let seen = Pref.store.object(forKey: "crashesSeen") as? Date
        Pref.store.set(Date(), forKey: "crashesSeen")
        guard let seen, let files = try? FileManager.default.contentsOfDirectory(at: reports, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let new = files.filter { $0.lastPathComponent.hasPrefix("VoiceAssistant-") && $0.pathExtension == "ips" && modified($0) > seen }
        guard let latest = new.max(by: { modified($0) < modified($1) }), let text = try? String(contentsOf: latest, encoding: .utf8) else { return }
        report("crash", "Wilma quit unexpectedly. The macOS crash report is below.", attach: text)
    }
    nonisolated private static func modified(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }

    /// A thread of its own asks the main one to answer every two seconds.
    static func watch(patience: Int = 8, every: Double = 2) {
        Thread.detachNewThread {
            var missed = 0
            while true {
                let before = beats.load(ordering: .relaxed)
                DispatchQueue.main.async { beats.add(1, ordering: .relaxed) }
                Thread.sleep(forTimeInterval: every)
                missed = beats.load(ordering: .relaxed) == before ? missed + 1 : 0
                if missed == patience { frozen() }
            }
        }
    }

    nonisolated private static func frozen() {
        let before = beats.load(ordering: .relaxed)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("wilma-freeze-\(getpid()).txt")
        let sample = Process()
        sample.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        sample.arguments = ["\(getpid())", "1", "-file", file.path]
        sample.standardOutput = FileHandle.nullDevice; sample.standardError = FileHandle.nullDevice
        if (try? sample.run()) != nil { sample.waitUntilExit() }
        let stacks = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        try? FileManager.default.removeItem(at: file)
        report("freeze", "The main thread stopped answering for about 16 seconds. A sample of every thread is below.", attach: stacks)
        // It may have come back while being sampled. If not, leave, and the guard opens a fresh copy.
        guard beats.load(ordering: .relaxed) == before else { return }
        try? Data().write(to: folder.appendingPathComponent("relaunch"))
        _exit(1)
    }

    // MARK: Repairs

    struct Repair {
        let place: URL
        var status: String { ((try? String(contentsOf: place.appendingPathComponent("status"), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        var summary: String { (try? String(contentsOf: place.appendingPathComponent("summary.txt"), encoding: .utf8)) ?? "" }
        func set(_ status: String) { try? status.write(to: place.appendingPathComponent("status"), atomically: true, encoding: .utf8) }
    }
    static var all: [Repair] {
        ((try? FileManager.default.contentsOfDirectory(at: incidents, includingPropertiesForKeys: nil)) ?? [])
            .filter(\.hasDirectoryPath).sorted { $0.lastPathComponent > $1.lastPathComponent }.map(Repair.init)
    }
    static var ready: Repair? { all.first { $0.status == "ready" } }
    static var source: String { Bundle.main.object(forInfoDictionaryKey: "SourceFolder") as? String ?? "" }

    /// Sends the newest new problem to Claude: each kind once a day, and three a day at most.
    static func repairNext() {
        guard Pref.flag("selfRepair"), !Pref.localOnly, FileManager.default.fileExists(atPath: source + "/Sources") else { return }
        let known = all, waiting = known.filter { $0.status.isEmpty }
        guard let next = waiting.first else { return }
        waiting.dropFirst().forEach { $0.set("skipped") }
        func kind(_ r: Repair) -> String { String(r.place.lastPathComponent.dropFirst(16)) }
        let today = known.filter { !["", "skipped"].contains($0.status) && modified($0.place.appendingPathComponent("incident.txt")) > Date().addingTimeInterval(-86_400) }
        guard today.count < 3, !today.contains(where: { kind($0) == kind(next) || $0.status == "working" }) else { next.set("skipped"); return }
        next.set("working")
        run("diagnose", [next.place.path, source, claudePath]) { changed() }
    }

    static func install(_ repair: Repair) { repair.set("installing"); run("install", [repair.place.path, source]) { changed() } }

    /// Runs a copy of the bundled script, because installing replaces the app it came from.
    private static func run(_ job: String, _ arguments: [String], done: (@MainActor () -> Void)? = nil) {
        guard let bundled = Bundle.main.url(forResource: "repair", withExtension: "sh"), let script = try? Data(contentsOf: bundled) else { return }
        let copy = folder.appendingPathComponent("\(job).sh"), process = Process()
        try? script.write(to: copy, options: .atomic)
        process.executableURL = URL(fileURLWithPath: "/bin/sh"); process.arguments = [copy.path, job, folder.path] + arguments
        process.standardInput = FileHandle.nullDevice; process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        if let done { process.terminationHandler = { _ in Task { @MainActor in done() } } }
        try? process.run()
    }
}
