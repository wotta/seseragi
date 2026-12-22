import Foundation

private let rate = Float(SoundscapeRenderer.sampleRate)

/// The layers built from real recordings. Textures are stitched from random slices of a few
/// recordings, crossfaded, so a 90-second loop never plays the same stretch twice in a row;
/// events are scattered like the synthesized ones, each a little different in pitch, level and
/// place. Instruments are retuned to the key.
extension SoundscapeRenderer {
    static func renderSampled(_ layer: SoundscapeLayer, _ c: inout LayerCanvas, _ random: inout SplitMix64,
                              _ d: Float, _ t: Float, key: Int, library: SampleLibrary) {
        let beds = (light: library.entries(for: layer, .bed, tagged: "light"),
                    heavy: library.entries(for: layer, .bed, tagged: "heavy"))
        switch layer {
        case .rain, .ocean, .fire:
            addBlendedBeds(&c, beds, d, speed: 1, &random, library)
            brighten(&c, t)
        case .wind:
            addBlendedBeds(&c, beds, d, speed: 0.8 + 0.45 * t, &random, library)
        case .stream, .birds, .crickets, .windChimes:
            addBlendedBeds(&c, beds, d, speed: 0.85 + 0.3 * t, &random, library)
        case .thunder:
            thunderSamples(&c, &random, d, t, library)
        case .leaves:
            leavesSamples(&c, &random, d, t, library)
        case .bells, .singingBowl:
            struckSamples(layer, &c, &random, d, t, key: key, library)
        case .guitar:
            guitarSamples(&c, &random, d, t, key: key, library)
        case .drums:
            drumSamples(&c, &random, d, t, library)
        case .city:
            citySamples(&c, &random, d, t, library)
        case .crossing, .railCrossing, .station, .cicadas, .uguisu, .furin, .shishiOdoshi, .shrine, .koto, .shamisen, .shakuhachi, .taiko, .matsuri, .footsteps, .tokyoStreets, .oldKyoto, .newYork:
            break // In SoundscapeRenderer+Japan.swift.
        }
    }

    /// Evens the recorded layers out at the default settings.
    static func sampledTrim(_ layer: SoundscapeLayer) -> Float {
        switch layer {
        case .ocean, .stream, .fire, .windChimes, .city: 1
        case .rain, .wind: 1.1
        case .birds, .crickets: 1.4
        case .leaves: 0.8
        case .thunder: 1.2
        case .bells, .singingBowl: 0.55
        case .guitar: 0.3
        case .drums: 0.35
        case .crossing, .railCrossing, .station, .cicadas, .uguisu, .furin, .shishiOdoshi, .shrine, .koto, .shamisen, .shakuhachi, .taiko, .matsuri, .footsteps, .tokyoStreets, .oldKyoto, .newYork: japanTrim(layer)
        }
    }

    // MARK: Textures

    /// Light and heavy recordings mixed by `density`, equal power, so the middle isn't quieter.
    static func addBlendedBeds(_ c: inout LayerCanvas, _ beds: (light: [SampleLibrary.Entry], heavy: [SampleLibrary.Entry]),
                                       _ d: Float, speed: Float, _ random: inout SplitMix64, _ library: SampleLibrary) {
        if beds.light.isEmpty || beds.heavy.isEmpty {
            addBed(&c, beds.light + beds.heavy, gain: 0.6 + 0.5 * d, speed: speed, &random, library)
        } else {
            addBed(&c, beds.light, gain: cos(d * .pi / 2), speed: speed, &random, library)
            addBed(&c, beds.heavy, gain: sin(d * .pi / 2), speed: speed, &random, library)
        }
    }

