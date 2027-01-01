// The microphone: the one you chose, or whichever macOS is using. If it changes while you talk, Wilma moves to the new one and carries on.
import AVFoundation
import CoreAudio

final class Microphone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    struct Device: Identifiable, Equatable { let id, name: String }

    static var connected: [Device] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
            .map { Device(id: $0.uniqueID, name: $0.localizedName) }
    }
    /// What macOS uses.
    static var standard: Device? { AVCaptureDevice.default(for: .audio).map { Device(id: $0.uniqueID, name: $0.localizedName) } }
    /// What Wilma uses: your choice if it is connected, otherwise macOS's.
    static var current: Device? {
        let chosen = Pref.text("microphone")
        #if TESTHOOKS
        if pretendNone { return nil }
        #endif
        return chosen.isEmpty ? standard : connected.first { $0.id == chosen } ?? standard
    }
    #if TESTHOOKS
    nonisolated(unsafe) static var pretendNone = false
    #endif
    static func choose(_ device: Device?) {
        Pref.store.set(device?.id ?? "", forKey: "microphone"); Pref.store.set(device?.name ?? "", forKey: "microphoneName")
        NotificationCenter.default.post(name: changed, object: nil)
    }

    /// Posted when a microphone comes, goes or is chosen, here or in System Settings.
    static let changed = Notification.Name("wilma.microphone.changed")
    private static let watching: Void = {
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in NotificationCenter.default.post(name: changed, object: nil) }
        }
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.global()) { _, _ in NotificationCenter.default.post(name: changed, object: nil) }
    }()
    static func watch() { _ = watching }

    // MARK: Recording

    private let session = AVCaptureSession(), output = AVCaptureAudioDataOutput()
    private let control = DispatchQueue(label: "wilma.microphone"), sound = DispatchQueue(label: "wilma.sound", qos: .userInteractive)
    private let format: AVAudioFormat, onSound: @Sendable (AVAudioPCMBuffer) -> Void, onLevel: @Sendable (CGFloat) -> Void, onMove: @Sendable (String?) -> Void
    private var device: Device?, observers: [NSObjectProtocol] = [], stopped = false   // used on `control`
    private var gathered: AVAudioPCMBuffer?                                             // used on `sound`
    private var loudest: Int32 = 0                                                      // used on `sound`

    /// `onMove` gets the name of the microphone now in use, or nil if none is left.
    init(format: AVAudioFormat, onSound: @escaping @Sendable (AVAudioPCMBuffer) -> Void, onLevel: @escaping @Sendable (CGFloat) -> Void, onMove: @escaping @Sendable (String?) -> Void) {
        self.format = format; self.onSound = onSound; self.onLevel = onLevel; self.onMove = onMove
        super.init()
    }

    func start() async throws {
        Microphone.watch()
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
            control.async { reply.resume(with: Result { try self.open() }) }
        }
    }

    private func open() throws {
        guard !stopped else { throw CancellationError() }
        // macOS turns the sound into what the transcriber wants, whatever the microphone gives.
        let want = format.streamDescription.pointee
        output.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: want.mSampleRate, AVNumberOfChannelsKey: want.mChannelsPerFrame,
                                AVLinearPCMBitDepthKey: want.mBitsPerChannel, AVLinearPCMIsFloatKey: want.mFormatFlags & kAudioFormatFlagIsFloat != 0,
                                AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: !format.isInterleaved]
        output.setSampleBufferDelegate(self, queue: sound)
        guard session.canAddOutput(output) else { throw Failure(errorDescription: "The microphone could not be opened") }
        session.addOutput(output)
        try use(Microphone.current)
        let center = NotificationCenter.default
        observers = [center.addObserver(forName: Microphone.changed, object: nil, queue: nil) { [weak self] _ in self?.reconsider() },
                     center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] _ in self?.reconsider(force: true) }]
        session.startRunning()
        guard session.isRunning else { close(); throw Failure(errorDescription: "The microphone could not be opened. Another app may be using it") }
    }

    private func use(_ next: Device?) throws {
        guard let next, let found = AVCaptureDevice(uniqueID: next.id) else { throw Failure(errorDescription: "No microphone found") }
        let input = try AVCaptureDeviceInput(device: found)
        session.beginConfiguration(); defer { session.commitConfiguration() }
        session.inputs.forEach(session.removeInput)
        guard session.canAddInput(input) else { device = nil; throw Failure(errorDescription: "\(next.name) could not be opened") }
        session.addInput(input); device = next
    }

    /// Moves to another microphone if the one in use has gone, or you picked a different one.
    private func reconsider(force: Bool = false) {
        control.async {
            guard !self.stopped else { return }
            let next = Microphone.current
            guard force || next != self.device else { return }
            do {
                try self.use(next)
                if !self.session.isRunning { self.session.startRunning() }
                self.onMove(next?.name)
            } catch { self.device = nil; self.onMove(nil) }
        }
    }

    private func close() {
        stopped = true
        observers.forEach(NotificationCenter.default.removeObserver); observers = []
        if session.isRunning { session.stopRunning() }
    }

    /// Stops, and hands over the last of the sound. Returns whether anything but silence was heard. A device that hangs can't hold this up.
    func stop() async -> Bool {
        await withCheckedContinuation { (reply: CheckedContinuation<Bool, Never>) in
            let once = Once(reply)
            control.async {
                self.close()
                self.sound.async { self.flush(); once.answer(self.loudest > 4) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { once.answer(true) }
        }
    }
    private final class Once: @unchecked Sendable {
        private let lock = NSLock(); private var reply: CheckedContinuation<Bool, Never>?
        init(_ reply: CheckedContinuation<Bool, Never>) { self.reply = reply }
        func answer(_ value: Bool) { lock.withLock { let waiting = reply; reply = nil; return waiting }?.resume(returning: value) }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        let count = AVAudioFrameCount(CMSampleBufferGetNumSamples(sample))
        guard count > 0, let piece = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { return }
        piece.frameLength = count
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(count), into: piece.mutableAudioBufferList) == noErr else { return }
        // Pieces come a hundred times a second. Pass on fewer, larger ones.
        if let gathered, gathered.frameCapacity - gathered.frameLength < count { flush() }
        if gathered == nil { gathered = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(count, AVAudioFrameCount(format.sampleRate / 20))); gathered?.frameLength = 0 }
        guard let gathered else { return }
        let size = Int(format.streamDescription.pointee.mBytesPerFrame), at = Int(gathered.frameLength) * size
        gathered.frameLength += count
        for (from, to) in zip(UnsafeMutableAudioBufferListPointer(piece.mutableAudioBufferList), UnsafeMutableAudioBufferListPointer(gathered.mutableAudioBufferList)) {
            if let from = from.mData, let to = to.mData { memcpy(to + at, from, Int(count) * size) }
        }
        if gathered.frameLength == gathered.frameCapacity { flush() }
    }

    private func flush() {
        guard let full = gathered, full.frameLength > 0 else { return }
        gathered = nil
        onSound(full)
        var sum = 0.0
        if let samples = full.int16ChannelData?[0] {
            for i in 0..<Int(full.frameLength) { let s = Int32(samples[i]); loudest = max(loudest, abs(s)); sum += Double(s * s) }
            sum /= 32768 * 32768
        } else if let samples = full.floatChannelData?[0] {
            for i in 0..<Int(full.frameLength) { let s = Double(samples[i]); loudest = max(loudest, Int32(min(1, abs(s)) * 32767)); sum += s * s }
        }
        onLevel(CGFloat(min(1, (sum / Double(full.frameLength)).squareRoot() * 12)))
    }
}
