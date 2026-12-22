import Accelerate
import AVFoundation

public struct StereoBuffer: Sendable, Equatable {
    public var left: [Float]
    public var right: [Float]

    public init(count: Int) {
        left = [Float](repeating: 0, count: count)
        right = [Float](repeating: 0, count: count)
    }

    public var count: Int { left.count }
}

/// Synthesizes a `Soundscape`. Every render is exactly periodic: the last sample runs straight
/// into the first, so the result loops without a seam and without a crossfade.
public enum SoundscapeRenderer {
    public static let sampleRate: Double = 44_100
    /// Length of a saved sound. Long enough that the scattered events don't sound like a loop,
    /// short enough to stay under `LoopBuffer.maximumDuration` and be looped from memory.
    public static let loopDuration: TimeInterval = 90

    /// The whole mix, `frames` long and periodic.
    public static func render(_ scape: Soundscape, frames: Int) -> StereoBuffer {
        let parts = scape.activeLayers.map { layer in
            (renderLayer(layer, of: scape, frames: frames), gain(forVolume: scape[layer].volume))
        }
        return mix(parts, frames: frames)
    }

    /// One layer at full volume (the volume is applied by `mix`, so moving that slider needs no
    /// new render). Depends only on the layer's density and tone, the seed and, for
    /// instruments, the key.
    public static func renderLayer(
        _ layer: SoundscapeLayer,
        of scape: Soundscape,
        frames: Int,
        library: SampleLibrary? = .shared
    ) -> StereoBuffer {
        let settings = scape[layer]
        var canvas = LayerCanvas(period: frames)
        var random = SplitMix64(seed: UInt64(scape.seed) &+ layer.seedSalt)
        let d = Float(min(max(settings.density, 0), 1))
        let t = Float(min(max(settings.tone, 0), 1))
        let key = ((scape.key % 12) + 12) % 12
        if layer.group == .japan || layer == .footsteps || layer == .newYork {
            japan(layer, &canvas, &random, d, t, key: key, library: library.flatMap { $0.has(layer) ? $0 : nil })
            return canvas.folded(gain: japanTrim(layer))
        }
        // Real recordings when the library has them; the synthesizer otherwise.
        if let library, library.has(layer) {
            renderSampled(layer, &canvas, &random, d, t, key: key, library: library)
            return canvas.folded(gain: sampledTrim(layer))
        }
        switch layer {
        case .rain: rain(&canvas, &random, d, t)
        case .thunder: thunder(&canvas, &random, d, t)
        case .wind: wind(&canvas, &random, d, t)
        case .ocean: ocean(&canvas, &random, d, t)
        case .stream: stream(&canvas, &random, d, t)
        case .fire: fire(&canvas, &random, d, t)
        case .leaves: leaves(&canvas, &random, d, t)
        case .birds: birds(&canvas, &random, d, t)
        case .crickets: crickets(&canvas, &random, d, t)
        case .windChimes: windChimes(&canvas, &random, d, t, key: key)
        case .bells: bells(&canvas, &random, d, t, key: key)
        case .singingBowl: singingBowl(&canvas, &random, d, t, key: key)
        case .guitar: guitar(&canvas, &random, d, t, key: key)
        case .drums: drums(&canvas, &random, d, t)
        case .city: city(&canvas, &random, d, t)
        case .crossing, .railCrossing, .station, .cicadas, .uguisu, .furin, .shishiOdoshi, .shrine, .koto, .shamisen, .shakuhachi, .taiko, .matsuri, .footsteps, .tokyoStreets, .oldKyoto, .newYork:
            break // Handled above.
        }
        return canvas.folded(gain: trim(layer))
    }

    /// Evens the layers out, so the same slider position sounds about as loud on each
    /// (measured at the default settings; sparse layers such as thunder are allowed to be quieter).
    static func trim(_ layer: SoundscapeLayer) -> Float {
        switch layer {
        case .rain, .wind, .leaves, .windChimes, .singingBowl: 1
        case .thunder: 1.3
        case .ocean, .fire: 0.6
        case .stream: 1.3
        case .birds, .crickets: 2.5
        case .bells: 0.7
        case .guitar: 1.6
        case .drums: 0.55
        case .city: 0.85
        case .crossing, .railCrossing, .station, .cicadas, .uguisu, .furin, .shishiOdoshi, .shrine, .koto, .shamisen, .shakuhachi, .taiko, .matsuri, .footsteps, .tokyoStreets, .oldKyoto, .newYork: japanTrim(layer)
        }
    }

    @concurrent
    public static func renderLayerInBackground(_ layer: SoundscapeLayer, of scape: Soundscape, frames: Int) async -> StereoBuffer {
        renderLayer(layer, of: scape, frames: frames)
    }

    /// Slider position to gain: squared, so the lower half of the slider is usable.
    public static func gain(forVolume volume: Double) -> Float {
        Float(volume * volume * 1.5)
    }

    /// Sums the layers and keeps the peaks in range with a soft limiter.
    public static func mix(_ parts: [(StereoBuffer, Float)], frames: Int) -> StereoBuffer {
        var out = StereoBuffer(count: frames)
        for (buffer, gain) in parts where gain > 0 && buffer.count == frames {
            vDSP.add(multiplication: (buffer.left, gain), out.left, result: &out.left)
            vDSP.add(multiplication: (buffer.right, gain), out.right, result: &out.right)
        }
        for i in 0..<frames {
            out.left[i] = softClip(out.left[i])
            out.right[i] = softClip(out.right[i])
        }
        return out
    }

    @concurrent
    public static func mixInBackground(_ parts: [(StereoBuffer, Float)], frames: Int) async -> StereoBuffer {
        mix(parts, frames: frames)
    }

    static func softClip(_ x: Float) -> Float {
        let threshold: Float = 0.75
        let magnitude = abs(x)
        guard magnitude > threshold else { return x }
        let over = (magnitude - threshold) / (1 - threshold)
        return copysign(threshold + (1 - threshold) * tanh(over), x)
    }

    // MARK: Writing

    /// Frames in one pass of a saved loop: the file minus the crossfade `LoopBuffer` folds away.
    public static func loopPeriod(duration: TimeInterval = loopDuration) -> Int {
        let total = Int(duration * sampleRate)
        let fadeFrames = AVAudioFrameCount(LoopBuffer.crossfadeDuration(forLoopOf: Double(total) / sampleRate) * sampleRate)
        return total - min(Int(fadeFrames), total / 4)
    }

