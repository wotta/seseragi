import Foundation

/// Where playback is in a looping sound. Kept against a clock instead of read from the audio
/// engine, because the engine forgets its place whenever it stops: an output device change, a
/// relaunch. A second or so of drift over hours doesn't matter for background sound.
public struct LoopTimeline: Equatable, Sendable {
    /// One pass of the loop, in seconds.
    public let length: TimeInterval
    /// The position at `runningSince`, or the frozen position while paused.
    private var anchor: TimeInterval
    private var runningSince: TimeInterval?

    /// Starts running at `position` (wrapped into the loop).
    public init(length: TimeInterval, startingAt position: TimeInterval = 0, now: TimeInterval) {
        self.length = length
        anchor = Self.wrap(position, into: length)
        runningSince = now
    }

    public var isRunning: Bool { runningSince != nil }

    public func position(at now: TimeInterval) -> TimeInterval {
        guard let runningSince else { return anchor }
        return Self.wrap(anchor + max(0, now - runningSince), into: length)
    }

    public mutating func pause(at now: TimeInterval) {
        anchor = position(at: now)
        runningSince = nil
    }

    public mutating func resume(at now: TimeInterval) {
        guard runningSince == nil else { return }
        runningSince = now
    }

    /// `time` folded into `0..<length`; 0 when the loop has no length.
    public static func wrap(_ time: TimeInterval, into length: TimeInterval) -> TimeInterval {
        guard length > 0, time.isFinite else { return 0 }
        let remainder = time.truncatingRemainder(dividingBy: length)
        return remainder < 0 ? remainder + length : remainder
    }
}
