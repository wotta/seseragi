import Foundation

/// A pomodoro round as a plain value: focus, break, focus, …, long break. The clock comes in from
/// outside, so it's testable, and it's saved as deadlines, so it carries on across sleep and relaunches.
public struct Pomodoro: Codable, Equatable, Sendable {
    public enum Phase: String, Codable, Sendable {
        case focus, shortBreak, longBreak

        public var isBreak: Bool { self != .focus }
    }

    public enum State: Codable, Equatable, Sendable {
        /// Nothing started yet, or the round was stopped.
        case idle
        case running(Phase, until: Date)
        case paused(Phase, remaining: TimeInterval)
        /// A break ran out. Focus doesn't restart on its own: you may not be back yet.
        case breakOver
    }

    public enum Event: Equatable, Sendable {
        /// Focus ended and this break began.
        case breakStarted(Phase, at: Date)
        case breakEnded(at: Date)

        public var date: Date {
            switch self {
            case .breakStarted(_, let date), .breakEnded(let date): date
            }
        }

        public var startsBreak: Bool {
            if case .breakStarted = self { true } else { false }
        }
    }

    public private(set) var state = State.idle
    /// Focus sessions finished in this round. The break after the last one is a long break.
    public private(set) var completedSessions = 0

    public init() {}

    public var phase: Phase? {
        switch state {
        case .running(let phase, _), .paused(let phase, _): phase
        case .idle, .breakOver: nil
        }
    }

    public func remaining(at now: Date) -> TimeInterval? {
        switch state {
        case .running(_, let end): max(0, end.timeIntervalSince(now))
        case .paused(_, let remaining): remaining
        case .idle, .breakOver: nil
        }
    }

    /// Starts a focus session. During a break, that cuts the break short.
    public mutating func startFocus(at now: Date, settings: PomodoroSettings) {
        if completedSessions >= settings.sessionsPerRound {
            completedSessions = 0 // The long break is behind us: a new round.
        }
        state = .running(.focus, until: now.addingTimeInterval(settings.duration(of: .focus)))
    }

    /// Ends focus now and starts its break, for when you're done early.
    public mutating func skipToBreak(at now: Date, settings: PomodoroSettings) -> [Event] {
        guard phase == .focus else { return [] }
        state = .running(.focus, until: now)
        return advance(to: now, settings: settings)
    }

    public mutating func pause(at now: Date) {
        guard case .running(let phase, let end) = state else { return }
        state = .paused(phase, remaining: max(0, end.timeIntervalSince(now)))
    }

    public mutating func resume(at now: Date) {
        guard case .paused(let phase, let remaining) = state else { return }
        state = .running(phase, until: now.addingTimeInterval(remaining))
    }

    /// Ends the round.
    public mutating func stop() {
        state = .idle
        completedSessions = 0
    }

    /// Moves past every phase that has run out by `now`. A break is timed from the moment focus
    /// ended, not from when this is called, so after the Mac slept through a whole break the round
    /// catches up instead of starting that break late.
    public mutating func advance(to now: Date, settings: PomodoroSettings) -> [Event] {
        var events: [Event] = []
        while case .running(let phase, let end) = state, end <= now {
            if phase == .focus {
                completedSessions += 1
                let next: Phase = completedSessions >= settings.sessionsPerRound ? .longBreak : .shortBreak
                state = .running(next, until: end.addingTimeInterval(settings.duration(of: next)))
                events.append(.breakStarted(next, at: end))
            } else {
                state = .breakOver
                events.append(.breakEnded(at: end))
            }
        }
        return events
    }
}

public struct PomodoroSettings: Codable, Equatable, Sendable {
    /// How long the countdown before the screen locks runs when a break starts.
    public enum LockDelay: Int, Codable, CaseIterable, Sendable {
        case off = 0
        case fiveSeconds = 5
        case tenSeconds = 10
    }

    public var focusMinutes = 25
    public var shortBreakMinutes = 5
    public var longBreakMinutes = 15
    public var sessionsPerRound = 4
    public var lockDelay = LockDelay.off
    /// Name of a sound in /System/Library/Sounds, played when a break starts and when it ends.
    public var chime = "Glass"
    /// Pauses the looping sound for the break; it comes back with the next focus session.
    public var pausesSoundDuringBreaks = true

    public init() {}

    public func duration(of phase: Pomodoro.Phase) -> TimeInterval {
        let minutes = switch phase {
        case .focus: focusMinutes
        case .shortBreak: shortBreakMinutes
        case .longBreak: longBreakMinutes
        }
        return TimeInterval(max(1, minutes) * 60)
    }
}