    /// Writes a 16-bit WAV of `duration` seconds that loops perfectly through `LoopBuffer`.
    /// That one crossfades the last second into the first and drops it, so the file carries the
    /// periodic render with its first second split over both ends: sin² + cos² puts it back.
    public static func writeLoop(_ scape: Soundscape, duration: TimeInterval = loopDuration, to url: URL) throws {
        let total = Int(duration * sampleRate)
        let period = loopPeriod(duration: duration)
        let fade = total - period
        let loop = render(scape, frames: period)

        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(total)),
              let channels = buffer.floatChannelData else { throw SeseragiError.cannotDecode }
        buffer.frameLength = AVAudioFrameCount(total)

        for (channel, samples) in [loop.left, loop.right].enumerated() {
            let out = channels[channel]
            for i in fade..<period {
                out[i] = samples[i]
            }
            for i in 0..<fade {
                let angle = (Float(i) + 0.5) / Float(fade) * (.pi / 2)
                out[i] = samples[i] * sin(angle)
                out[period + i] = samples[i] * cos(angle)
            }
        }

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
    }

    @concurrent
    public static func writeLoopInBackground(_ scape: Soundscape, duration: TimeInterval = loopDuration, to url: URL) async throws {
        try writeLoop(scape, duration: duration, to: url)
    }
}

// MARK: - Canvas

private let rate: Float = Float(SoundscapeRenderer.sampleRate)

/// Where a layer draws. Continuous textures (rain hiss, wind) go on the bed, which runs a little
/// past the end and is crossfaded back into the start. Events (a chime, a car) are added
/// circularly, so one that rings past the end simply continues at the start.
struct LayerCanvas {
    let period: Int
    let tail: Int
    var bedL: [Float]
    var bedR: [Float]
    var eventL: [Float]
    var eventR: [Float]

    init(period: Int) {
        self.period = period
        tail = min(Int(2 * rate), period / 4)
        bedL = [Float](repeating: 0, count: period + tail)
        bedR = bedL
        eventL = [Float](repeating: 0, count: period)
        eventR = eventL
    }

    var bedCount: Int { period + tail }
    var seconds: Float { Float(period) / rate }

    mutating func add(_ mono: [Float], at onset: Int, gain: Float, pan: Float) {
        let (l, r) = panGains(pan)
        Self.addWrapped(mono, gain: gain * l, into: &eventL, at: onset)
        Self.addWrapped(mono, gain: gain * r, into: &eventR, at: onset)
    }

    mutating func add(left: [Float], right: [Float], at onset: Int, gain: Float) {
        Self.addWrapped(left, gain: gain, into: &eventL, at: onset)
        Self.addWrapped(right, gain: gain, into: &eventR, at: onset)
    }

    private static func addWrapped(_ source: [Float], gain: Float, into destination: inout [Float], at onset: Int) {
        let n = destination.count
        guard n > 0, gain != 0 else { return }
        let length = min(source.count, n)
        var start = ((onset % n) + n) % n
        var offset = 0
        destination.withUnsafeMutableBufferPointer { out in
            source.withUnsafeBufferPointer { input in
                while offset < length {
                    let run = min(length - offset, n - start)
                    for k in 0..<run {
                        out[start + k] += input[offset + k] * gain
                    }
                    offset += run
                    start = 0
                }
            }
        }
    }

    /// The bed's overhang crossfaded into its start (equal power, the textures are noise-like
    /// and uncorrelated), plus the events.
    func folded(gain: Float = 1) -> StereoBuffer {
        var out = StereoBuffer(count: period)
        for i in 0..<period {
            out.left[i] = (bedL[i] + eventL[i]) * gain
            out.right[i] = (bedR[i] + eventR[i]) * gain
        }
        for i in 0..<tail {
            let angle = (Float(i) + 0.5) / Float(tail) * (.pi / 2)
            let fadeIn = sin(angle)
            let fadeOut = cos(angle)
            out.left[i] = (bedL[i] * fadeIn + bedL[period + i] * fadeOut + eventL[i]) * gain
            out.right[i] = (bedR[i] * fadeIn + bedR[period + i] * fadeOut + eventR[i]) * gain
        }
        return out
    }
}

/// Equal-power pan, unity at the centre.
func panGains(_ pan: Float) -> (Float, Float) {
    let angle = (min(max(pan, -1), 1) + 1) * .pi / 4
    return (cos(angle) * 1.414, sin(angle) * 1.414)
}

// MARK: - Building blocks

extension SplitMix64 {
    /// Uniform in 0..<1.
    mutating func unit() -> Float {
        Float(next() >> 40) / Float(1 << 24)
    }

    mutating func uniform(_ range: ClosedRange<Float>) -> Float {
        range.lowerBound + (range.upperBound - range.lowerBound) * unit()
    }

    mutating func int(_ range: Range<Int>) -> Int {
        range.lowerBound + Int(next() % UInt64(max(range.count, 1)))
    }

    mutating func chance(_ probability: Float) -> Bool {
        unit() < probability
    }

    /// How many events at `perSecond` fit in `seconds`, rounded at random so low rates still
    /// average out right.
    mutating func eventCount(perSecond: Float, seconds: Float, minimum: Int = 0) -> Int {
        let expected = max(perSecond * seconds, 0)
        let whole = Int(expected)
        return max(minimum, whole + (chance(expected - Float(whole)) ? 1 : 0))
    }
}

/// RBJ cookbook biquad.
struct Biquad {
    enum Kind { case lowpass, highpass, bandpass }

    let kind: Kind
    private var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    private var z1: Float = 0, z2: Float = 0

    init(_ kind: Kind, _ frequency: Float, q: Float = 0.7071) {
        self.kind = kind
        set(frequency, q: q)
    }

    mutating func set(_ frequency: Float, q: Float = 0.7071) {
        let f = min(max(frequency, 10), rate * 0.45)
        let w = 2 * Float.pi * f / rate
        let cw = cos(w)
        let alpha = sin(w) / (2 * max(q, 0.05))
        let a0 = 1 + alpha
        switch kind {
        case .lowpass:
            b0 = (1 - cw) / 2 / a0
            b1 = (1 - cw) / a0
            b2 = b0
        case .highpass:
            b0 = (1 + cw) / 2 / a0
            b1 = -(1 + cw) / a0
            b2 = b0
        case .bandpass:
            b0 = alpha / a0
            b1 = 0
            b2 = -alpha / a0
        }
        a1 = -2 * cw / a0
        a2 = (1 - alpha) / a0
    }

    mutating func process(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
}

/// One-pole lowpass, for gentle darkening.
struct Smoother {
    private let a: Float
    private var y: Float = 0

    init(cutoff: Float) {
        a = 1 - exp(-2 * .pi * cutoff / rate)
    }

