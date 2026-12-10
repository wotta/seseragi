import AVFoundation
import Observation

/// Plays a short loop of a `Soundscape` while you shape it. Every change re-renders only the
/// layers it touched (volume changes none: they're remixed from cache) and crossfades into
/// the new mix at the same point in the loop, so sliders feel live.
@MainActor
@Observable
public final class SoundscapePreview {
    /// Shorter than a saved sound, so a change is heard right away.
    public static let duration: TimeInterval = 30

    public private(set) var isPlaying = false
    public private(set) var isRendering = false
    public var volume: Float = 0.6 {
        didSet { engine.mainMixerNode.outputVolume = volume }
    }

    private struct LayerKey: Hashable {
        let layer: SoundscapeLayer
        let density: Double
        let tone: Double
        let key: Int
        let seed: UInt32

        init(_ layer: SoundscapeLayer, of scape: Soundscape) {
            self.layer = layer
            density = scape[layer].density
            tone = scape[layer].tone
            key = layer.isTonal ? scape.key : 0
            seed = scape.seed
        }
    }

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let nodes = [AVAudioPlayerNode(), AVAudioPlayerNode()]
    @ObservationIgnored private let format = AVAudioFormat(standardFormatWithSampleRate: SoundscapeRenderer.sampleRate, channels: 2)!
    @ObservationIgnored private var active = 0
    /// Where in the loop each node started, to find the current position from its sample time.
    @ObservationIgnored private var startFrames: [AVAudioFramePosition] = [0, 0]
    @ObservationIgnored private var current: AVAudioPCMBuffer?
    @ObservationIgnored private var cache: [LayerKey: StereoBuffer] = [:]
    @ObservationIgnored private var renderTask: Task<Void, Never>?
    @ObservationIgnored private var fadeTask: Task<Void, Never>?
    /// Bumped by play and stop, so work for an older session drops out.
    @ObservationIgnored private var session = 0
    @ObservationIgnored private var engineObserver: (any NSObjectProtocol)?

    private var frames: Int { Int(Self.duration * SoundscapeRenderer.sampleRate) }

