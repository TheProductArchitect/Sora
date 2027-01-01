// Runs the few programs Wilma needs (Whisper, Claude Code, its repair script) without lending them its permissions.
// macOS normally treats a program Wilma starts as Wilma itself, so a tampered one could use its screen, microphone and keyboard access.
import Foundation

final class Child: @unchecked Sendable {
    let pid: pid_t
    let input: FileHandle, output: FileHandle      // what it reads, and what it prints
    private let lock = NSLock()
    private var ended: Int32?, waiting: [CheckedContinuation<Int32, Never>] = []

    /// Starts a program that answers for itself to macOS. `offline` also keeps it from the network, your files and writing anything.
    init(_ program: String, _ arguments: [String], folder: String = NSTemporaryDirectory(), offline reading: [String]? = nil) throws {
        var words = [program] + arguments
        if let reading { words = ["/usr/bin/sandbox-exec", "-p", Self.rules(reading)] + words }
        let feed = Pipe(), print = Pipe()
        var actions: posix_spawn_file_actions_t?, attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions); posix_spawnattr_init(&attributes)
        defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attributes) }
        posix_spawn_file_actions_adddup2(&actions, feed.fileHandleForReading.fileDescriptor, 0)
        posix_spawn_file_actions_adddup2(&actions, print.fileHandleForWriting.fileDescriptor, 1)
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addchdir_np(&actions, folder)
        // Only those three are passed on, and it leads a group of its own so everything it starts can be stopped with it.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attributes, 0)
        // The same call Chromium and Xcode's debugger use. Without it, nothing is started.
        typealias Disclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
        guard let call = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim"),
              unsafeBitCast(call, to: Disclaim.self)(&attributes, 1) == 0 else { throw Failure(errorDescription: "macOS would not start it safely") }
        var made: pid_t = 0
        var argv = words.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        let result = posix_spawn(&made, words[0], &actions, &attributes, &argv, environ)
        guard result == 0 else { throw Failure(errorDescription: "\((program as NSString).lastPathComponent) could not start: \(String(cString: strerror(result)))") }
        pid = made; input = feed.fileHandleForWriting; output = print.fileHandleForReading
        try? feed.fileHandleForReading.close(); try? print.fileHandleForWriting.close()
        // If it stops early, writing to it should fail, not take Wilma down.
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
        Thread.detachNewThread { [self] in
            var status: Int32 = 0
            while waitpid(made, &status, 0) < 0 && errno == EINTR {}
            let code = status & 0x7f == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
            let all = lock.withLock { ended = code; defer { waiting = [] }; return waiting }
            all.forEach { $0.resume(returning: code) }
        }
    }

    private static func rules(_ reading: [String]) -> String {
        func quoted(_ path: String) -> String { "\"" + path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        let home = quoted(NSHomeDirectory()), allowed = reading.map { "(literal " + quoted(URL(fileURLWithPath: $0).resolvingSymlinksInPath().path) + ")" }.joined(separator: " ")
        // macOS keeps prepared graphics code here. Without it, every transcription takes eight seconds longer.
        var place = [CChar](repeating: 0, count: Int(PATH_MAX)), graphics = ""
        if confstr(_CS_DARWIN_USER_CACHE_DIR, &place, place.count) > 0, let real = realpath(String(cString: place) + "com.apple.metal", nil) {
            graphics = "(allow file-write* file-read-data (subpath " + quoted(String(cString: real)) + "))"; free(real)
        }
        return "(version 1)(allow default)(deny network*)(deny file-write*)(allow file-write* (literal \"/dev/null\"))(deny file-read-data (subpath \(home)) (subpath \"/Volumes\"))(allow file-read-data \(allowed))\(graphics)"
    }

    var isRunning: Bool { lock.withLock { ended == nil } }
    /// Its exit code once it has ended, or 128 and the signal that ended it.
    func wait() async -> Int32 {
        await withCheckedContinuation { reply in
            if let code = lock.withLock({ () -> Int32? in if ended == nil { waiting.append(reply) }; return ended }) { reply.resume(returning: code) }
        }
    }
    /// Asks it to stop, and insists if it hasn't a moment later.
    func stop() {
        guard isRunning else { return }
        killpg(pid, SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { [self] in if isRunning { killpg(pid, SIGKILL) } }
    }

    /// Gives it `data` and collects what it prints, up to a limit in size and time.
    func answer(to data: Data, within seconds: Double, limit: Int = 2_000_000) async -> (code: Int32, said: Data, late: Bool) {
        let late = Flag(), over = Flag()
        let timer = Task { try await Task.sleep(for: .seconds(seconds)); late.set(); stop() }
        defer { timer.cancel() }
        let said = await withTaskCancellationHandler {
            async let given: Void = Task.detached { [input] in try? input.write(contentsOf: data); try? input.close() }.value
            let said = await Task.detached { [self] in
                var said = Data()
                while let more = try? output.read(upToCount: 65_536), !more.isEmpty { said += more; if said.count > limit { over.set(); stop(); return Data() } }
                return said
            }.value
            await given
            return said
        } onCancel: { stop() }
        let code = await wait()
        return (over.on ? 1 : code, said, late.on)
    }
    private final class Flag: @unchecked Sendable { private let lock = NSLock(); private var value = false; var on: Bool { lock.withLock { value } }; func set() { lock.withLock { value = true } } }
}