    /// Fills the whole bed with 8–16 second slices of random recordings at random places,
    /// overlapping by 1.5 seconds with equal-power crossfades. Mono recordings get a different
    /// slice on each side, which makes them wide.
    private static func addBed(_ c: inout LayerCanvas, _ pool: [SampleLibrary.Entry], gain: Float, speed: Float,
                               _ random: inout SplitMix64, _ library: SampleLibrary) {
        guard !pool.isEmpty, gain > 0.001 else { return }
        let lengths = pool.map { library.length(of: $0) }
        let overlap = Int(1.5 * rate)
        var position = 0
        var first = true
        while position < c.bedCount {
            let index = random.int(0..<pool.count)
            let entry = pool[index]
            let sourceLength = lengths[index]
            var segment = Int(random.uniform(8...16) * rate)
            var sourceFrames = Int(Float(segment) * speed) + 4
            if sourceFrames > sourceLength - 8 {
                sourceFrames = sourceLength - 8
                segment = Int(Float(sourceFrames - 4) / speed)
            }
            guard segment > overlap * 2 else { return }

            let start = random.int(0..<max(sourceLength - sourceFrames, 1))
            guard var slice = library.read(entry, from: start, count: sourceFrames) else { return }
            if slice.left == slice.right {
                let other = random.int(0..<max(sourceLength - sourceFrames, 1))
                slice.right = library.read(entry, from: other, count: sourceFrames)?.left ?? slice.right
            }
            let left = resample(slice.left, speed: speed, count: segment)
            let right = resample(slice.right, speed: speed, count: segment)

            for k in 0..<segment where position + k < c.bedCount {
                var envelope: Float = 1
                if k < overlap, !first {
                    envelope = sin((Float(k) + 0.5) / Float(overlap) * .pi / 2)
                } else if k >= segment - overlap {
                    envelope = cos((Float(k - (segment - overlap)) + 0.5) / Float(overlap) * .pi / 2)
                }
                c.bedL[position + k] += left[k] * envelope * gain
                c.bedR[position + k] += right[k] * envelope * gain
            }
            first = false
            position += segment - overlap
        }
    }

    /// Below the middle, darker (a lowpass down to 1.2 kHz); above it, airier (the lows thinned
    /// out a little and the level nudged up).
    private static func brighten(_ c: inout LayerCanvas, _ t: Float) {
        if t < 0.48 {
            let cutoff = 1200 * pow(18000 / 1200, t / 0.48)
            var filters = (Biquad(.lowpass, cutoff), Biquad(.lowpass, cutoff))
            for i in 0..<c.bedCount {
                c.bedL[i] = filters.0.process(c.bedL[i])
                c.bedR[i] = filters.1.process(c.bedR[i])
            }
        } else if t > 0.52 {
            let amount = (t - 0.52) / 0.48
            var filters = (Biquad(.highpass, 40 + 260 * amount), Biquad(.highpass, 40 + 260 * amount))
            let lift = 1 + 0.4 * amount
            for i in 0..<c.bedCount {
                c.bedL[i] = filters.0.process(c.bedL[i]) * lift
                c.bedR[i] = filters.1.process(c.bedR[i]) * lift
            }
        }
    }

    // MARK: Events

    private static func thunderSamples(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float, _ library: SampleLibrary) {
        let close = library.entries(for: .thunder, .shot, tagged: "close")
        let distant = library.entries(for: .thunder, .shot, tagged: "distant")
        let all = close + distant
        guard !all.isEmpty else { return }

        // From the odd rumble (1.5 a minute) to a proper storm (10 a minute). Spread over the loop
        // with some jitter instead of at random, so there's never a long silent stretch.
        let strikes = random.eventCount(perSecond: (1.5 + 8.5 * d) / 60, seconds: c.seconds, minimum: 1 + Int(d * 2))
        let slot = Float(c.period) / Float(strikes)
        for index in 0..<strikes {
            let isClose = random.chance(0.15 + 0.7 * t)
            let pool = (isClose ? close : distant).isEmpty ? all : (isClose ? close : distant)
            var sound = resample(library.shot(pool[random.int(0..<pool.count)]), speed: random.uniform(0.88...1.05))
            if !isClose {
                var muffle = Biquad(.lowpass, 1500 + 3000 * t)
                for k in sound.indices { sound[k] = muffle.process(sound[k]) }
            }
            fadeEnd(&sound)
            let onset = Int((Float(index) + random.uniform(0.1...0.9)) * slot)
            c.add(sound, at: onset, gain: (isClose ? 1.3 : 1.1) * random.uniform(0.7...1), pan: random.uniform(-0.5...0.5))
        }

        // In a real storm the sky keeps grumbling between strikes: low, far-off rolls underneath.
        if d > 0.35, !distant.isEmpty {
            let rolls = random.eventCount(perSecond: (d - 0.35) * 12 / 60, seconds: c.seconds)
            for _ in 0..<rolls {
                var sound = resample(library.shot(distant[random.int(0..<distant.count)]), speed: random.uniform(0.75...0.9))
                var far = Biquad(.lowpass, 450)
                for k in sound.indices { sound[k] = far.process(sound[k]) }
                fadeEnd(&sound, seconds: 1)
                c.add(sound, at: random.int(0..<c.period), gain: random.uniform(0.35...0.6), pan: random.uniform(-0.8...0.8))
            }
        }
    }

