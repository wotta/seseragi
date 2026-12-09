import AVFoundation

public enum NoiseColor: String, CaseIterable, Codable, Sendable {
    case brown, pink, white

    public var title: String { "\(rawValue.capitalized) Noise" }
}

/// Renders stereo noise to a WAV file. 40 seconds with independent channels is long enough that
/// the repetition can't be heard, and the player crossfades the loop seam.
public enum NoiseGenerator {
    public static let duration: TimeInterval = 40
    static let sampleRate: Double = 44_100

    public static func write(_ color: NoiseColor, to url: URL) throws {
        let frames = AVAudioFrameCount(duration * sampleRate)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let channels = buffer.floatChannelData else { throw SoundFocusError.cannotDecode }
        buffer.frameLength = frames

        var random = SplitMix64(seed: .random(in: .min ... .max))
        for channel in 0..<Int(format.channelCount) {
            render(color, into: channels[channel], count: Int(frames), random: &random)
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

    static func render(_ color: NoiseColor, into samples: UnsafeMutablePointer<Float>, count: Int, random: inout SplitMix64) {
        switch color {
        case .white:
            for i in 0..<count {
                samples[i] = random.nextSigned() * 0.2
            }
        case .pink:
            // Paul Kellet's refined pink noise filter.
            var b0: Float = 0, b1: Float = 0, b2: Float = 0, b3: Float = 0, b4: Float = 0, b5: Float = 0, b6: Float = 0
            for i in 0..<count {
                let white = random.nextSigned()
                b0 = 0.99886 * b0 + white * 0.0555179
                b1 = 0.99332 * b1 + white * 0.0750759
                b2 = 0.96900 * b2 + white * 0.1538520
                b3 = 0.86650 * b3 + white * 0.3104856
                b4 = 0.55000 * b4 + white * 0.5329522
                b5 = -0.7616 * b5 - white * 0.0168980
                let pink = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362
                b6 = white * 0.115926
                samples[i] = max(-1, min(1, pink * 0.1))
            }
        case .brown:
            // Leaky integrator: integrated white noise that can't drift off.
            var last: Float = 0
            for i in 0..<count {
                last = (last + 0.02 * random.nextSigned()) / 1.02
                samples[i] = max(-1, min(1, last * 3.5))
            }
        }
    }
}

struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in -1...1.
    mutating func nextSigned() -> Float {
        Float(next() >> 40) / Float(1 << 24) * 2 - 1
    }
}
