import Foundation

private let rate = Float(SoundscapeRenderer.sampleRate)

/// The Japan group, Footsteps and New York. Each layer has one arrangement; what it plays comes from the recordings, or
/// from the synthesized stand-ins at the bottom when those are missing.
extension SoundscapeRenderer {
    /// One playable sound and the note it is (only meaningful for instruments).
    private struct Shot {
        var samples: [Float]
        var midi: Float = 60
    }

    static func japan(_ layer: SoundscapeLayer, _ c: inout LayerCanvas, _ random: inout SplitMix64,
                      _ d: Float, _ t: Float, key: Int, library: SampleLibrary?) {
        func shots(_ tag: String? = nil) -> [Shot] {
            guard let library else { return standIns(for: layer, tag) }
            return library.entries(for: layer, .shot, tagged: tag).map { entry in
                let samples = library.shot(entry)
                return Shot(samples: samples, midi: layer.isTonal ? midiNote(of: entry, samples, library) : 60)
            }
        }
        func bed(_ density: Float) {
            guard let library else { return standInBed(layer, &c, &random, density) }
            addBlendedBeds(&c, (library.entries(for: layer, .bed, tagged: "light"), library.entries(for: layer, .bed, tagged: "heavy")),
                           density, speed: 1, &random, library)
        }

        switch layer {
        case .crossing: crossing(&c, &random, d, t, piyo: shots("piyo"), kakkou: shots("kakkou"))
        case .railCrossing:
            // Whole events (bells, train, gate), so spread out: two at once is one too many.
            scatter(shots(), &c, &random, count: random.eventCount(perSecond: (0.5 + 1.1 * d) / 60, seconds: c.seconds, minimum: 1),
                    gain: 0.75...1, pan: 0.5, closeness: t)
        case .station:
            bed(d)
            place(&c, closeness: t)
            scatter(shots("gate"), &c, &random, count: random.eventCount(perSecond: 0.03 + 0.3 * d, seconds: c.seconds, minimum: 1),
                    gain: 0.1...0.25, pan: 0.7, closeness: t)
            scatter(shots("signal"), &c, &random, count: random.eventCount(perSecond: 0.012 + 0.02 * d, seconds: c.seconds),
                    gain: 0.08...0.15, pan: 0.6, closeness: t)
            scatter(shots("train"), &c, &random, count: random.eventCount(perSecond: (0.4 + 1.6 * d) / 60, seconds: c.seconds, minimum: 1),
                    gain: 0.35...0.55, pan: 0.4, closeness: t, fade: 1)
        case .cicadas:
            bed(d)
            place(&c, closeness: t, farthest: 5000)
        case .uguisu:
            scatter(shots(), &c, &random, count: random.eventCount(perSecond: 0.03 + 0.17 * d, seconds: c.seconds, minimum: 1),
                    gain: 0.4...1, pan: 0.8, closeness: t, farthest: 3500, fade: 0.12)
        case .furin: furin(&c, &random, d, t, key: key, shots())
        case .shishiOdoshi:
            bed(0.5)
            for i in c.bedL.indices {
                c.bedL[i] *= 0.6 + 0.5 * d
                c.bedR[i] *= 0.6 + 0.5 * d
            }
            // The more water, the sooner the pipe is full. Nearly regular, like the real thing.
            let knocks = shots().map { resample($0.samples, speed: 0.8 + 0.4 * t) }
            guard !knocks.isEmpty else { return }
            let count = max(1, Int(c.seconds / (24 - 17 * d)))
            for index in 0..<count {
                let onset = (Float(index) + random.uniform(0.35...0.65)) * Float(c.period) / Float(count)
                c.add(knocks[random.int(0..<knocks.count)], at: Int(onset), gain: random.uniform(0.75...0.95), pan: 0.15)
            }
        case .shrine:
            bed(d * 0.6)
            place(&c, closeness: t)
            shrine(&c, &random, d, t, mokugyo: shots("mokugyo"), chant: shots("chant"))
            for (tag, perMinute, gain) in [("coins", 1 + 5 * d, Float(0.4)), ("bell", 0.5 + 2.5 * d, 0.3), ("gong", 0.6 + 1.6 * d, 0.5)] {
                scatter(shots(tag), &c, &random, count: random.eventCount(perSecond: perMinute / 60, seconds: c.seconds),
                        gain: gain * 0.6...gain, pan: 0.5, closeness: t)
            }
        case .koto: koto(&c, &random, d, t, key: key, shots())
        case .shamisen: shamisen(&c, &random, d, t, key: key, shots())
        case .shakuhachi: shakuhachi(&c, &random, d, t, key: key, shots())
        case .taiko: taiko(&c, &random, d, t, don: shots("don"), ka: shots("ka"))
        case .matsuri, .tokyoStreets:
            bed(d)
            place(&c, closeness: t)
        case .oldKyoto:
            bed(d * 0.8)
            place(&c, closeness: t)
            // Someone crossing the nightingale floor of a temple.
            scatter(shots("floor"), &c, &random, count: random.eventCount(perSecond: (0.7 + 1.8 * d) / 60, seconds: c.seconds, minimum: 1),
                    gain: 0.3...0.5, pan: 0.5, closeness: t, fade: 0.3)
        case .newYork:
            bed(d)
            // Past the middle a second, different street on top: more of everything at once.
            if d > 0.5 { bed(d) }
            place(&c, closeness: t)
            // City's cars go by here too, up to one every second and a half.
            let cars = library.map { library in
                library.entries(for: .city, .shot, tagged: "car").map { Shot(samples: library.shot($0)) }
            } ?? shots("car")
            scatter(cars, &c, &random, count: random.eventCount(perSecond: 0.05 + 0.6 * d * d, seconds: c.seconds, minimum: 1),
                    gain: 0.2...0.45, pan: 0.9, closeness: t, fade: 0.3)
            scatter(shots("horn"), &c, &random, count: random.eventCount(perSecond: 0.02 + 0.13 * d, seconds: c.seconds, minimum: 1),
                    gain: 0.08...0.28, pan: 0.8, closeness: t * 0.8, fade: 0.02)
            scatter(shots("siren"), &c, &random, count: random.eventCount(perSecond: (0.3 + 1 * d) / 60, seconds: c.seconds),
                    gain: 0.12...0.25, pan: 0.6, closeness: t * 0.6, fade: 2)
        case .footsteps:
            // The crowd only comes in past a handful of people.
            let crowd = 0.6 * pow(max(0, d - 0.15) / 0.85, 1.3)
            if crowd > 0 {
                if let library {
                    addBlendedBeds(&c, (library.entries(for: layer, .bed, tagged: "pavement"), library.entries(for: layer, .bed, tagged: "gravel")),
                                   t, speed: 1, &random, library)
                } else {
                    standInBed(layer, &c, &random, d)
                }
                for i in c.bedL.indices {
                    c.bedL[i] *= crowd
                    c.bedR[i] *= crowd
                }
            }
            walkers(&c, &random, d, gravelShare: t, pavement: shots("pavement"), gravel: shots("gravel"))
        default: break
        }
    }