    mutating func process(_ x: Float) -> Float {
        y += a * (x - y)
        return y
    }
}

/// Paul Kellet's refined pink noise filter, roughly ±1.
struct PinkNoise {
    private var b0: Float = 0, b1: Float = 0, b2: Float = 0, b3: Float = 0, b4: Float = 0, b5: Float = 0, b6: Float = 0

    mutating func next(_ random: inout SplitMix64) -> Float {
        let white = random.nextSigned()
        b0 = 0.99886 * b0 + white * 0.0555179
        b1 = 0.99332 * b1 + white * 0.0750759
        b2 = 0.96900 * b2 + white * 0.1538520
        b3 = 0.86650 * b3 + white * 0.3104856
        b4 = 0.55000 * b4 + white * 0.5329522
        b5 = -0.7616 * b5 - white * 0.0168980
        let pink = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362
        b6 = white * 0.115926
        return pink * 0.2
    }
}

/// Leaky integrated white noise, roughly ±1.
struct BrownNoise {
    private var last: Float = 0

    mutating func next(_ random: inout SplitMix64) -> Float {
        last = (last + 0.02 * random.nextSigned()) / 1.02
        return last * 3.5
    }
}

/// A slow random wander in 0...1: a new target every `step` samples, eased in with a cosine.
struct Wander {
    private let step: Int
    private var position: Int
    private var from: Float
    private var to: Float

    init(seconds: Float, _ random: inout SplitMix64) {
        step = max(Int(seconds * rate), 1)
        position = random.int(0..<step)
        from = random.unit()
        to = random.unit()
    }

    mutating func next(_ random: inout SplitMix64) -> Float {
        if position >= step {
            position = 0
            from = to
            to = random.unit()
        }
        let x = Float(position) / Float(step)
        position += 1
        return from + (to - from) * (0.5 - 0.5 * cos(.pi * x))
    }
}

/// Adds `amplitude · e^(-t/decay) · sin(2πft)` to `buffer` with a two-multiply recurrence instead
/// of a `sin` per sample. Partials above the audible band are skipped, not aliased.
func addDecayingSine(to buffer: inout [Float], frequency: Float, amplitude: Float, decay: Float, from start: Int = 0) {
    guard frequency > 0, frequency < rate * 0.45, amplitude > 0, decay > 0 else { return }
    let w = 2 * Double.pi * Double(frequency) / Double(rate)
    let r = exp(-1 / (Double(decay) * Double(rate)))
    // Stop once it has decayed below -80 dB.
    let audible = Int(Double(decay) * Double(rate) * log(Double(amplitude) / 1e-4))
    let end = min(buffer.count, start + max(audible, 0))
    guard end > start else { return }
    let c1 = 2 * r * cos(w)
    let c2 = r * r
    // y[n] = A·rⁿ·sin(wn) obeys y[n] = c1·y[n-1] - c2·y[n-2], starting from y[0] = 0.
    var y2 = 0.0
    var y1 = Double(amplitude) * r * sin(w)
    buffer.withUnsafeMutableBufferPointer { out in
        if start + 1 < end { out[start + 1] += Float(y1) }
        var n = start + 2
        while n < end {
            let y = c1 * y1 - c2 * y2
            out[n] += Float(y)
            y2 = y1
            y1 = y
            n += 1
        }
    }
}

/// Frequency of a major-pentatonic degree; degrees past 4 climb into the next octave.
func pentatonic(key: Int, octave: Int, degree: Int) -> Float {
    let steps = [0, 2, 4, 7, 9]
    let wrapped = ((degree % 5) + 5) % 5
    let octaveShift = (degree - wrapped) / 5
    let midi = 12 * (octave + octaveShift + 1) + key + steps[wrapped]
    return 440 * pow(2, Float(midi - 69) / 12)
}

/// Short linear fade at the end of an event buffer, so a truncated tail never clicks.
func fadeOutEnd(_ buffer: inout [Float], seconds: Float = 0.05) {
    let count = min(buffer.count, Int(seconds * rate))
    guard count > 0 else { return }
    let start = buffer.count - count
    for i in 0..<count {
        buffer[start + i] *= 1 - Float(i) / Float(count)
    }
}

// MARK: - Nature

extension SoundscapeRenderer {
    static func rain(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float) {
        // The hiss of countless far-off drops.
        var pink = (PinkNoise(), PinkNoise())
        var highpass = (Biquad(.highpass, 350), Biquad(.highpass, 350))
        var lowpass = (Biquad(.lowpass, 1600 + 7000 * t, q: 0.6), Biquad(.lowpass, 1600 + 7000 * t, q: 0.6))
        var swell = Wander(seconds: 4, &random)
        let bedGain = 0.12 + 0.5 * d
        for i in 0..<c.bedCount {
            let g = bedGain * (0.75 + 0.25 * swell.next(&random))
            c.bedL[i] = lowpass.0.process(highpass.0.process(pink.0.next(&random))) * g
            c.bedR[i] = lowpass.1.process(highpass.1.process(pink.1.next(&random))) * g
        }

        // Single drops nearby: tiny filtered ticks.
        let drops = random.eventCount(perSecond: 6 + 80 * d, seconds: c.seconds)
        for _ in 0..<drops {
            let length = Int(random.uniform(0.002...0.009) * rate)
            var filter = Biquad(.bandpass, random.uniform(1500...4500) * (0.7 + 0.6 * t), q: 2)
            var drop = [Float](repeating: 0, count: length + 220)
            for k in drop.indices {
                let excite = k < length ? random.nextSigned() * exp(-Float(k) / (Float(length) * 0.3)) : 0
                drop[k] = filter.process(excite)
            }
            let near = random.unit()
            c.add(drop, at: random.int(0..<c.period), gain: 0.08 + 0.6 * near * near * near, pan: random.uniform(-0.9...0.9))
        }

        // The odd drop into a puddle.
        let plinks = random.eventCount(perSecond: 0.5 + 4 * d, seconds: c.seconds)
        for _ in 0..<plinks {
            var plink = [Float](repeating: 0, count: Int(0.06 * rate))
            addDecayingSine(to: &plink, frequency: random.uniform(1800...4200), amplitude: 1, decay: 0.012)
            c.add(plink, at: random.int(0..<c.period), gain: random.uniform(0.03...0.12), pan: random.uniform(-0.8...0.8))
        }
    }

