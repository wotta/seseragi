using System.Collections.ObjectModel;
using System.IO;
using System.Media;
using System.Runtime.InteropServices;
using System.Windows.Threading;
using Seseragi.Core;

namespace Seseragi;

public enum Pane
{
    Sounds, Focus,
}

public sealed class TaskRow(FocusTask task) : Observable
{
    FocusTask task = task;
    public FocusTask Task => task;
    public Guid Id => task.Id;
    public string Title => task.Title;
    public bool IsDone => task.IsDone;
    public string Glyph => task.IsDone ? "" : "";

    public void Update(FocusTask updated)
    {
        task = updated;
        Raise(nameof(Title), nameof(IsDone), nameof(Glyph), nameof(Task));
    }
}

/// <summary>
/// The pomodoro timer and its checklist. Both are saved on every change, so you can walk away
/// (lock screen, sleep, quit) and resume with whatever you hadn't ticked off yet. The checklist lives
/// in a file that <c>seseragi todo</c> edits too; the app watches it.
/// </summary>
public sealed class FocusModel : Observable, IDisposable
{
    /// <summary>
    /// A phase that ended longer ago than this ended while the PC slept or Seseragi wasn't running.
    /// Catch up quietly then: no chime, and certainly no lock right as you come back.
    /// </summary>
    static readonly TimeSpan LiveWindow = TimeSpan.FromSeconds(30);