    /// Evens the layers out against the others at the default settings.
    static func japanTrim(_ layer: SoundscapeLayer) -> Float {
        switch layer {
        case .cicadas: 1.8
        case .matsuri: 1.5
        case .tokyoStreets: 1.4
        case .uguisu, .furin, .oldKyoto: 1.3
        case .crossing, .railCrossing, .shishiOdoshi: 0.85
        case .taiko: 0.75
        case .shamisen, .newYork: 0.6
        case .koto, .shakuhachi: 0.4
        default: 1
        }
    }

    // MARK: Placing sounds

    /// Far away is duller and softer. `farthest` is what's left of the highs at the far end: high
    /// singers need more of them, or they'd be gone altogether.
    private static func distance(_ t: Float, farthest: Float = 1800) -> (cutoff: Float, gain: Float) {
        (farthest * pow(18000 / farthest, t), 0.4 + 0.6 * t)
    }

    private static func place(_ c: inout LayerCanvas, closeness t: Float, farthest: Float = 1800) {
        let (cutoff, gain) = distance(t, farthest: farthest)
        var filters = (Biquad(.lowpass, cutoff), Biquad(.lowpass, cutoff))
        for i in 0..<c.bedCount {
            c.bedL[i] = filters.0.process(c.bedL[i]) * gain
            c.bedR[i] = filters.1.process(c.bedR[i]) * gain
        }
    }