    static func thunder(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float) {
        let strikes = random.eventCount(perSecond: (0.5 + 3 * d) / 60, seconds: c.seconds, minimum: 1)
        for _ in 0..<strikes {
            let close = min(1, t * random.uniform(0.6...1.25))
            let seconds = random.uniform(5...9) + 3 * (1 - close)
            let length = min(Int(seconds * rate), c.period)

            // Rolls: overlapping swells of rumble, the first one the loudest.
            let rollCount = random.int(3..<8)
            var rolls: [(time: Float, amplitude: Float, decay: Float)] = [(0, 1, random.uniform(0.6...1.5))]
            for _ in 1..<rollCount {
                rolls.append((random.uniform(0.2...(seconds * 0.6)), random.uniform(0.25...0.8), random.uniform(0.5...2)))
            }
            let attack: Float = 0.02 + 0.25 * (1 - close)
            let startCutoff = 250 + 2200 * close
            let endCutoff: Float = 90

            var noise = (BrownNoise(), BrownNoise())
            var filter = (Biquad(.lowpass, startCutoff), Biquad(.lowpass, startCutoff))
            var left = [Float](repeating: 0, count: length)
            var right = left
            var envelope: Float = 0
            for k in 0..<length {
                let time = Float(k) / rate
                if k % 64 == 0 {
                    let cutoff = endCutoff + (startCutoff - endCutoff) * exp(-time / (0.8 + seconds * 0.15))
                    filter.0.set(cutoff)
                    filter.1.set(cutoff)
                    envelope = 0
                    for roll in rolls where time > roll.time {
                        let dt = time - roll.time
                        envelope += roll.amplitude * (1 - exp(-dt / attack)) * exp(-dt / roll.decay)
                    }
                    envelope *= exp(-time / seconds)
                }
                left[k] = filter.0.process(noise.0.next(&random)) * envelope
                right[k] = filter.1.process(noise.1.next(&random)) * envelope
            }

            // A close strike starts with a crack.
            if close > 0.45 {
                var crackFilter = Biquad(.highpass, 700)
                let crackLength = min(Int(0.25 * rate), length)
                for k in 0..<crackLength {
                    let s = crackFilter.process(random.nextSigned()) * exp(-Float(k) / (0.04 * rate)) * (close - 0.45) * 1.6
                    left[k] += s
                    right[k] += s * random.uniform(0.7...1)
                }
            }
            fadeOutEnd(&left, seconds: 0.5)
            fadeOutEnd(&right, seconds: 0.5)
            c.add(left: left, right: right, at: random.int(0..<c.period), gain: 1.4 * (0.5 + 0.5 * close))
        }
    }

    static func wind(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float) {
        var pink = (PinkNoise(), PinkNoise())
        var filter = (Biquad(.bandpass, 400, q: 1), Biquad(.bandpass, 400, q: 1))
        var gust = Wander(seconds: 7 - 5 * d, &random)
        var drift = (Wander(seconds: 2.5, &random), Wander(seconds: 2.5, &random))
        let base = 160 + 420 * t
        var g: Float = 0
        var amplitude: (Float, Float) = (0, 0)
        for i in 0..<c.bedCount {
            let raw = gust.next(&random)
            let side = (drift.0.next(&random), drift.1.next(&random))
            if i % 32 == 0 {
                g = raw * raw * (0.35 + 0.65 * d) + 0.1 * raw
                let q = 0.7 + 3 * g
                filter.0.set(base * (0.7 + 1.6 * g) * (0.95 + 0.1 * side.0), q: q)
                filter.1.set(base * (0.7 + 1.6 * g) * (0.95 + 0.1 * side.1), q: q)
                amplitude = ((0.25 + 1.6 * g) * (0.85 + 0.3 * side.0), (0.25 + 1.6 * g) * (0.85 + 0.3 * side.1))
            }
            c.bedL[i] = filter.0.process(pink.0.next(&random)) * amplitude.0
            c.bedR[i] = filter.1.process(pink.1.next(&random)) * amplitude.1
        }
    }

    static func ocean(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float) {
        // The swell of each wave at control rate (every 32 samples), then noise shaped by it.
        let step = 32
        let controlCount = c.bedCount / step + 2
        var envelope = [Float](repeating: 0, count: controlCount)
        let meanWave = (14 - 8 * d) * rate / Float(step)
        var position = -Int(random.uniform(0...1) * meanWave)
        while position < controlCount {
            let length = Int(meanWave * random.uniform(0.75...1.3))
            let peak = random.uniform(0.6...1)
            for k in 0..<length {
                let index = position + k
                guard index >= 0, index < controlCount else { continue }
                let x = Float(k) / Float(length)
                let shape = x < 0.4 ? 0.5 - 0.5 * cos(.pi * x / 0.4) : exp(-(x - 0.4) * 4.5)
                envelope[index] += peak * shape
            }
            position += Int(Float(length) * random.uniform(0.65...0.95))
        }

        var pink = (PinkNoise(), PinkNoise())
        var brown = (BrownNoise(), BrownNoise())
        var filter = (Biquad(.lowpass, 500), Biquad(.lowpass, 500))
        let offset = Int(0.3 * rate) / step // The right ear hears each wave a moment later.
        var e: (Float, Float) = (0, 0)
        for i in 0..<c.bedCount {
            if i % step == 0 {
                let k = i / step
                e = (max(0.15, min(envelope[k], 1.3)), max(0.15, min(envelope[max(k - offset, 0)], 1.3)))
                filter.0.set(250 + (700 + 3500 * t) * e.0 * e.0)
                filter.1.set(250 + (700 + 3500 * t) * e.1 * e.1)
            }
            let l = filter.0.process(pink.0.next(&random) + 0.5 * brown.0.next(&random))
            let r = filter.1.process(pink.1.next(&random) + 0.5 * brown.1.next(&random))
            c.bedL[i] = l * e.0 * 0.9
            c.bedR[i] = r * e.1 * 0.9
        }
    }

    static func stream(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float) {
        var brown = (BrownNoise(), BrownNoise())
        var pink = (PinkNoise(), PinkNoise())
        var filter = (Biquad(.bandpass, 700 * (0.7 + 0.6 * t), q: 0.6), Biquad(.bandpass, 760 * (0.7 + 0.6 * t), q: 0.6))
        var burble = (Wander(seconds: 0.2, &random), Wander(seconds: 0.23, &random))
        let bedGain = 0.25 + 0.5 * d
        for i in 0..<c.bedCount {
            let l = filter.0.process(0.6 * brown.0.next(&random) + 0.4 * pink.0.next(&random))
            let r = filter.1.process(0.6 * brown.1.next(&random) + 0.4 * pink.1.next(&random))
            c.bedL[i] = l * bedGain * (0.6 + 0.6 * burble.0.next(&random))
            c.bedR[i] = r * bedGain * (0.6 + 0.6 * burble.1.next(&random))
        }

        // Bubbles: a sine whose pitch rises as it decays.
        let bubbles = random.eventCount(perSecond: 25 + 220 * d, seconds: c.seconds)
        for _ in 0..<bubbles {
            let f0 = random.uniform(350...1400) * (0.6 + 0.8 * t)
            let length = Int(random.uniform(0.006...0.03) * rate * 1.6)
            var bubble = [Float](repeating: 0, count: length)
            var phase: Float = 0
            let attack = Int(0.001 * rate)
            for k in 0..<length {
                let x = Float(k) / Float(length)
                phase += 2 * .pi * f0 * (1 + 1.2 * x) / rate
                let env = exp(-x * 5) * min(1, Float(k) / Float(attack))
                bubble[k] = sin(phase) * env
            }
            let loud = random.unit()
            c.add(bubble, at: random.int(0..<c.period), gain: 0.02 + 0.12 * loud * loud, pan: random.uniform(-0.8...0.8))
        }
    }