    private static func leavesSamples(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float, _ library: SampleLibrary) {
        let beds = library.entries(for: .leaves, .bed)
        addBed(&c, beds, gain: 0.15 + 0.45 * d, speed: 1, &random, library)
        brighten(&c, t)

        let shots = library.entries(for: .leaves, .shot)
        guard !shots.isEmpty else { return }
        let count = random.eventCount(perSecond: 0.1 + 0.9 * d, seconds: c.seconds, minimum: 1)
        for _ in 0..<count {
            var sound = resample(library.shot(shots[random.int(0..<shots.count)]), speed: random.uniform(0.9...1.12) * (0.92 + 0.16 * t))
            // Only part of each recording, so the same rustle doesn't come back whole.
            let length = min(sound.count, Int(random.uniform(1.5...5) * rate))
            sound = Array(sound.prefix(length))
            fadeEnd(&sound, seconds: 0.4)
            c.add(sound, at: random.int(0..<c.period), gain: random.uniform(0.3...0.8), pan: random.uniform(-0.85...0.85))
        }
    }

    /// Bells and bowls: each recording snapped to the nearest note of the scale, and the tone
    /// slider moving which note that is by up to half an octave either way.
    private static func struckSamples(_ layer: SoundscapeLayer, _ c: inout LayerCanvas, _ random: inout SplitMix64,
                                      _ d: Float, _ t: Float, key: Int, _ library: SampleLibrary) {
        let shots = library.entries(for: layer, .shot)
        guard !shots.isEmpty else { return }
        let rateOfStrikes: Float = layer == .bells ? 0.02 + 0.2 * d : 0.015 + 0.08 * d
        let strikes = random.eventCount(perSecond: rateOfStrikes, seconds: c.seconds, minimum: 1)
        for _ in 0..<strikes {
            let entry = shots[random.int(0..<shots.count)]
            let samples = library.shot(entry)
            let midi = midiNote(of: entry, samples, library)
            let target = nearestScaleNote(to: midi + (t - 0.5) * 10, key: key)
            var sound = resample(samples, speed: pow(2, (target - midi) / 12))
            fadeEnd(&sound, seconds: 0.5)
            c.add(sound, at: random.int(0..<c.period), gain: random.uniform(0.7...1), pan: random.uniform(-0.4...0.4))
        }
    }