    /// Events spread over the loop with some jitter, so there's never a pile-up or a long silence.
    /// No recording comes twice in a row when there's a choice. `fade` eases recordings with a
    /// background of their own in and out.
    private static func scatter(_ shots: [Shot], _ c: inout LayerCanvas, _ random: inout SplitMix64, count: Int,
                                gain: ClosedRange<Float>, pan: Float, closeness t: Float, farthest: Float = 1800, fade: Float = 0) {
        guard !shots.isEmpty, count > 0 else { return }
        let (cutoff, level) = distance(t, farthest: farthest)
        let slot = Float(c.period) / Float(count)
        var last = -1
        for index in 0..<count {
            var pick = random.int(0..<shots.count)
            if pick == last { pick = (pick + 1) % shots.count }
            last = pick
            var sound = shots[pick].samples
            var filter = Biquad(.lowpass, cutoff)
            for k in sound.indices { sound[k] = filter.process(sound[k]) }
            fadeEnd(&sound, seconds: max(fade, 0.1))
            let fadeIn = min(Int(fade * rate), sound.count)
            for k in 0..<fadeIn { sound[k] *= Float(k) / Float(fadeIn) }
            c.add(sound, at: Int((Float(index) + random.uniform(0...0.8)) * slot), gain: level * random.uniform(gain), pan: random.uniform(-pan...pan))
        }
    }

    // MARK: Street, garden and shrine

    /// The green phases of a crossing: "piyo" for one direction, "kakkō" for the other, answered
    /// from across the street the way Japanese signals do it.
    private static func crossing(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float, piyo: [Shot], kakkou: [Shot]) {
        let (cutoff, level) = distance(t)
        let phases = max(1, Int((c.seconds * (1 + 4 * d) / 60).rounded()))
        let slot = Float(c.period) / Float(phases)
        var isPiyo = random.chance(0.5)
        for phase in 0..<phases {
            defer { isPiyo.toggle() }
            guard var near = (isPiyo ? piyo : kakkou).first?.samples else { continue }
            var far = near
            var filters = (Biquad(.lowpass, cutoff), Biquad(.lowpass, cutoff * 0.6))
            for k in near.indices {
                near[k] = filters.0.process(near[k])
                far[k] = filters.1.process(far[k])
            }
            let start = (Float(phase) + random.uniform(0...0.2)) * slot
            let calls = min(random.int(6..<9), max(1, Int(slot / rate / 1.6)))
            for call in 0..<calls {
                let time = start + Float(call) * 1.5 * rate
                c.add(near, at: Int(time), gain: 0.5 * level, pan: -0.45)
                c.add(far, at: Int(time + 0.75 * rate), gain: 0.28 * level, pan: 0.6)
            }
        }
    }