    static func fire(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float) {
        var brown = (BrownNoise(), BrownNoise())
        var pink = (PinkNoise(), PinkNoise())
        var roar = (Biquad(.lowpass, 180 + 220 * t), Biquad(.lowpass, 180 + 220 * t))
        var hiss = (Biquad(.highpass, 2500), Biquad(.highpass, 2500))
        var flicker = (Wander(seconds: 0.3, &random), Wander(seconds: 0.35, &random))
        for i in 0..<c.bedCount {
            let f = (flicker.0.next(&random), flicker.1.next(&random))
            c.bedL[i] = roar.0.process(brown.0.next(&random)) * 0.9 * (0.7 + 0.3 * f.0)
                + hiss.0.process(pink.0.next(&random)) * 0.06 * f.0
            c.bedR[i] = roar.1.process(brown.1.next(&random)) * 0.9 * (0.7 + 0.3 * f.1)
                + hiss.1.process(pink.1.next(&random)) * 0.06 * f.1
        }

        // Crackles come in little bursts.
        let clusters = random.eventCount(perSecond: 0.8 + 9 * d, seconds: c.seconds)
        for _ in 0..<clusters {
            let onset = random.int(0..<c.period)
            let pan = random.uniform(-0.6...0.6)
            for _ in 0..<random.int(1..<7) {
                let length = Int(random.uniform(0.0008...0.004) * rate)
                var filter = Biquad(.highpass, 1500 + 3500 * t)
                var crackle = [Float](repeating: 0, count: length + 60)
                for k in crackle.indices {
                    crackle[k] = filter.process(k < length ? random.nextSigned() * exp(-Float(k) / (Float(length) * 0.35)) : 0)
                }
                let loud = random.unit()
                c.add(crackle, at: onset + Int(random.uniform(0...0.2) * rate), gain: 0.1 + 0.9 * loud * loud * loud, pan: pan + random.uniform(-0.1...0.1))
            }
        }

        // And now and then a pop from a knot in the wood.
        let pops = random.eventCount(perSecond: 0.1 + 0.6 * d, seconds: c.seconds)
        for _ in 0..<pops {
            let length = Int(random.uniform(0.015...0.03) * rate)
            var filter = Biquad(.bandpass, random.uniform(500...1500) * (0.8 + 0.4 * t), q: 1.5)
            var pop = [Float](repeating: 0, count: length)
            for k in pop.indices {
                pop[k] = filter.process(random.nextSigned() * exp(-Float(k) / (Float(length) * 0.2)))
            }
            c.add(pop, at: random.int(0..<c.period), gain: random.uniform(0.5...1.1), pan: random.uniform(-0.5...0.5))
        }
    }

    static func leaves(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float) {
        let rustles = random.eventCount(perSecond: 0.25 + 2.5 * d, seconds: c.seconds, minimum: 1)
        for _ in 0..<rustles {
            let length = Int(random.uniform(0.12...0.8) * rate)
            var filter = Biquad(.bandpass, random.uniform(2000...5000) * (0.7 + 0.6 * t), q: 0.9)
            let grainChance = random.uniform(0.01...0.06)
            let skew = random.uniform(0.6...1.6)
            var grain: Float = 0
            var rustle = [Float](repeating: 0, count: length)
            for k in 0..<length {
                if random.chance(grainChance) {
                    grain = random.uniform(0.3...1)
                }
                grain *= 0.985
                let x = pow(Float(k) / Float(length), skew)
                rustle[k] = filter.process(random.nextSigned() * grain) * pow(sin(.pi * x), 1.5)
            }
            c.add(rustle, at: random.int(0..<c.period), gain: random.uniform(0.3...0.9), pan: random.uniform(-0.85...0.85))
        }
    }

    static func birds(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float) {
        enum Shape: CaseIterable { case up, down, arch, trill }
        struct Species {
            var base: Float
            var chirps: Range<Int>
            var chirpLength: Float
            var gap: Float
            var shape: Shape
            var depth: Float
            var pan: Float
            var distance: Float
        }

        let species = (0..<3).map { _ in
            Species(
                base: random.uniform(2200...4600) * (0.7 + 0.6 * t),
                chirps: random.int(1..<3)..<random.int(4..<9),
                chirpLength: random.uniform(0.04...0.16),
                gap: random.uniform(0.04...0.2),
                shape: Shape.allCases[random.int(0..<Shape.allCases.count)],
                depth: random.uniform(0.15...0.6),
                pan: random.uniform(-0.8...0.8),
                distance: random.unit()
            )
        }

        let songs = random.eventCount(perSecond: 0.04 + 0.4 * d, seconds: c.seconds, minimum: 1)
        for _ in 0..<songs {
            let bird = species[random.int(0..<species.count)]
            let chirpCount = random.int(bird.chirps)
            let chirpFrames = Int(bird.chirpLength * rate)
            let gapFrames = Int(bird.gap * rate)
            var song = [Float](repeating: 0, count: chirpCount * (chirpFrames + gapFrames) + chirpFrames)
            var phase: Float = 0
            for chirp in 0..<chirpCount {
                let start = chirp * (chirpFrames + gapFrames)
                let length = Int(Float(chirpFrames) * random.uniform(0.85...1.15))
                let pitch = bird.base * random.uniform(0.96...1.04)
                for k in 0..<length where start + k < song.count {
                    let x = Float(k) / Float(length)
                    let f: Float = switch bird.shape {
                    case .up: pitch * (1 + bird.depth * x)
                    case .down: pitch * (1 + bird.depth * (1 - x))
                    case .arch: pitch * (1 + bird.depth * sin(.pi * x))
                    case .trill: pitch * (1 + 0.12 * sin(2 * .pi * 32 * Float(k) / rate)) * (1 + 0.3 * bird.depth * x)
                    }
                    phase += 2 * .pi * f / rate
                    let env = sin(.pi * x)
                    song[start + k] = (sin(phase) + 0.15 * sin(2 * phase)) * env * env
                }
            }
            if bird.distance > 0.5 {
                var muffle = Smoother(cutoff: 7000 - 4000 * bird.distance)
                for k in song.indices { song[k] = muffle.process(song[k]) }
            }
            let gain = random.uniform(0.08...0.2) * (1 - 0.6 * bird.distance)
            c.add(song, at: random.int(0..<c.period), gain: gain, pan: bird.pan + random.uniform(-0.1...0.1))
        }
    }

