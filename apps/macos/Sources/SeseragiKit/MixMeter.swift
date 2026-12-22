import Foundation

/// Tells how well each layer of a mix can be heard over the others. Loudness alone misleads:
/// thunder is mostly deep bass, which measures loud but which ears (and small speakers) hardly
/// pick up, so levels are weighted roughly the way hearing is.
public enum MixMeter {
    public struct Reading: Sendable, Equatable {
        public let layer: SoundscapeLayer
        /// Average level in dB, bass discounted. Only meaningful next to the other layers' levels.
        public let level: Double
        /// Share of the loop, 0...1, in which this layer is louder than all the others together.
        public let onTop: Double
        /// How often it rises clearly (6 dB) above the others: thunderclaps you'd notice, say.
        public let clearMoments: Int
    }

    /// Measures the loop exactly as it would be saved: same length, same seed, same strikes.
    public static func measure(_ scape: Soundscape, frames: Int = SoundscapeRenderer.loopPeriod()) -> [Reading] {
        let layers = scape.activeLayers
        let energies = layers.map { layer in
            let gain = Double(SoundscapeRenderer.gain(forVolume: scape[layer].volume))
            return energy(SoundscapeRenderer.renderLayer(layer, of: scape, frames: frames)).map { $0 * gain * gain }
        }
        return layers.indices.map { index in
            let own = energies[index]
            let others = own.indices.map { window in
                energies.indices.reduce(0.0) { $1 == index ? $0 : $0 + energies[$1][window] }
            }
            return reading(layers[index], own: own, others: others)
        }
    }

    private static let silence = 1e-12

    static func reading(_ layer: SoundscapeLayer, own: [Double], others: [Double]) -> Reading {
        var onTop = 0
        var moments = 0
        var isStandingOut = false
        for (mine, rest) in zip(own, others) {
            let margin = decibels(mine) - decibels(rest)
            if margin > 0 { onTop += 1 }
            if margin > 6, !isStandingOut {
                moments += 1
                isStandingOut = true
            } else if margin < 0 {
                isStandingOut = false // Has to sink back before the next one counts.
            }
        }
        let windows = Double(max(own.count, 1))
        return Reading(layer: layer, level: decibels(own.reduce(0, +) / windows), onTop: Double(onTop) / windows, clearMoments: moments)
    }

    private static func decibels(_ energy: Double) -> Double { 10 * log10(max(energy, silence)) }

    /// Mean energy per half second, after highpasses with the corner frequencies of A-weighting.
    static func energy(_ buffer: StereoBuffer) -> [Double] {
        let window = Int(SoundscapeRenderer.sampleRate / 2)
        let left = weighted(buffer.left), right = weighted(buffer.right)
        return stride(from: 0, to: buffer.count, by: window).map { start in
            let end = min(start + window, buffer.count)
            var sum = 0.0
            for i in start..<end { sum += Double(left[i] * left[i] + right[i] * right[i]) }
            return sum / Double(2 * (end - start))
        }
    }

    private static func weighted(_ samples: [Float]) -> [Float] {
        var out = samples
        for corner: Float in [20.6, 20.6, 107.7, 737.9] {
            let a = exp(-2 * .pi * corner / Float(SoundscapeRenderer.sampleRate))
            var previousIn: Float = 0, previousOut: Float = 0
            for i in out.indices {
                let x = out[i]
                previousOut = a * (previousOut + x - previousIn)
                previousIn = x
                out[i] = previousOut
            }
        }
        return out
    }
}