    /// Three glass bells, each with a note of its own, ringing in little gusts.
    private static func furin(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float, key: Int, _ shots: [Shot]) {
        guard let shot = shots.first else { return }
        let bells = [-5, 0, 4].map { offset -> [Float] in
            let target = nearestScaleNote(to: shot.midi - 7 + 10 * (t - 0.5) + Float(offset), key: key)
            var sound = resample(shot.samples, speed: pow(2, (target - shot.midi) / 12))
            fadeEnd(&sound, seconds: 0.5)
            return sound
        }
        let gusts = random.eventCount(perSecond: 0.06 + 0.25 * d, seconds: c.seconds, minimum: 1)
        for _ in 0..<gusts {
            let bell = random.int(0..<bells.count)
            var time = Float(random.int(0..<c.period))
            let strength = random.uniform(0.4...1)
            for ring in 0..<random.int(1..<(3 + Int(3 * d))) {
                c.add(bells[bell], at: Int(time), gain: 0.4 * strength * pow(0.8, Float(ring)) * random.uniform(0.6...1), pan: Float(bell - 1) * 0.5)
                time += random.uniform(0.18...0.7) * rate
            }
        }
    }

    /// Now and then a sutra, with the wooden fish keeping time underneath.
    private static func shrine(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float, mokugyo: [Shot], chant: [Shot]) {
        guard let block = mokugyo.first?.samples else { return }
        let (cutoff, level) = distance(t)
        let rounds = random.eventCount(perSecond: (0.6 + 0.8 * d) / 60, seconds: c.seconds, minimum: 1)
        let slot = Float(c.period) / Float(rounds)
        for round in 0..<rounds {
            let start = (Float(round) + random.uniform(0...0.3)) * slot
            var beats = 24
            if var voice = chant.first?.samples {
                var filter = Biquad(.lowpass, cutoff * 0.6)
                for k in voice.indices { voice[k] = filter.process(voice[k]) }
                fadeEnd(&voice, seconds: 2)
                c.add(voice, at: Int(start), gain: 0.3 * level, pan: -0.15)
                beats = Int(Float(voice.count) / rate / 0.8)
            }
            beats = min(beats, max(1, Int(slot / rate / 0.8)))
            for beat in 0..<beats {
                c.add(block, at: Int(start + (Float(beat) * 0.8 + random.uniform(0...0.015)) * rate),
                      gain: 0.22 * level * random.uniform(0.8...1), pan: 0.2)
            }
        }
    }

    /// People walking by, each with their own pace, shoes and side of the path: they come up from
    /// one side, pass, and fade away on the other.
    private static func walkers(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, gravelShare: Float,
                                pavement: [Shot], gravel: [Shot]) {
        let count = random.eventCount(perSecond: (2.5 + 11 * d) / 60, seconds: c.seconds, minimum: 1)
        let slot = Float(c.period) / Float(count)
        for index in 0..<count {
            let steps = random.chance(gravelShare) ? gravel : pavement
            guard !steps.isEmpty else { continue }
            let shoes = random.uniform(0.88...1.1)
            let sounds = steps.map { resample($0.samples, speed: shoes) }
            let pace = random.uniform(0.5...0.64)
            let seconds = min(random.uniform(14...26), c.seconds)
            let direction: Float = random.chance(0.5) ? 1 : -1
            let nearness = random.uniform(0.5...1)
            let start = (Float(index) + random.uniform(0...0.6)) * slot
            let strides = max(1, Int(seconds / pace))
            var last = -1
            for stride in 0..<strides {
                let x = (Float(stride) + 0.5) / Float(strides) * 2 - 1
                var pick = random.int(0..<sounds.count)
                if pick == last { pick = (pick + 1) % sounds.count }
                last = pick
                let level = nearness * pow(cos(x * .pi / 2), 1.5) * random.uniform(0.75...1)
                let time = Float(stride) * pace + random.uniform(-0.012...0.012)
                c.add(sounds[pick], at: Int(start + time * rate), gain: level, pan: direction * x * 0.85)
            }
        }
    }

    // MARK: Instruments

