import AVFoundation
import CoreAudio
import Observation

/// Gapless looping on top of AVAudioEngine, with short fades so nothing ever clicks.
@MainActor
@Observable
public final class LoopPlayer {
    public enum State: Sendable {
        case idle, playing, paused
    }

    public private(set) var state: State = .idle
    public private(set) var currentURL: URL?
    public var volume: Float = 0.6 {
        didSet { engine.mainMixerNode.outputVolume = volume }
    }

    @ObservationIgnored private var engine = AVAudioEngine()
    @ObservationIgnored private var node = AVAudioPlayerNode()
    /// Bumped by every public transition so a superseded one stops after its next await.
    @ObservationIgnored private var transition = 0
    /// Bumped whenever the node is stopped, so stale "segment consumed" callbacks don't re-queue.
    @ObservationIgnored private var streamTicket = 0
    @ObservationIgnored private var streamingURL: URL?
    @ObservationIgnored private var cachedLoop: (url: URL, buffer: AVAudioPCMBuffer)?
    @ObservationIgnored private var fadeTask: Task<Void, Never>?
    @ObservationIgnored private var rebuildTask: Task<Void, Never>?
    @ObservationIgnored private var needsReload = false
    @ObservationIgnored private var timeline: LoopTimeline?
    @ObservationIgnored private var engineObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var deviceObserver: DefaultOutputDeviceObserver?

    public init() {
        configureEngine()
        deviceObserver = DefaultOutputDeviceObserver { [weak self] in
            MainActor.assumeIsolated { self?.scheduleRebuild() }
        }
    }

    /// Seconds into the current sound: moving while playing, frozen while paused, nil when idle.
    /// Not observable; read it when you need it.
    public var position: TimeInterval? {
        guard state != .idle else { return nil }
        return timeline?.position(at: Self.uptime)
    }

    /// Time the Mac has been awake: sleep doesn't move the position.
    private static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    // MARK: Transport

    /// Starts `url` at `position` seconds in (wrapped into the sound's length).
    public func play(_ url: URL, from position: TimeInterval = 0) async throws {
        transition &+= 1
        let current = transition
        if state == .playing {
            await fade(to: 0, over: 0.25)
            guard current == transition else { return }
        }
        stopNode()

        let source: LoopSource
        do {
            source = try await loadSource(url)
        } catch {
            if current == transition {
                state = .idle
                currentURL = nil
            }
            throw error
        }
        guard current == transition else { return }

        try start(source, url: url, from: position)
        await fade(to: 1, over: 0.6)
    }

    public func pause() async {
        guard state == .playing else { return }
        transition &+= 1
        let current = transition
        state = .paused
        await fade(to: 0, over: 0.35)
        guard current == transition else { return }
        timeline?.pause(at: Self.uptime)
        node.pause()
        engine.pause()
    }

    public func resume() async throws {
        guard state == .paused, let url = currentURL else { return }
        if needsReload {
            // The engine was rebuilt during the pause and lost its place; the timeline didn't.
            let position = position ?? 0
            state = .idle
            try await play(url, from: position)
            return
        }
        transition &+= 1
        if !engine.isRunning {
            try engine.start()
        }
        node.play()
        timeline?.resume(at: Self.uptime)
        state = .playing
        await fade(to: 1, over: 0.5)
    }

    public func stop(fadeDuration: TimeInterval = 0.35) async {
        transition &+= 1
        let current = transition
        let wasPlaying = state == .playing
        state = .idle
        currentURL = nil
        timeline = nil
        if wasPlaying {
            await fade(to: 0, over: fadeDuration)
            guard current == transition else { return }
        }
        stopNode()
        engine.stop()
    }

    /// Decodes a short loop ahead of time so the first press of play is instant.
    public func preload(_ url: URL) {
        Task { _ = try? await loadSource(url) }
    }

    public func forget(_ url: URL) {
        if cachedLoop?.url == url {
            cachedLoop = nil
        }
    }

    // MARK: Engine

    private enum LoopSource {
        case memory(AVAudioPCMBuffer)
        case stream(URL, AVAudioFormat, frames: AVAudioFramePosition)

        var format: AVAudioFormat {
            switch self {
            case .memory(let buffer): buffer.format
            case .stream(_, let format, _): format
            }
        }

        /// Frames in one pass of the loop.
        var frames: AVAudioFramePosition {
            switch self {
            case .memory(let buffer): AVAudioFramePosition(buffer.frameLength)
            case .stream(_, _, let frames): frames
            }
        }
    }