    static readonly string MediaFolder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "Media");

    /// <summary>The Windows alert sounds, for the chime picker.</summary>
    public static readonly IReadOnlyList<string> Chimes = LoadChimes();

    readonly Dispatcher dispatcher;
    readonly AppModel sounds;
    readonly FocusTaskStore taskStore;
    readonly DispatcherTimer ticker;
    readonly FileSystemWatcher? watcher;
    DispatcherTimer? reloadTimer;
    DispatcherTimer? lockTimer;
    LockCountdownWindow? lockWindow;
    int? lockCountdown;
    Pane pane;
    DateTimeOffset now = DateTimeOffset.Now;

    public ObservableCollection<TaskRow> Tasks { get; } = [];

    public FocusModel(Dispatcher dispatcher, AppModel sounds, FocusTaskStore taskStore)
    {
        this.dispatcher = dispatcher;
        this.sounds = sounds;
        this.taskStore = taskStore;
        ReplaceTasks(LoadTasks());
        pane = Pomodoro.State.Kind != PomodoroStateKind.Idle || Tasks.Any(t => !t.IsDone) ? Pane.Focus : Pane.Sounds;
        ticker = new DispatcherTimer(DispatcherPriority.Normal, dispatcher);
        ticker.Tick += (_, _) => Tick();
        Tasks.CollectionChanged += (_, _) => RaiseTimerText();

        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(taskStore.Path)!);
            watcher = new FileSystemWatcher(Path.GetDirectoryName(taskStore.Path)!, Path.GetFileName(taskStore.Path))
            {
                NotifyFilter = NotifyFilters.LastWrite | NotifyFilters.FileName | NotifyFilters.Size,
                EnableRaisingEvents = true,
            };
            watcher.Changed += (_, _) => dispatcher.BeginInvoke(ScheduleReload);
            watcher.Created += (_, _) => dispatcher.BeginInvoke(ScheduleReload);
            watcher.Renamed += (_, _) => dispatcher.BeginInvoke(ScheduleReload);
        }
        catch (Exception) { } // No live reload, then; the list still loads on start.

        StartTicking();
    }

    Pomodoro Pomodoro => sounds.Settings.Pomodoro;
    public PomodoroSettings Settings => sounds.Settings.PomodoroSettings;

    public Pane Pane { get => pane; set => Set(ref pane, value); }
    public int? LockCountdown { get => lockCountdown; private set { if (Set(ref lockCountdown, value)) Raise(nameof(IsLockCountingDown), nameof(LockProgress)); } }
    public bool IsLockCountingDown => LockCountdown is not null;
    public double LockProgress => Settings.LockDelaySeconds > 0 && LockCountdown is { } left ? (double)left / Settings.LockDelaySeconds : 0;

    public PomodoroStateKind StateKind => Pomodoro.State.Kind;
    public PomodoroPhase? Phase => Pomodoro.Phase;
    public bool IsBreak => Phase is { } phase && Pomodoro.IsBreak(phase);
    public int CompletedSessions => Math.Min(Pomodoro.CompletedSessions, Settings.SessionsPerRound);
    public int OpenTaskCount => Tasks.Count(t => !t.IsDone);
    /// <summary>Focus needs something to work on.</summary>
    public bool CanStartFocus => OpenTaskCount > 0;
    public double? Remaining => Pomodoro.Remaining(now);

    public string Title => Pomodoro.State.Kind switch
    {
        PomodoroStateKind.Idle => "Focus",
        PomodoroStateKind.Running when Pomodoro.State.Phase == PomodoroPhase.Focus => "Focusing",
        PomodoroStateKind.Running when Pomodoro.State.Phase == PomodoroPhase.ShortBreak => "Short break",
        PomodoroStateKind.Running => "Long break",
        PomodoroStateKind.Paused => "Paused",
        _ => "Welcome back",
    };

    /// <summary>The countdown, or the length of the next focus session when nothing runs.</summary>
    public string Time => Clock(Remaining ?? Settings.Duration(PomodoroPhase.Focus));
    public bool IsCounting => Remaining is not null;

    public string Hint
    {
        get
        {
            var open = OpenTaskCount;
            var items = open == 1 ? "1 item" : $"{open} items";
            return Pomodoro.State.Kind switch
            {
                PomodoroStateKind.Idle => open == 0 ? "Add what you'll work on below, then start." : $"{items} on the list.",
                PomodoroStateKind.Running or PomodoroStateKind.Paused when Pomodoro.State.Phase == PomodoroPhase.Focus =>
                    open == 0 ? "All done. Add more, or take your break early." : $"{items} to go.",
                PomodoroStateKind.Running or PomodoroStateKind.Paused => "Step away for a bit. The list waits for you.",
                _ => open == 0 ? "Everything's ticked off. Add what's next." : $"Pick up where you left off: {items} to go.",
            };
        }
    }

    public string PrimaryTitle => Pomodoro.State.Kind switch
    {
        PomodoroStateKind.Idle => "Start Focus",
        PomodoroStateKind.BreakOver => "Resume Focus",
        _ => "Back to Focus",
    };

    /// <summary>"Start Focus", "Back to Focus" (during a break) or "Resume Focus" (after one).</summary>
    public bool ShowsPrimary => Pomodoro.State.Kind is PomodoroStateKind.Idle or PomodoroStateKind.BreakOver
        || (Pomodoro.State.Kind == PomodoroStateKind.Running && IsBreak);
    public bool ShowsPause => Pomodoro.State.Kind == PomodoroStateKind.Running && Pomodoro.State.Phase == PomodoroPhase.Focus;
    public bool ShowsResume => Pomodoro.State.Kind == PomodoroStateKind.Paused;
    public bool ShowsSkip => ShowsPause;
    public bool ShowsStop => Pomodoro.State.Kind != PomodoroStateKind.Idle;
    public bool ShowsSettingsNote => Phase is not null;

    /// <summary>For the tray tooltip and icon: what the timer is doing, or null when it's idle.</summary>
    public string? TrayStatus => Remaining is { } left ? $"{Title} · {Clock(left)}" : Pomodoro.State.Kind == PomodoroStateKind.BreakOver ? "Break's over" : null;

    /// <summary>"4:59", rounded up: it shows 0:01 for the last second, never 0:00 while time is left.</summary>
    public static string Clock(double seconds)
    {
        var total = (int)Math.Ceiling(seconds);
        return $"{total / 60}:{total % 60:00}";
    }

    public event Action? TimerChanged;

    void RaiseTimerText()
    {
        Raise(nameof(StateKind), nameof(Phase), nameof(IsBreak), nameof(CompletedSessions), nameof(OpenTaskCount), nameof(CanStartFocus),
            nameof(Remaining), nameof(Title), nameof(Time), nameof(IsCounting), nameof(Hint), nameof(PrimaryTitle), nameof(ShowsPrimary),
            nameof(ShowsPause), nameof(ShowsResume), nameof(ShowsSkip), nameof(ShowsStop), nameof(ShowsSettingsNote), nameof(TrayStatus));
        TimerChanged?.Invoke();
    }

    public void SettingsChanged()
    {
        sounds.SaveSettings();
        RaiseTimerText();
    }

    // MARK: Checklist

    public void AddTask(string title)
    {
        title = title.Trim();
        if (title.Length == 0) return;
        EditTasks(tasks => tasks.Add(new FocusTask { Title = title }));
    }

    public void Toggle(TaskRow row) => EditTasks(tasks =>
    {
        var index = tasks.FindIndex(t => t.Id == row.Id);
        if (index >= 0) tasks[index] = tasks[index] with { IsDone = !tasks[index].IsDone };
    });

    public void Remove(TaskRow row) => EditTasks(tasks => tasks.RemoveAll(t => t.Id == row.Id));
    public void Move(TaskRow row, int index) => EditTasks(tasks => tasks.MoveTask(row.Id, index));
    public void MoveToTop(TaskRow row) => Move(row, 0);
    public void MoveToBottom(TaskRow row) => Move(row, int.MaxValue);

    /// <summary>Every edit is made to the file, under its lock, so edits from <c>seseragi todo</c> aren't lost.</summary>
    void EditTasks(Action<List<FocusTask>> change)
    {
        try
        {
            ReplaceTasks(taskStore.Update(tasks =>
            {
                change(tasks);
                return tasks;
            }));
        }
        catch (Exception error)
        {
            sounds.ErrorMessage = $"Couldn't save the checklist. {error.Message}";
        }
    }

    void ScheduleReload()
    {
        // Several events arrive per save; read once they've settled.
        reloadTimer?.Stop();
        reloadTimer = new DispatcherTimer(TimeSpan.FromMilliseconds(120), DispatcherPriority.Normal, (_, _) =>
        {
            reloadTimer?.Stop();
            try { ReplaceTasks(taskStore.Load()); }
            catch (Exception) { } // Mid-write; the next event brings the finished file.
        }, dispatcher);
        reloadTimer.Start();
    }

    /// <summary>Updates rows in place where it can, so a reload doesn't flicker the list.</summary>
    void ReplaceTasks(List<FocusTask> tasks)
    {
        if (tasks.Select(t => t.Id).SequenceEqual(Tasks.Select(r => r.Id)))
        {
            for (var i = 0; i < tasks.Count; i++)
            {
                if (Tasks[i].Task != tasks[i]) Tasks[i].Update(tasks[i]);
            }
            RaiseTimerText();
            return;
        }
        Tasks.Clear();
        foreach (var task in tasks) Tasks.Add(new TaskRow(task));
    }

    List<FocusTask> LoadTasks()
    {
        try { return taskStore.Load(); } catch (Exception) { return []; }
    }

    // MARK: Timer

    /// <summary>Starts focus with what's left on the list. Ticked-off items go now: they belonged to earlier sessions.</summary>
    public void StartFocus()
    {
        if (!CanStartFocus) return;
        EditTasks(tasks => tasks.RemoveAll(t => t.IsDone));
        CancelLock();
        Pomodoro.StartFocus(DateTimeOffset.Now, Settings);
        SavePomodoro();
        sounds.EndBreak(resumingPlayback: true);
        StartTicking();
    }

    public void TogglePause()
    {
        switch (Pomodoro.State.Kind)
        {
            case PomodoroStateKind.Running:
                Pomodoro.Pause(DateTimeOffset.Now);
                ticker.Stop();
                break;
            case PomodoroStateKind.Paused:
                Pomodoro.Resume(DateTimeOffset.Now);
                StartTicking();
                break;
            default:
                return;
        }
        SavePomodoro();
    }

    /// <summary>Done early: take the break now.</summary>
    public void SkipToBreak()
    {
        now = DateTimeOffset.Now;
        var events = Pomodoro.SkipToBreak(now, Settings);
        SavePomodoro();
        Handle(events);
        StartTicking();
    }

    public void Stop()
    {
        Pomodoro.Stop();
        SavePomodoro();
        CancelLock();
        ticker.Stop();
        sounds.EndBreak(resumingPlayback: false);
    }

    public void PlayChime()
    {
        var path = Path.Combine(MediaFolder, Settings.Chime + ".wav");
        if (!File.Exists(path)) return;
        try { new SoundPlayer(path).Play(); } catch (Exception) { }
    }

    // MARK: Locking

    public void LockNow()
    {
        CancelLock();
        LockWorkStation();
    }

    public void CancelLock()
    {
        lockTimer?.Stop();
        lockTimer = null;
        LockCountdown = null;
        lockWindow?.Close();
        lockWindow = null;
    }

    void StartLockCountdown()
    {
        var seconds = Settings.LockDelaySeconds;
        if (seconds <= 0) return;
        CancelLock();
        LockCountdown = seconds;
        // A floating window, because the popup is most likely closed while you work.
        lockWindow = new LockCountdownWindow(this);
        lockWindow.Show();
        lockTimer = new DispatcherTimer(TimeSpan.FromSeconds(1), DispatcherPriority.Normal, (_, _) =>
        {
            if (LockCountdown is not { } left) return;
            if (left <= 1) LockNow();
            else LockCountdown = left - 1;
        }, dispatcher);
        lockTimer.Start();
    }

    [DllImport("user32.dll", SetLastError = true)]
    static extern bool LockWorkStation();

    // MARK: Ticking

    void StartTicking()
    {
        ticker.Stop();
        if (Tick() is { } delay)
        {
            ticker.Interval = delay;
            ticker.Start();
        }
    }

    /// <summary>Catches the round up with the clock. Returns when to tick next, or null when nothing counts down.</summary>
    TimeSpan? Tick()
    {
        now = DateTimeOffset.Now;
        var events = Pomodoro.Advance(now, Settings);
        if (events.Count > 0)
        {
            SavePomodoro();
            Handle(events);
        }
        RaiseTimerText();
        if (Pomodoro.State.Kind != PomodoroStateKind.Running)
        {
            ticker.Stop();
            return null;
        }
        // Wake just after the shown second changes, so the countdown never skips or lingers on a number.
        var left = (Pomodoro.State.Until - now).TotalSeconds;
        var fraction = left - Math.Floor(left);
        var next = TimeSpan.FromSeconds((fraction < 0.01 ? 1 : fraction) + 0.01);
        ticker.Interval = next;
        return next;
    }

    void Handle(List<PomodoroEvent> events)
    {
        if (events.Count == 0) return;
        var latest = events[^1];
        Pane = Pane.Focus;
        if (Settings.PausesSoundDuringBreaks && events.Any(e => e.StartsBreak)) sounds.PauseForBreak();
        if (now - latest.Date >= LiveWindow) return;
        PlayChime();
        if (latest.StartsBreak) StartLockCountdown();
        else CancelLock();
    }

    void SavePomodoro()
    {
        sounds.SaveSettings();
        RaiseTimerText();
    }

    static IReadOnlyList<string> LoadChimes()
    {
        try
        {
            var names = Directory.GetFiles(MediaFolder, "*.wav").Select(Path.GetFileNameWithoutExtension).OfType<string>()
                .Where(name => !name.StartsWith("Alarm", StringComparison.OrdinalIgnoreCase) && !name.StartsWith("Ring", StringComparison.OrdinalIgnoreCase))
                .Order(StringComparer.OrdinalIgnoreCase).ToList();
            return names.Count > 0 ? names : ["Windows Notify Calendar"];
        }
        catch (IOException)
        {
            return ["Windows Notify Calendar"];
        }
    }

    public void Dispose()
    {
        watcher?.Dispose();
        ticker.Stop();
        CancelLock();
    }
}