    /// Mood below the middle: the "in" scale of koto music, with its two semitones, rooted on the
    /// key's relative minor so it shares the key's white notes. From the middle on: the "yo" scale
    /// of folk songs, which is the same major pentatonic every other instrument here plays.
    static func japaneseScale(mood t: Float, key: Int) -> (root: Int, steps: [Int]) {
        t < 0.48 ? (key + 9 - 12, [0, 2, 3, 7, 8]) : (key, [0, 2, 4, 7, 9])
    }

    private struct Player {
        let shots: [Shot]
        let scale: (root: Int, steps: [Int])
        /// Octave of degree 0, as a MIDI number.
        let base: Int

        /// The nearest recorded note, retuned to a step of the scale.
        func note(_ degree: Int, bend: Float = 0) -> [Float] {
            let wrapped = ((degree % 5) + 5) % 5
            let target = Float(base + scale.root + 12 * ((degree - wrapped) / 5) + scale.steps[wrapped]) + bend
            let nearest = shots.min { abs($0.midi - target) < abs($1.midi - target) }!
            return resample(nearest.samples, speed: pow(2, (target - nearest.midi) / 12))
        }
    }

    /// Slow phrases that fall more than they climb, an octave under the last note, and the odd
    /// glissando over all the strings.
    private static func koto(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float, key: Int, _ shots: [Shot]) {
        guard !shots.isEmpty else { return }
        let player = Player(shots: shots, scale: japaneseScale(mood: t, key: key), base: 60)
        func pluck(_ degree: Int, at time: Float, gain: Float, into c: inout LayerCanvas) {
            var sound = player.note(degree)
            fadeEnd(&sound, seconds: 0.4)
            c.add(sound, at: Int(time * rate), gain: gain, pan: -0.35 + 0.07 * Float(degree + 2))
        }
        var time = random.uniform(0...1.5)
        while time < c.seconds {
            if random.chance(0.15) {
                let top = random.int(6..<9)
                for step in 0..<8 {
                    pluck(top - step, at: time, gain: 0.35 + 0.03 * Float(step), into: &c)
                    time += 0.07 + 0.012 * Float(step)
                }
                time += 1.2
            } else {
                var degree = random.int(3..<8)
                for _ in 0..<random.int(3..<7) {
                    pluck(degree, at: time, gain: random.uniform(0.6...0.9), into: &c)
                    // Long and short: a slow line with quick pairs in it.
                    time += (random.chance(0.3) ? 0.28 : random.uniform(0.55...0.95)) * (1.35 - 0.5 * d)
                    degree += random.chance(0.6) ? -random.int(1..<3) : random.int(1..<3)
                    degree = max(-2, min(9, degree))
                }
                pluck(degree, at: time, gain: 0.8, into: &c)
                if degree >= 3 { pluck(degree - 5, at: time + 0.02, gain: 0.55, into: &c) }
                time += 1
            }
            time += random.uniform(0.6...1.6) * (5 - 4 * d)
        }
    }

    /// Short, dry riffs: a repeated note, a run, and a stop.
    private static func shamisen(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float, key: Int, _ shots: [Shot]) {
        guard !shots.isEmpty else { return }
        let player = Player(shots: shots, scale: japaneseScale(mood: t, key: key), base: 48)
        var time = random.uniform(0...1.5)
        while time < c.seconds {
            let beat = random.uniform(0.32...0.42) * (1.25 - 0.45 * d)
            var degree = random.int(2..<7)
            for step in 0..<random.int(5..<11) {
                var sound = player.note(degree)
                fadeEnd(&sound, seconds: 0.1)
                c.add(sound, at: Int(time * rate), gain: (step == 0 ? 0.9 : random.uniform(0.5...0.75)), pan: 0.2)
                time += random.chance(0.35) ? beat / 2 : beat
                if random.chance(0.7) { degree = max(0, min(8, degree + (random.chance(0.55) ? -1 : 1) * random.int(1..<3))) }
            }
            var last = player.note(0)
            fadeEnd(&last, seconds: 0.1)
            c.add(last, at: Int((time + beat * 0.5) * rate), gain: 0.85, pan: 0.2)
            time += beat + random.uniform(0.8...1.8) * (5 - 4 * d)
        }
    }