    private func configureEngine() {
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: nil)
        engine.mainMixerNode.outputVolume = volume
        engineObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.engineConfigurationChanged() }
        }
    }

    private func loadSource(_ url: URL) async throws -> LoopSource {
        if let cachedLoop, cachedLoop.url == url {
            return .memory(cachedLoop.buffer)
        }
        let file = try AVAudioFile(forReading: url)
        let duration = Double(file.length) / file.processingFormat.sampleRate
        guard duration > 0 else { throw SoundFocusError.cannotDecode }

        if duration <= LoopBuffer.maximumDuration {
            let buffer = try await LoopBuffer.load(from: url)
            cachedLoop = (url, buffer)
            return .memory(buffer)
        }
        return .stream(url, file.processingFormat, frames: file.length)
    }

    private func start(_ source: LoopSource, url: URL, from position: TimeInterval) throws {
        engine.disconnectNodeOutput(node)
        engine.connect(node, to: engine.mainMixerNode, format: source.format)
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }

        let sampleRate = source.format.sampleRate
        let length = Double(source.frames) / sampleRate
        let startTime = LoopTimeline.wrap(position, into: length)
        let startFrame = min(AVAudioFramePosition(startTime * sampleRate), max(source.frames - 1, 0))

        switch source {
        case .memory(let buffer):
            // The rest of this pass first, then the whole loop from the top, forever.
            if startFrame > 0, let rest = Self.frames(of: buffer, from: AVAudioFrameCount(startFrame)) {
                node.scheduleBuffer(rest, at: nil, options: [], completionHandler: nil)
            }
            node.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
        case .stream(let url, _, _):
            // Always keep one full pass queued behind the playing one: that's what makes it gapless.
            streamingURL = url
            enqueuePass(streamTicket, from: startFrame)
            enqueuePass(streamTicket)
        }

        node.volume = 0
        node.play()
        timeline = LoopTimeline(length: length, startingAt: startTime, now: Self.uptime)
        currentURL = url
        state = .playing
        needsReload = false
    }

    /// A copy of `buffer` from `start` to its end; nil when that's empty or the layout isn't the
    /// deinterleaved float that `LoopBuffer` decodes to.
    static func frames(of buffer: AVAudioPCMBuffer, from start: AVAudioFrameCount) -> AVAudioPCMBuffer? {
        guard start < buffer.frameLength, !buffer.format.isInterleaved,
              let source = buffer.floatChannelData,
              let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength - start),
              let target = copy.floatChannelData else { return nil }
        let count = Int(buffer.frameLength - start)
        for channel in 0..<Int(buffer.format.channelCount) {
            target[channel].update(from: source[channel] + Int(start), count: count)
        }
        copy.frameLength = AVAudioFrameCount(count)
        return copy
    }

    private func enqueuePass(_ ticket: Int, from startFrame: AVAudioFramePosition = 0) {
        guard ticket == streamTicket, let url = streamingURL,
              let file = try? AVAudioFile(forReading: url) else { return }
        let startFrame = min(max(startFrame, 0), max(file.length - 1, 0))
        node.scheduleSegment(
            file,
            startingFrame: startFrame,
            frameCount: AVAudioFrameCount(clamping: file.length - startFrame),
            at: nil,
            completionCallbackType: .dataConsumed
        ) { [weak self] _ in
            Task { @MainActor in self?.enqueuePass(ticket) }
        }
    }

    private func stopNode() {
        streamTicket &+= 1
        node.stop()
        streamingURL = nil
    }

    private func fade(to target: Float, over duration: TimeInterval) async {
        fadeTask?.cancel()
        let from = node.volume
        let steps = max(1, Int(duration * 60))
        let interval = Duration.seconds(duration / Double(steps))
        let task = Task { [weak self] in
            for step in 1...steps {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { return }
                let t = Float(step) / Float(steps)
                self.node.volume = from + (target - from) * (t * t * (3 - 2 * t))
            }
        }
        fadeTask = task
        await task.value
    }

    // MARK: Device changes

    private func engineConfigurationChanged() {
        // The engine stops itself when the output hardware changes. Ignore spurious notifications.
        guard !engine.isRunning else { return }
        scheduleRebuild()
    }

    /// Switching to AirPods and back fires several notifications; act once things settle.
    private func scheduleRebuild() {
        rebuildTask?.cancel()
        rebuildTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.rebuildEngine()
        }
    }

    /// A fresh engine always binds to the current default output device.
    private func rebuildEngine() {
        let resumeURL = state == .playing ? currentURL : nil
        let resumePosition = position ?? 0
        transition &+= 1
        fadeTask?.cancel()
        stopNode()
        engine.stop()
        if let engineObserver {
            NotificationCenter.default.removeObserver(engineObserver)
        }

        engine = AVAudioEngine()
        node = AVAudioPlayerNode()
        configureEngine()

        if state == .paused {
            needsReload = true
        }
        if let resumeURL {
            state = .idle
            Task { try? await play(resumeURL, from: resumePosition) }
        }
    }
}

/// Calls back on the main queue when the system's default output device changes.
private final class DefaultOutputDeviceObserver {
    private var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    private let listener: AudioObjectPropertyListenerBlock

    init(onChange: @escaping @Sendable () -> Void) {
        listener = { _, _ in onChange() }
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
    }

    deinit {
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
    }
}