    static func crickets(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float) {
        let count = 1 + Int(d * 7.99)
        for _ in 0..<count {
            let carrier = random.uniform(3800...5000) * (0.8 + 0.4 * t)
            let interval = random.uniform(0.45...1.1)
            let pulses = random.int(3..<6)
            let pulseLength = random.uniform(0.010...0.016)
            let pan = random.uniform(-0.9...0.9)
            let gain = random.uniform(0.04...0.1)
            let distance = random.unit()

            let pulseFrames = Int(pulseLength * rate)
            var chirp = [Float](repeating: 0, count: pulses * pulseFrames * 2)
            var phase: Float = 0
            for k in chirp.indices {
                phase += 2 * .pi * carrier / rate
                let inPulse = k % (pulseFrames * 2)
                guard inPulse < pulseFrames else { continue }
                let env = sin(.pi * Float(inPulse) / Float(pulseFrames))
                chirp[k] = (sin(phase) + 0.2 * sin(2 * phase)) * env
            }
            if distance > 0.6 {
                var muffle = Smoother(cutoff: 6000)
                for k in chirp.indices { chirp[k] = muffle.process(chirp[k]) * 1.3 }
            }

            var time = random.uniform(0...interval)
            while time < c.seconds {
                c.add(chirp, at: Int(time * rate), gain: gain * random.uniform(0.85...1) * (1 - 0.5 * distance), pan: pan)
                time += interval * random.uniform(0.96...1.04)
                if random.chance(0.03) {
                    time += random.uniform(2...6) // Stops to listen.
                }
            }
        }
    }
}

// MARK: - Instruments

extension SoundscapeRenderer {
    static func windChimes(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float, key: Int) {
        // Free-free bar partials: what makes a tube sound like a chime instead of a flute.
        let ratios: [Float] = [1, 2.756, 5.404, 8.933]
        let amplitudes: [Float] = [1, 0.55, 0.3, 0.15]
        let decays: [Float] = [3.5, 1.8, 0.9, 0.45]
        let octave = 5 + min(Int(t * 3), 2)
        let tubeCount = 5
        let length = min(Int(5 * rate), c.period)

        var tubes: [[Float]] = []
        var pans: [Float] = []
        for tube in 0..<tubeCount {
            let f = pentatonic(key: key, octave: octave, degree: tube)
            var sound = [Float](repeating: 0, count: length)
            for (index, ratio) in ratios.enumerated() {
                let decay = decays[index] * random.uniform(0.8...1.2)
                addDecayingSine(to: &sound, frequency: f * ratio, amplitude: amplitudes[index], decay: decay)
                addDecayingSine(to: &sound, frequency: f * ratio * 1.0015, amplitude: amplitudes[index] * 0.3, decay: decay * 0.8)
            }
            for k in 0..<Int(0.0015 * rate) {
                sound[k] += random.nextSigned() * 0.3
            }
            fadeOutEnd(&sound)
            tubes.append(sound)
            pans.append(-0.6 + 1.2 * Float(tube) / Float(tubeCount - 1))
        }

        let gusts = random.eventCount(perSecond: 0.04 + 0.35 * d, seconds: c.seconds, minimum: 1)
        for _ in 0..<gusts {
            var time = Float(random.int(0..<c.period)) / rate
            let strikes = random.int(1..<(3 + Int(6 * d)))
            for _ in 0..<strikes {
                let tube = random.int(0..<tubeCount)
                c.add(tubes[tube], at: Int(time * rate), gain: 0.15 * random.uniform(0.25...1), pan: pans[tube])
                time += random.uniform(0.08...0.45)
            }
        }
    }

    static func bells(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float, key: Int) {
        // Hum, prime, tierce, quint, nominal and upward: the partials of a cast bell.
        let ratios: [Float] = [0.5, 1, 1.19, 1.5, 2, 2.5, 2.66, 3.01, 4.17, 5.43]
        let amplitudes: [Float] = [0.5, 0.6, 0.45, 0.2, 0.65, 0.25, 0.2, 0.18, 0.1, 0.06]
        let decays: [Float] = [12, 8, 6, 4, 4, 2.5, 2, 1.6, 1.1, 0.7]
        let octave = 3 + min(Int(t * 2), 1)
        let length = min(Int(12 * rate), c.period)
        let degrees = [0, 3, 1, 5]

        let notes: [[Float]] = degrees.map { degree in
            let f = pentatonic(key: key, octave: octave, degree: degree)
            var sound = [Float](repeating: 0, count: length)
            for (index, ratio) in ratios.enumerated() {
                let brightness: Float = index >= 4 ? 0.5 + t : 1
                let amplitude = amplitudes[index] * brightness
                addDecayingSine(to: &sound, frequency: f * ratio, amplitude: amplitude, decay: decays[index])
                // A slightly detuned twin: the slow beating of a real bell.
                addDecayingSine(to: &sound, frequency: f * ratio + 0.3 * Float(index + 1), amplitude: amplitude * 0.5, decay: decays[index] * 0.9)
            }
            fadeOutEnd(&sound, seconds: 0.3)
            return sound
        }

        let strikes = random.eventCount(perSecond: 0.02 + 0.2 * d, seconds: c.seconds, minimum: 1)
        for _ in 0..<strikes {
            let onset = random.int(0..<c.period)
            let note = random.chance(0.5) ? 0 : random.int(0..<notes.count)
            c.add(notes[note], at: onset, gain: 0.3 * random.uniform(0.6...1), pan: random.uniform(-0.4...0.4))
            if random.chance(0.3) {
                let answer = random.int(0..<notes.count)
                c.add(notes[answer], at: onset + Int(random.uniform(1.5...3) * rate), gain: 0.22 * random.uniform(0.6...1), pan: random.uniform(-0.4...0.4))
            }
        }
    }