    /// One breath at a time: a long tone or two, overlapping a little, then silence.
    private static func shakuhachi(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float, key: Int, _ shots: [Shot]) {
        guard !shots.isEmpty else { return }
        let player = Player(shots: shots, scale: japaneseScale(mood: t, key: key), base: 60)
        var time = random.uniform(0...2)
        while time < c.seconds {
            var degree = random.int(1..<7)
            for _ in 0..<random.int(1..<5) {
                var sound = player.note(degree)
                // Cut out of a melody, so the start needs an attack of its own.
                let attack = min(Int(0.09 * rate), sound.count)
                for k in 0..<attack { sound[k] *= Float(k) / Float(attack) }
                fadeEnd(&sound, seconds: 0.5)
                c.add(sound, at: Int(time * rate), gain: random.uniform(0.55...0.85), pan: -0.1)
                time += max(0.5, Float(sound.count) / rate - 0.4)
                degree = max(0, min(8, degree + (random.chance(0.55) ? -1 : 1) * random.int(1..<3)))
            }
            time += random.uniform(1.5...3.5) * (4 - 3 * d)
        }
    }

    /// Don and ka: a slow pattern over two bars, and a roll that speeds up now and then.
    private static func taiko(_ c: inout LayerCanvas, _ random: inout SplitMix64, _ d: Float, _ t: Float, don: [Shot], ka: [Shot]) {
        guard !don.isEmpty else { return }
        let drums = don.map { resample($0.samples, speed: 0.75 + 0.5 * t) }
        let rims = ka.map { resample($0.samples, speed: 0.85 + 0.3 * t) }
        // A whole number of bars, so the beat doesn't stumble at the seam.
        let bars = max(1, Int((c.seconds * (50 + 60 * d) / 60 / 4).rounded()))
        let step = Double(c.period) / Double(bars * 8)
        var dons = Set([0, 8]), kas = Set<Int>()
        for beat in 1..<16 where beat != 8 {
            if random.chance(beat % 2 == 0 ? 0.3 : 0.12) { dons.insert(beat) } else if random.chance(0.15 + 0.2 * d) { kas.insert(beat) }
        }
        for bar in 0..<bars {
            let start = Double(bar * 8) * step
            if bar % 8 == 7 {
                // Oroshi: slow strokes tumbling into fast ones.
                var position = 0.0, gap = 1.8
                var strength: Float = 0.35
                while position < 7.6 {
                    c.add(drums[0], at: Int(start + position * step), gain: strength, pan: 0)
                    position += gap
                    gap = max(gap * 0.8, 0.28)
                    strength = min(strength + 0.035, 0.7)
                }
                continue
            }
            for beat in 0..<8 {
                let slot = (bar % 2) * 8 + beat
                let onset = Int(start + Double(beat) * step) + Int(random.uniform(-0.006...0.006) * rate)
                if dons.contains(slot) {
                    c.add(drums[beat == 0 ? 0 : random.int(0..<drums.count)], at: onset, gain: (beat == 0 ? 0.95 : 0.7) * random.uniform(0.85...1), pan: 0)
                } else if kas.contains(slot), !rims.isEmpty {
                    c.add(rims[random.int(0..<rims.count)], at: onset, gain: 0.3 * random.uniform(0.7...1), pan: 0.2)
                }
            }
        }
    }

    // MARK: Stand-ins