    private static func guitarSamples(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float, key: Int, _ library: SampleLibrary) {
        let shots = library.entries(for: .guitar, .shot)
        guard !shots.isEmpty else { return }
        let notes = shots.map { (entry: $0, midi: midiNote(of: $0, library.shot($0), library)) }
        let steps = [0, 2, 4, 7, 9]

        func pluck(_ degree: Int, octave: Int, at time: Float, gain: Float, pan: Float, into c: inout LayerCanvas) {
            let wrapped = ((degree % 5) + 5) % 5
            let target = Float(12 * (octave + 1 + (degree - wrapped) / 5) + key + steps[wrapped])
            let nearest = notes.min { abs($0.midi - target) < abs($1.midi - target) }!
            var sound = resample(library.shot(nearest.entry), speed: pow(2, (target - nearest.midi) / 12))
            if t < 0.5 {
                var soften = Biquad(.lowpass, 1500 * pow(8, t / 0.5))
                for k in sound.indices { sound[k] = soften.process(sound[k]) }
            }
            fadeEnd(&sound, seconds: 0.3)
            c.add(sound, at: Int(time * rate), gain: gain, pan: pan)
        }

        var time = random.uniform(0...2)
        while time < c.seconds {
            if random.chance(0.7) {
                let count = random.int(3..<7)
                var degree = random.int(0..<6)
                let direction = random.chance(0.5) ? 1 : -1
                let spacing = random.uniform(0.25...0.5) * (1.3 - 0.5 * d)
                for _ in 0..<count {
                    pluck(degree, octave: 3, at: time, gain: random.uniform(0.75...1), pan: -0.3 + 0.06 * Float(degree), into: &c)
                    time += spacing * random.uniform(0.9...1.1)
                    degree = max(0, min(10, degree + direction * (random.chance(0.25) ? 2 : 1)))
                }
            } else {
                let root = random.int(0..<3)
                for (string, degree) in [root, root + 3, root + 5, root + 7].enumerated() {
                    pluck(degree, octave: 2, at: time + 0.03 * Float(string), gain: 0.7, pan: -0.2 + 0.13 * Float(string), into: &c)
                }
                time += 1.5
            }
            time += random.uniform(0.5...1.5) * (4.5 - 4 * d)
        }
    }

    private static func drumSamples(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float, _ library: SampleLibrary) {
        let low = library.entries(for: .drums, .shot, tagged: "low").map { library.shot($0) }
        let high = library.entries(for: .drums, .shot, tagged: "high").map { library.shot($0) }
        let shaker = library.entries(for: .drums, .shot, tagged: "shaker").map { library.shot($0) }
        let pitch = 0.85 + 0.35 * t
        let lowHits = low.map { resample($0, speed: pitch) }
        let highHits = high.map { resample($0, speed: pitch) }

        let bpm = 60 + 50 * d
        let bars = max(1, Int((c.seconds * bpm / 60 / 4).rounded()))
        let stepFrames = Double(c.period) / Double(bars * 8)

        // One bar's pattern on an eighth-note grid: the same sound for the same beat, so it
        // grooves instead of rattling.
        var pattern: [(low: Int?, high: Int?)] = Array(repeating: (nil, nil), count: 8)
        if !lowHits.isEmpty {
            pattern[0].low = 0
            if random.chance(0.6) { pattern[random.chance(0.5) ? 3 : 5].low = random.int(0..<lowHits.count) }
            if random.chance(0.3) { pattern[6].low = 0 }
        }
        if !highHits.isEmpty {
            let main = random.int(0..<highHits.count)
            for step in 0..<8 where pattern[step].low == nil {
                if step == 2 || step == 6 ? random.chance(0.9) : random.chance(0.15 + 0.35 * d) {
                    pattern[step].high = step % 2 == 0 ? main : random.int(0..<highHits.count)
                }
            }
        }

        for bar in 0..<bars {
            for step in 0..<8 {
                let onset = Int(Double(bar * 8 + step) * stepFrames) + Int(random.uniform(-0.005...0.005) * rate)
                let velocity = random.uniform(0.8...1)
                var hit = pattern[step]
                if bar % 4 == 3, step > 0, random.chance(0.15), !highHits.isEmpty {
                    hit.high = hit.high == nil ? random.int(0..<highHits.count) : nil
                }
                if let index = hit.low {
                    c.add(lowHits[index], at: onset, gain: velocity, pan: 0)
                }
                if let index = hit.high {
                    c.add(highHits[index], at: onset, gain: 0.75 * velocity * (step % 2 == 0 ? 1 : 0.7), pan: 0.25)
                }
                if d > 0.3, !shaker.isEmpty {
                    c.add(shaker[(bar * 8 + step) % shaker.count], at: onset, gain: 0.25 * velocity * (step % 2 == 0 ? 1 : 0.6), pan: -0.35)
                }
            }
        }
    }

