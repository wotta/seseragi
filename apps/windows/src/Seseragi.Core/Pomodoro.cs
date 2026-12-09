using System.Text.Json.Serialization;

namespace Seseragi.Core;

public enum PomodoroPhase
{
    Focus, ShortBreak, LongBreak,
}

public enum PomodoroStateKind
{
    /// <summary>Nothing started yet, or the round was stopped.</summary>
    Idle,
    Running,
    Paused,
    /// <summary>A break ran out. Focus doesn't restart on its own: you may not be back yet.</summary>
    BreakOver,
}

public sealed record PomodoroState
{
    public PomodoroStateKind Kind { get; init; }
    public PomodoroPhase Phase { get; init; }
    /// <summary>When a running phase ends.</summary>
    public DateTimeOffset Until { get; init; }
    /// <summary>Seconds left in a paused phase.</summary>
    public double Remaining { get; init; }

    public static readonly PomodoroState Idle = new();
    public static readonly PomodoroState BreakOver = new() { Kind = PomodoroStateKind.BreakOver };
    public static PomodoroState Running(PomodoroPhase phase, DateTimeOffset until) => new() { Kind = PomodoroStateKind.Running, Phase = phase, Until = until };
    public static PomodoroState Paused(PomodoroPhase phase, double remaining) => new() { Kind = PomodoroStateKind.Paused, Phase = phase, Remaining = remaining };
}

/// <summary>Focus ended and this break began, or a break ended.</summary>
public sealed record PomodoroEvent(bool StartsBreak, PomodoroPhase? BreakPhase, DateTimeOffset Date);

/// <summary>
/// A pomodoro round as a plain value: focus, break, focus, …, long break. The clock comes in from
/// outside, so it's testable, and it's saved as deadlines, so it carries on across sleep and relaunches.
/// </summary>
public sealed class Pomodoro
{
    [JsonInclude] public PomodoroState State { get; private set; } = PomodoroState.Idle;
    /// <summary>Focus sessions finished in this round. The break after the last one is a long break.</summary>
    [JsonInclude] public int CompletedSessions { get; private set; }

    [JsonIgnore]
    public PomodoroPhase? Phase => State.Kind is PomodoroStateKind.Running or PomodoroStateKind.Paused ? State.Phase : null;

    public static bool IsBreak(PomodoroPhase phase) => phase != PomodoroPhase.Focus;

    public double? Remaining(DateTimeOffset now) => State.Kind switch
    {
        PomodoroStateKind.Running => Math.Max(0, (State.Until - now).TotalSeconds),
        PomodoroStateKind.Paused => State.Remaining,
        _ => null,
    };

    /// <summary>Starts a focus session. During a break, that cuts the break short.</summary>
    public void StartFocus(DateTimeOffset now, PomodoroSettings settings)
    {
        if (CompletedSessions >= settings.SessionsPerRound) CompletedSessions = 0; // The long break is behind us: a new round.
        State = PomodoroState.Running(PomodoroPhase.Focus, now.AddSeconds(settings.Duration(PomodoroPhase.Focus)));
    }

    /// <summary>Ends focus now and starts its break, for when you're done early.</summary>
    public List<PomodoroEvent> SkipToBreak(DateTimeOffset now, PomodoroSettings settings)
    {
        if (Phase != PomodoroPhase.Focus) return [];
        State = PomodoroState.Running(PomodoroPhase.Focus, now);
        return Advance(now, settings);
    }

    public void Pause(DateTimeOffset now)
    {
        if (State.Kind != PomodoroStateKind.Running) return;
        State = PomodoroState.Paused(State.Phase, Math.Max(0, (State.Until - now).TotalSeconds));
    }

    public void Resume(DateTimeOffset now)
    {
        if (State.Kind != PomodoroStateKind.Paused) return;
        State = PomodoroState.Running(State.Phase, now.AddSeconds(State.Remaining));
    }

    /// <summary>Ends the round.</summary>
    public void Stop()
    {
        State = PomodoroState.Idle;
        CompletedSessions = 0;
    }

    /// <summary>
    /// Moves past every phase that has run out by <paramref name="now"/>. A break is timed from the moment
    /// focus ended, not from when this is called, so after the PC slept through a whole break the round
    /// catches up instead of starting that break late.
    /// </summary>
    public List<PomodoroEvent> Advance(DateTimeOffset now, PomodoroSettings settings)
    {
        var events = new List<PomodoroEvent>();
        while (State.Kind == PomodoroStateKind.Running && State.Until <= now)
        {
            var end = State.Until;
            if (State.Phase == PomodoroPhase.Focus)
            {
                CompletedSessions++;
                var next = CompletedSessions >= settings.SessionsPerRound ? PomodoroPhase.LongBreak : PomodoroPhase.ShortBreak;
                State = PomodoroState.Running(next, end.AddSeconds(settings.Duration(next)));
                events.Add(new PomodoroEvent(true, next, end));
            }
            else
            {
                State = PomodoroState.BreakOver;
                events.Add(new PomodoroEvent(false, null, end));
            }
        }
        return events;
    }
}

public sealed record PomodoroSettings
{
    public int FocusMinutes { get; set; } = 25;
    public int ShortBreakMinutes { get; set; } = 5;
    public int LongBreakMinutes { get; set; } = 15;
    public int SessionsPerRound { get; set; } = 4;
    /// <summary>Seconds of countdown before the screen locks when a break starts: 0 (off), 5 or 10.</summary>
    public int LockDelaySeconds { get; set; }
    /// <summary>Name of a sound in C:\Windows\Media, played when a break starts and when it ends.</summary>
    public string Chime { get; set; } = "Windows Notify Calendar";
    /// <summary>Pauses the looping sound for the break; it comes back with the next focus session.</summary>
    public bool PausesSoundDuringBreaks { get; set; } = true;

    public double Duration(PomodoroPhase phase) => Math.Max(1, phase switch
    {
        PomodoroPhase.Focus => FocusMinutes,
        PomodoroPhase.ShortBreak => ShortBreakMinutes,
        _ => LongBreakMinutes,
    }) * 60.0;
}