    public init() {
        for node in nodes {
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
        }
        engine.mainMixerNode.outputVolume = volume
        engineObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartAfterDeviceChange() }
        }
    }

    public func play(_ scape: Soundscape) {
        session &+= 1
        isPlaying = true
        render(scape, after: .zero)
    }

    /// Call on every change; renders shortly after the last one, so a dragged slider doesn't
    /// queue up a render per pixel.
    public func update(_ scape: Soundscape) {
        guard isPlaying else { return }
        render(scape, after: .milliseconds(120))
    }

    /// Forgets every rendered layer (the recordings changed) and, while playing, renders again.
    public func refresh(_ scape: Soundscape) {
        cache.removeAll()
        if isPlaying { play(scape) }
    }

    public func stop() {
        guard isPlaying else { return }
        session &+= 1
        let ending = session
        isPlaying = false
        isRendering = false
        renderTask?.cancel()
        renderTask = nil
        cache.removeAll()
        let node = nodes[active]
        fadeTask = Task {
            await Self.ramp([(node, 0)], over: 0.3)
            guard ending == session else { return }
            for node in nodes { node.stop() }
            engine.stop()
            current = nil
        }
    }

    // MARK: Rendering

    private func render(_ scape: Soundscape, after delay: Duration) {
        renderTask?.cancel()
        let session = session
        let frames = frames
        renderTask = Task {
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled, session == self.session else { return }
            isRendering = true
            defer {
                if session == self.session, !Task.isCancelled { isRendering = false }
            }

            let wanted = scape.activeLayers.map { LayerKey($0, of: scape) }
            let missing = wanted.filter { cache[$0] == nil }
            let rendered = await withTaskGroup(of: (LayerKey, StereoBuffer).self) { group in
                for key in missing {
                    group.addTask {
                        (key, await SoundscapeRenderer.renderLayerInBackground(key.layer, of: scape, frames: frames))
                    }
                }
                var results: [(LayerKey, StereoBuffer)] = []
                for await result in group { results.append(result) }
                return results
            }
            guard !Task.isCancelled, session == self.session else { return }
            for (key, buffer) in rendered { cache[key] = buffer }
            // Keep what each layer's current settings would need, also for layers switched off,
            // so switching one back on is instant.
            let keep = Set(SoundscapeLayer.allCases.map { LayerKey($0, of: scape) })
            cache = cache.filter { keep.contains($0.key) }

            let parts = wanted.compactMap { key in
                cache[key].map { ($0, SoundscapeRenderer.gain(forVolume: scape[key.layer].volume)) }
            }
            let mixed = await SoundscapeRenderer.mixInBackground(parts, frames: frames)
            guard !Task.isCancelled, session == self.session, let buffer = makeBuffer(mixed) else { return }
            await crossfade(to: buffer)
        }
    }

    private func makeBuffer(_ stereo: StereoBuffer) -> AVAudioPCMBuffer? {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(stereo.count)),
              let channels = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(stereo.count)
        stereo.left.withUnsafeBufferPointer { channels[0].update(from: $0.baseAddress!, count: stereo.count) }
        stereo.right.withUnsafeBufferPointer { channels[1].update(from: $0.baseAddress!, count: stereo.count) }
        return buffer
    }

    // MARK: Playback

    private func crossfade(to buffer: AVAudioPCMBuffer) async {
        // Let a crossfade still under way finish, so the node it fades out is free again.
        await fadeTask?.value
        guard isPlaying else { return }
        do {
            if !engine.isRunning {
                engine.prepare()
                try engine.start()
            }
        } catch {
            stop()
            return
        }

        let outgoing = nodes[active]
        let incomingIndex = 1 - active
        let incoming = nodes[incomingIndex]
        let offset = position(of: active, loopLength: buffer.frameLength) ?? 0
        incoming.stop()
        incoming.volume = 0
        schedule(buffer, on: incoming, from: offset)
        startFrames[incomingIndex] = offset
        incoming.play()
        let hadSound = current != nil
        active = incomingIndex
        current = buffer

        let session = session
        fadeTask = Task {
            if hadSound {
                await Self.ramp([(incoming, 1), (outgoing, 0)], over: 0.3)
                if session == self.session { outgoing.stop() }
            } else {
                await Self.ramp([(incoming, 1)], over: 0.6)
            }
        }
    }

    /// Frame within the loop that `nodes[index]` is playing now.
    private func position(of index: Int, loopLength: AVAudioFrameCount) -> AVAudioFramePosition? {
        let node = nodes[index]
        guard current != nil, node.isPlaying, loopLength > 0,
              let nodeTime = node.lastRenderTime,
              let playerTime = node.playerTime(forNodeTime: nodeTime) else { return nil }
        let frame = (startFrames[index] + playerTime.sampleTime) % AVAudioFramePosition(loopLength)
        return frame >= 0 ? frame : nil
    }

    private func schedule(_ buffer: AVAudioPCMBuffer, on node: AVAudioPlayerNode, from offset: AVAudioFramePosition) {
        if offset > 0, let rest = Self.slice(buffer, from: AVAudioFrameCount(offset)) {
            node.scheduleBuffer(rest, at: nil)
        }
        node.scheduleBuffer(buffer, at: nil, options: .loops)
    }

    private static func slice(_ buffer: AVAudioPCMBuffer, from offset: AVAudioFrameCount) -> AVAudioPCMBuffer? {
        guard offset < buffer.frameLength,
              let source = buffer.floatChannelData,
              let rest = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength - offset),
              let destination = rest.floatChannelData else { return nil }
        rest.frameLength = buffer.frameLength - offset
        for channel in 0..<Int(buffer.format.channelCount) {
            destination[channel].update(from: source[channel] + Int(offset), count: Int(rest.frameLength))
        }
        return rest
    }

    /// Moves each node's volume to its target together. Equal-power curves, so the sum doesn't
    /// dip halfway through a crossfade.
    private static func ramp(_ moves: [(node: AVAudioPlayerNode, target: Float)], over seconds: Double) async {
        let steps = max(Int(seconds / 0.015), 1)
        let starts = moves.map(\.node.volume)
        for step in 1...steps {
            try? await Task.sleep(for: .seconds(seconds / Double(steps)))
            let angle = Float(step) / Float(steps) * .pi / 2
            for (index, move) in moves.enumerated() {
                let start = starts[index]
                move.node.volume = move.target > start
                    ? start + (move.target - start) * sin(angle)
                    : move.target + (start - move.target) * cos(angle)
            }
        }
    }

    /// New headphones or speakers stop the engine; start the current loop again on the new device.
    private func restartAfterDeviceChange() {
        guard isPlaying, let current else { return }
        for node in nodes { node.stop() }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            stop()
            return
        }
        let node = nodes[active]
        node.volume = 1
        startFrames[active] = 0
        schedule(current, on: node, from: 0)
        node.play()
    }
}