    private static func citySamples(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float, _ library: SampleLibrary) {
        addBlendedBeds(&c, (library.entries(for: .city, .bed, tagged: "light"), library.entries(for: .city, .bed, tagged: "heavy")),
                       d, speed: 1, &random, library)
        let cars = library.entries(for: .city, .shot, tagged: "car")
        let horns = library.entries(for: .city, .shot, tagged: "horn")
        let closeness = 0.45 + 0.55 * t

        if !cars.isEmpty {
            let count = random.eventCount(perSecond: 0.02 + 0.2 * d, seconds: c.seconds)
            for _ in 0..<count {
                let sound = resample(library.shot(cars[random.int(0..<cars.count)]), speed: random.uniform(0.93...1.07))
                c.add(sound, at: random.int(0..<c.period), gain: 0.35 * closeness * random.uniform(0.5...1), pan: random.uniform(-0.6...0.6))
            }
        }
        if !horns.isEmpty {
            let count = random.eventCount(perSecond: 0.004 + 0.02 * d, seconds: c.seconds)
            for _ in 0..<count {
                var sound = resample(library.shot(horns[random.int(0..<horns.count)]), speed: random.uniform(0.95...1.05))
                var distance = Biquad(.lowpass, 1500 + 3000 * t)
                for k in sound.indices { sound[k] = distance.process(sound[k]) }
                c.add(sound, at: random.int(0..<c.period), gain: 0.15 * closeness * random.uniform(0.4...1), pan: random.uniform(-0.8...0.8))
            }
        }

        // Farther away is duller, and a little quieter.
        let cutoff = 1500 * pow(20000 / 1500, t)
        var filters = (Biquad(.lowpass, cutoff), Biquad(.lowpass, cutoff))
        for i in 0..<c.bedCount {
            c.bedL[i] = filters.0.process(c.bedL[i]) * closeness
            c.bedR[i] = filters.1.process(c.bedR[i]) * closeness
        }
    }

    // MARK: Helpers

    /// Varispeed with cubic interpolation: `speed` 2 is an octave up and half as long.
    static func resample(_ input: [Float], speed: Float, count: Int? = nil) -> [Float] {
        guard speed > 0, input.count > 3 else { return input }
        if abs(speed - 1) < 0.0005, count == nil || count == input.count { return input }
        let length = count ?? Int(Float(input.count - 3) / speed)
        var output = [Float](repeating: 0, count: max(length, 0))
        input.withUnsafeBufferPointer { x in
            let last = x.count - 2
            for i in 0..<output.count {
                let position = Double(i) * Double(speed)
                let index = Int(position)
                guard index >= 1, index < last else {
                    output[i] = index < x.count ? x[index] : 0
                    continue
                }
                let f = Float(position - Double(index))
                let y0 = x[index - 1], y1 = x[index], y2 = x[index + 1], y3 = x[index + 2]
                let a = -0.5 * y0 + 1.5 * y1 - 1.5 * y2 + 0.5 * y3
                let b = y0 - 2.5 * y1 + 2 * y2 - 0.5 * y3
                let c = -0.5 * y0 + 0.5 * y2
                output[i] = ((a * f + b) * f + c) * f + y1
            }
        }
        return output
    }

    static func fadeEnd(_ samples: inout [Float], seconds: Float = 0.05) {
        let count = min(samples.count, Int(seconds * rate))
        guard count > 0 else { return }
        let start = samples.count - count
        for i in 0..<count {
            samples[start + i] *= 1 - Float(i) / Float(count)
        }
    }

    static func midiNote(of entry: SampleLibrary.Entry, _ samples: [Float], _ library: SampleLibrary) -> Float {
        if let midi = entry.midi { return midi }
        let hz = SampleCache.shared.pitch(for: library.url(for: entry)) {
            PitchEstimator.estimate(samples) ?? 261.63
        }
        return 69 + 12 * log2(hz / 440)
    }

    /// The nearest note of the key's major pentatonic scale, as a MIDI number.
    static func nearestScaleNote(to midi: Float, key: Int) -> Float {
        let steps = [0, 2, 4, 7, 9]
        let base = Int(midi.rounded(.down))
        var best = Float(base)
        var distance = Float.infinity
        for candidate in (base - 6)...(base + 6) {
            let pitchClass = ((candidate - key) % 12 + 12) % 12
            if steps.contains(pitchClass), abs(Float(candidate) - midi) < distance {
                distance = abs(Float(candidate) - midi)
                best = Float(candidate)
            }
        }
        return best
    }
}