    /// Simple synthesized versions, for when the recordings aren't there.
    private static func standIns(for layer: SoundscapeLayer, _ tag: String?) -> [Shot] {
        var noise = SplitMix64(seed: 11)
        func ring(_ partials: [(hertz: Float, level: Float, decay: Float)], seconds: Float, repeats: Int = 1, every: Float = 0) -> [Float] {
            var out = [Float](repeating: 0, count: Int((seconds + Float(repeats - 1) * every) * rate))
            for index in 0..<repeats {
                for partial in partials {
                    addDecayingSine(to: &out, frequency: partial.hertz, amplitude: partial.level, decay: partial.decay, from: Int(Float(index) * every * rate))
                }
            }
            fadeOutEnd(&out)
            return out
        }
        /// A tone gliding along `pitch` (0...1 to Hz), shaped by a smooth bump.
        func glide(_ seconds: Float, _ pitch: (Float) -> Float) -> [Float] {
            var phase: Float = 0
            let count = Int(seconds * rate)
            return (0..<count).map { k in
                let x = Float(k) / Float(count)
                phase += 2 * .pi * pitch(x) / rate
                return sin(phase) * min(1, x * 12, (1 - x) * 8) * 0.7
            }
        }
        func hiss(_ seconds: Float, _ kind: Biquad.Kind, _ hertz: Float, level: Float, shape: (Float) -> Float) -> [Float] {
            var filter = Biquad(kind, hertz)
            let count = Int(seconds * rate)
            return (0..<count).map { filter.process(noise.nextSigned()) * level * shape(Float($0) / Float(count)) }
        }
        let silence = { (seconds: Float) in [Float](repeating: 0, count: Int(seconds * rate)) }

        switch (layer, tag) {
        case (.crossing, "piyo"): return [Shot(samples: glide(0.28) { 2450 - 950 * $0 })]
        case (.crossing, "kakkou"): return [Shot(samples: glide(0.14) { _ in 1270 } + silence(0.17) + glide(0.26) { _ in 1015 })]
        case (.railCrossing, _):
            let bells = ring([(750, 0.4, 0.25), (1480, 0.25, 0.2), (2230, 0.15, 0.15)], seconds: 1, repeats: 40, every: 0.5)
            var event = bells + silence(4)
            let train = hiss(9, .lowpass, 900, level: 1.6) { pow(sin(.pi * $0), 0.6) }
            for k in train.indices { event[Int(10 * rate) + k] += train[k] }
            return [Shot(samples: event)]
        case (.station, "gate"): return [Shot(samples: ring([(2900, 0.5, 0.08)], seconds: 0.5, repeats: 2, every: 0.14))]
        case (.station, "signal"): return [Shot(samples: ring([(3300, 0.3, 0.1), (900, 0.3, 0.1)], seconds: 0.5, repeats: 5, every: 1.2))]
        case (.station, "train"): return [Shot(samples: hiss(14, .lowpass, 1500, level: 1.4) { pow(sin(.pi * $0), 2) })]
        case (.uguisu, _):
            let song = glide(0.8) { _ in 2200 } + glide(0.1) { 2300 + 1600 * $0 } + silence(0.03) + glide(0.2) { 3900 - 2300 * $0 }
            return [Shot(samples: song)]
        case (.furin, _): return [Shot(samples: ring([(4186, 0.6, 0.7), (8900, 0.15, 0.2)], seconds: 2.3), midi: 108)]
        case (.shishiOdoshi, _): return [Shot(samples: ring([(420, 0.7, 0.06), (930, 0.5, 0.05), (1500, 0.2, 0.02)], seconds: 0.5))]
        case (.shrine, "mokugyo"): return [Shot(samples: ring([(620, 0.7, 0.05), (1750, 0.3, 0.03)], seconds: 0.4))]
        case (.shrine, "bell"): return [Shot(samples: ring([(3100, 0.2, 0.08), (4700, 0.2, 0.06)], seconds: 0.4, repeats: 24, every: 0.11))]
        case (.shrine, "coins"): return [Shot(samples: ring([(5200, 0.3, 0.05), (900, 0.2, 0.03)], seconds: 0.3, repeats: 4, every: 0.13))]
        case (.shrine, "gong"): return [Shot(samples: ring([(230, 0.4, 3), (440, 0.4, 2.5), (850, 0.3, 1.5), (1900, 0.1, 0.5)], seconds: 7))]
        case (.koto, _), (.shamisen, _):
            let isKoto = layer == .koto
            return stride(from: isKoto ? 50 : 45, through: isKoto ? 82 : 72, by: 4).map { midi in
                Shot(samples: pluck(frequency: 440 * pow(2, Float(midi - 69) / 12), brightness: isKoto ? 0.7 : 0.95, seconds: isKoto ? 2.5 : 0.8, &noise),
                     midi: Float(midi))
            }
        case (.shakuhachi, _):
            return [62, 67, 72, 77].map { midi in
                let hertz = 440 * pow(2, Float(midi - 69) / 12)
                let tone = glide(2.4) { hertz * (1 + 0.006 * sin(2 * .pi * 12 * $0) * $0) }
                let breath = hiss(2.4, .bandpass, hertz * 2, level: 0.25) { sin(.pi * $0) }
                return Shot(samples: zip(tone, breath).map { $0 + $1 }, midi: Float(midi))
            }
        case (.taiko, "don"): return [Shot(samples: ring([(78, 0.8, 0.35), (125, 0.4, 0.18), (190, 0.2, 0.08)], seconds: 1.5))]
        case (.taiko, "ka"): return [Shot(samples: ring([(900, 0.5, 0.02), (2100, 0.4, 0.015)], seconds: 0.2))]
        case (.footsteps, "pavement"): return [Shot(samples: hiss(0.09, .bandpass, 1400, level: 2) { pow(1 - $0, 3) })]
        case (.footsteps, "gravel"): return [Shot(samples: hiss(0.3, .highpass, 1200, level: 0.5) { pow(1 - $0, 1.5) })]
        case (.newYork, "car"): return [Shot(samples: hiss(6, .lowpass, 1200, level: 1.6) { pow(sin(.pi * $0), 3) })]
        case (.newYork, "horn"): return [Shot(samples: ring([(400, 0.3, 0.6), (500, 0.3, 0.6), (1200, 0.15, 0.5)], seconds: 0.6))]
        case (.newYork, "siren"): return [Shot(samples: glide(16) { 1100 + 400 * sin(2 * .pi * 4 * $0) })]
        case (.oldKyoto, "floor"): return [Shot(samples: glide(0.12) { 1300 + 500 * $0 } + silence(0.6) + glide(0.1) { 1700 - 300 * $0 })]
        default: return []
        }
    }