    static func singingBowl(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float, key: Int) {
        let ratios: [Float] = [1, 2.71, 5.15, 8.3]
        let amplitudes: [Float] = [1, 0.5, 0.22, 0.08]
        let decays: [Float] = [16, 9, 5, 2.5]
        let octave = 3 + min(Int(t * 2), 1)
        let length = min(Int(20 * rate), c.period)

        // Each partial is a pair a hair apart, one leaning left and one right: the slow swirl.
        let bowls: [(left: [Float], right: [Float])] = [0, 3].map { degree in
            let f = pentatonic(key: key, octave: octave, degree: degree)
            var left = [Float](repeating: 0, count: length)
            var right = left
            for (index, ratio) in ratios.enumerated() {
                let beat = 0.6 + 0.4 * Float(index)
                let low = f * ratio - beat / 2
                let high = f * ratio + beat / 2
                addDecayingSine(to: &left, frequency: low, amplitude: amplitudes[index] * 0.7, decay: decays[index])
                addDecayingSine(to: &left, frequency: high, amplitude: amplitudes[index] * 0.3, decay: decays[index])
                addDecayingSine(to: &right, frequency: low, amplitude: amplitudes[index] * 0.3, decay: decays[index])
                addDecayingSine(to: &right, frequency: high, amplitude: amplitudes[index] * 0.7, decay: decays[index])
            }
            fadeOutEnd(&left, seconds: 0.5)
            fadeOutEnd(&right, seconds: 0.5)
            return (left, right)
        }

        let strikes = random.eventCount(perSecond: 0.015 + 0.08 * d, seconds: c.seconds, minimum: 1)
        for _ in 0..<strikes {
            var bowl = bowls[random.chance(0.7) ? 0 : 1]
            if random.chance(0.3) {
                // Played around the rim: it swells instead of starting with a strike.
                for k in bowl.left.indices {
                    let swell = 1 - exp(-Float(k) / (1.5 * rate))
                    bowl.left[k] *= swell
                    bowl.right[k] *= swell
                }
            }
            c.add(left: bowl.left, right: bowl.right, at: random.int(0..<c.period), gain: 0.28 * random.uniform(0.7...1))
        }
    }

    /// Karplus-Strong: a burst of noise circulating in a tuned, slightly lossy delay line.
    static func pluck(frequency: Float, brightness: Float, seconds: Float, _ random: inout SplitMix64) -> [Float] {
        let length = Int(seconds * rate)
        var delay = rate / frequency - 0.5
        var whole = Int(delay)
        var fraction = delay - Float(whole)
        if fraction < 0.1 {
            whole -= 1
            fraction += 1
        }
        delay = Float(whole) + fraction
        let allpass = (1 - fraction) / (1 + fraction)
        let sustain: Float = 2.5 + 2 * (1 - brightness)
        let loss = pow(0.001, 1 / (frequency * sustain))

        // The excitation: noise, darker for a softer pick.
        var excitation = [Float](repeating: 0, count: whole)
        var soften = Smoother(cutoff: 1500 + 9000 * brightness)
        for k in excitation.indices {
            excitation[k] = soften.process(random.nextSigned())
        }
        let mean = excitation.reduce(0, +) / Float(max(excitation.count, 1))
        for k in excitation.indices { excitation[k] -= mean }

        var y = [Float](repeating: 0, count: length)
        var apIn: Float = 0
        var apOut: Float = 0
        for n in 0..<length {
            var value: Float = n < whole ? excitation[n] : 0
            if n > whole {
                let averaged = 0.5 * (y[n - whole] + y[n - whole - 1])
                let shifted = allpass * averaged + apIn - allpass * apOut
                apIn = averaged
                apOut = shifted
                value += loss * shifted
            }
            y[n] = value
        }
        var body = Biquad(.lowpass, 3000 + 4000 * brightness)
        for k in y.indices { y[k] = body.process(y[k]) }
        fadeOutEnd(&y, seconds: 0.2)
        return y
    }

    static func guitar(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float, key: Int) {
        var time = random.uniform(0...2)
        while time < c.seconds {
            if random.chance(0.7) {
                // A few notes picked up or down the scale.
                let count = random.int(3..<7)
                var degree = random.int(0..<6)
                let direction = random.chance(0.5) ? 1 : -1
                let spacing = random.uniform(0.22...0.45) * (1.3 - 0.5 * d)
                for _ in 0..<count {
                    let f = pentatonic(key: key, octave: 3, degree: degree)
                    let note = pluck(frequency: f, brightness: t, seconds: 3.5, &random)
                    c.add(note, at: Int(time * rate), gain: 0.5 * random.uniform(0.7...1), pan: -0.3 + 0.06 * Float(degree))
                    time += spacing * random.uniform(0.9...1.1)
                    degree = max(0, min(10, degree + direction * (random.chance(0.25) ? 2 : 1)))
                }
            } else {
                // A slow strum of root, fifth, octave and third.
                let root = random.int(0..<3)
                for (string, degree) in [root, root + 3, root + 5, root + 7].enumerated() {
                    let f = pentatonic(key: key, octave: 2, degree: degree)
                    let note = pluck(frequency: f, brightness: t * 0.8, seconds: 4, &random)
                    c.add(note, at: Int((time + 0.025 * Float(string)) * rate), gain: 0.35, pan: -0.2 + 0.13 * Float(string))
                }
                time += 1.5
            }
            time += random.uniform(0.5...1.5) * (4.5 - 4 * d)
        }
    }

