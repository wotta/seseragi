import AVFoundation

/// Short sounds are decoded into memory and looped sample-accurately by the player node.
/// Most clips weren't cut to loop, so the end is crossfaded into the start to hide the seam.
public enum LoopBuffer {
    /// Anything longer streams from disk instead (a 10-hour rain video would need gigabytes of PCM).
    public static let maximumDuration: TimeInterval = 120

    public static func crossfadeDuration(forLoopOf duration: TimeInterval) -> TimeInterval {
        duration < 2 ? 0 : min(1, duration * 0.04)
    }

    public static func make(from url: URL) throws -> AVAudioPCMBuffer {
        let file = try AVAudioFile(forReading: url)
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: file.processingFormat,
            frameCapacity: AVAudioFrameCount(clamping: file.length)
        ) else { throw SoundFocusError.cannotDecode }
        try file.read(into: buffer)

        let duration = Double(buffer.frameLength) / buffer.format.sampleRate
        let fadeFrames = crossfadeDuration(forLoopOf: duration) * buffer.format.sampleRate
        applySeamCrossfade(to: buffer, frames: AVAudioFrameCount(fadeFrames))
        return buffer
    }

    @concurrent
    public static func load(from url: URL) async throws -> sending AVAudioPCMBuffer {
        try make(from: url)
    }

    /// Blends the last `frames` samples into the first ones (equal-power) and drops the tail,
    /// so the sample after the new end is, in effect, the old continuation of the end.
    public static func applySeamCrossfade(to buffer: AVAudioPCMBuffer, frames: AVAudioFrameCount) {
        let total = Int(buffer.frameLength)
        let fade = min(Int(frames), total / 4)
        guard fade > 0, let channels = buffer.floatChannelData else { return }

        let kept = total - fade
        for channel in 0..<Int(buffer.format.channelCount) {
            let samples = channels[channel]
            for i in 0..<fade {
                let angle = (Float(i) + 0.5) / Float(fade) * (.pi / 2)
                samples[i] = samples[i] * sin(angle) + samples[kept + i] * cos(angle)
            }
        }
        buffer.frameLength = AVAudioFrameCount(kept)
    }
}