    private static func standInBed(_ layer: SoundscapeLayer, _ c: inout LayerCanvas, _ random: inout SplitMix64, _ density: Float) {
        // Centre, width and level of filtered noise, and how fast it pulses.
        let (hertz, q, level, pulse): (Float, Float, Float, Float) = switch layer {
        case .cicadas: (5200, 3, 0.7, 28)
        case .station: (500, 0.5, 0.35, 0)
        case .shishiOdoshi: (1400, 0.7, 0.3, 0)
        case .matsuri: (700, 0.8, 0.35, 2.4)
        case .footsteps: (900, 0.6, 0.35, 0)
        case .tokyoStreets, .newYork: (350, 0.4, 0.4, 0)
        case .oldKyoto: (3700, 4, 0.2, 9)
        default: (3000, 0.5, 0.1, 0)
        }
        var filters = (Biquad(.bandpass, hertz, q: q), Biquad(.bandpass, hertz * 1.04, q: q))
        var swell = Wander(seconds: 3, &random)
        for i in 0..<c.bedCount {
            let wave = pulse > 0 ? 0.65 + 0.35 * sin(2 * .pi * pulse * Float(i) / rate) : 1
            let gain = level * (0.5 + 0.7 * density) * (0.6 + 0.4 * swell.next(&random)) * wave
            c.bedL[i] = filters.0.process(random.nextSigned()) * gain
            c.bedR[i] = filters.1.process(random.nextSigned()) * gain
        }
    }
}