    static func drums(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float) {
        // Fit a whole number of bars into the loop, so the beat never stumbles at the seam.
        let bpm = 60 + 50 * d
        let bars = max(1, Int((c.seconds * bpm / 60 / 4).rounded()))
        let steps = bars * 8
        let stepFrames = Double(c.period) / Double(steps)

        // Doum: a low drum whose pitch drops right after the hit.
        let low = 50 + 40 * t
        var doum = [Float](repeating: 0, count: Int(0.6 * rate))
        var phase: Float = 0
        var thump = Biquad(.lowpass, 200)
        for k in doum.indices {
            let time = Float(k) / rate
            phase += 2 * .pi * low * (1 + 1.2 * exp(-time / 0.025)) / rate
            let attack = min(1, time / 0.002)
            doum[k] = (sin(phase) * exp(-time / 0.3) + thump.process(random.nextSigned()) * exp(-time / 0.02) * 0.6) * attack
        }

        // Tak: the bright slap on the rim.
        var tak = [Float](repeating: 0, count: Int(0.25 * rate))
        addDecayingSine(to: &tak, frequency: 180 + 160 * t, amplitude: 0.6, decay: 0.07)
        var slap = Biquad(.bandpass, 2200, q: 1.2)
        for k in 0..<Int(0.04 * rate) {
            tak[k] += slap.process(random.nextSigned()) * exp(-Float(k) / (0.012 * rate)) * 1.2
        }

        var shaker = [Float](repeating: 0, count: Int(0.09 * rate))
        var hiss = Biquad(.highpass, 6000)
        for k in shaker.indices {
            let time = Float(k) / rate
            shaker[k] = hiss.process(random.nextSigned()) * min(1, time / 0.015) * exp(-time / 0.03)
        }

        // One bar's pattern on an eighth-note grid, varied a little bar by bar.
        var lowHits = [Bool](repeating: false, count: 8)
        var highHits = lowHits
        lowHits[0] = true
        lowHits[random.chance(0.5) ? 3 : 5] = random.chance(0.6)
        lowHits[6] = random.chance(0.3)
        for step in 0..<8 {
            highHits[step] = step == 2 || step == 6 ? random.chance(0.9) : (!lowHits[step] && random.chance(0.15 + 0.35 * d))
        }
        let useShaker = d > 0.3

        for bar in 0..<bars {
            var barLow = lowHits
            var barHigh = highHits
            if bar % 4 == 3, random.chance(0.6) {
                let step = random.int(1..<8)
                barHigh[step].toggle()
                barLow[step] = barLow[step] && !barHigh[step]
            }
            for step in 0..<8 {
                let onset = Int(Double(bar * 8 + step) * stepFrames) + Int(random.uniform(-0.004...0.004) * rate)
                let velocity = random.uniform(0.85...1)
                if barLow[step] {
                    c.add(doum, at: onset, gain: 0.75 * velocity, pan: 0)
                }
                if barHigh[step] {
                    c.add(tak, at: onset, gain: 0.45 * velocity * (step % 2 == 0 ? 1 : 0.7), pan: 0.25)
                }
                if useShaker {
                    c.add(shaker, at: onset, gain: 0.12 * velocity * (step % 2 == 0 ? 1 : 0.6), pan: -0.35)
                }
            }
        }
    }
}

// MARK: - Places

extension SoundscapeRenderer {
    static func city(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float) {
        // The bed: traffic rumble, the wash of a city, and voices you can't quite make out.
        var brown = (BrownNoise(), BrownNoise())
        var pink = (PinkNoise(), PinkNoise())
        var rumble = (Biquad(.lowpass, 150), Biquad(.lowpass, 150))
        var wash = (Biquad(.bandpass, 500, q: 0.5), Biquad(.bandpass, 520, q: 0.5))
        var traffic = Wander(seconds: 8, &random)

        struct Voice {
            var noise = PinkNoise()
            var filter = Biquad(.bandpass, 800, q: 2.5)
            var formant: Wander
            var syllables: Wander
            var pan: Float
        }
        var voices = (0..<4).map { _ in
            Voice(formant: Wander(seconds: 0.15, &random), syllables: Wander(seconds: 0.09, &random), pan: random.uniform(-0.8...0.8))
        }
        let voicePans = voices.map { panGains($0.pan) }
        let murmur = 0.08 + 0.25 * t
        var trafficLevel: Float = 0

        for i in 0..<c.bedCount {
            if i % 32 == 0 {
                trafficLevel = 0.5 + 0.5 * traffic.next(&random)
            }
            var l = rumble.0.process(brown.0.next(&random)) * 0.7 * trafficLevel * (0.4 + 0.6 * d)
            var r = rumble.1.process(brown.1.next(&random)) * 0.7 * trafficLevel * (0.4 + 0.6 * d)
            l += wash.0.process(pink.0.next(&random)) * 0.25
            r += wash.1.process(pink.1.next(&random)) * 0.25
            for v in voices.indices {
                let formant = voices[v].formant.next(&random)
                let syllable = voices[v].syllables.next(&random)
                if i % 32 == 0 {
                    voices[v].filter.set(400 + 1400 * formant, q: 2.5)
                }
                let s = voices[v].filter.process(voices[v].noise.next(&random)) * max(0, syllable - 0.35) * 1.6 * murmur
                l += s * voicePans[v].0
                r += s * voicePans[v].1
            }
            c.bedL[i] = l
            c.bedR[i] = r
        }

        // Cars going by, left to right or back, a little higher while they approach.
        let cars = random.eventCount(perSecond: 0.03 + 0.3 * d, seconds: c.seconds, minimum: 1)
        for _ in 0..<cars {
            let seconds = random.uniform(4...9)
            let length = Int(seconds * rate)
            let center = Float(length) / 2
            let width = seconds * random.uniform(0.08...0.15) * rate
            let direction: Float = random.chance(0.5) ? 1 : -1
            let engine = random.uniform(45...85)
            var tyres = Biquad(.bandpass, 700, q: 0.5)
            var muffle = Biquad(.lowpass, 800 + 3000 * t)
            var noise = PinkNoise()
            var left = [Float](repeating: 0, count: length)
            var right = left
            var phase: Float = 0
            for k in 0..<length {
                let x = (Float(k) - center) / width
                let envelope = 1 / (1 + x * x)
                phase += 2 * .pi * engine * (1 - 0.05 * tanh(x)) / rate
                let motor = sin(phase) + 0.5 * sin(2 * phase) + 0.25 * sin(3 * phase)
                let s = muffle.process(motor * 0.35 + tyres.process(noise.next(&random)) * 2) * envelope
                let (l, r) = panGains(direction * tanh(x * 0.8) * 0.9)
                left[k] = s * l
                right[k] = s * r
            }
            c.add(left: left, right: right, at: random.int(0..<c.period), gain: 0.5 * random.uniform(0.5...1) * (0.4 + 0.6 * t))
        }

        // A horn somewhere down the street.
        let horns = random.eventCount(perSecond: 0.005 + 0.03 * d, seconds: c.seconds)
        for _ in 0..<horns {
            let f = random.uniform(330...440)
            let honk = random.uniform(0.15...0.5)
            let honks = random.chance(0.4) ? 2 : 1
            let honkFrames = Int(honk * rate)
            let gapFrames = Int(0.12 * rate)
            var horn = [Float](repeating: 0, count: honks * (honkFrames + gapFrames))
            var muffle = Biquad(.lowpass, 1800)
            var phase: (Float, Float) = (0, 0)
            for k in horn.indices {
                let inHonk = k % (honkFrames + gapFrames)
                phase.0 += 2 * .pi * f / rate
                phase.1 += 2 * .pi * f * 1.26 / rate
                var s: Float = 0
                if inHonk < honkFrames {
                    let env = min(1, Float(inHonk) / (0.01 * rate)) * min(1, Float(honkFrames - inHonk) / (0.03 * rate))
                    let square = { (p: Float) in sin(p) + sin(3 * p) / 3 + sin(5 * p) / 5 }
                    s = (square(phase.0) + square(phase.1)) * env
                }
                horn[k] = muffle.process(s)
            }
            c.add(horn, at: random.int(0..<c.period), gain: random.uniform(0.04...0.09) * (0.3 + 0.7 * t), pan: random.uniform(-0.8...0.8))
        }
    }
}
