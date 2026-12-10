using System.Collections.ObjectModel;
using System.Diagnostics;
using System.IO;
using System.Windows.Threading;
using Microsoft.Win32;
using Seseragi.Audio;
using Seseragi.Core;

namespace Seseragi;

/// <summary>A row in the library.</summary>
public sealed class SoundRow(Sound sound) : Observable
{
    bool isCurrent, isPlaying, isRenaming;

    public Sound Sound { get; private set; } = sound;
    public Guid Id => Sound.Id;
    public string Title => Sound.Title;
    public string Detail => $"{Sound.FormattedDuration} · {Sound.SourceLabel}";
    public bool HasSource => Sound.SourceUrl is not null;
    public bool HasRecipe => Sound.Recipe is not null;

    /// <summary>Segoe Fluent Icons glyph for where the sound came from, or the speaker while it plays.</summary>
    public string Glyph => IsPlaying ? "" : Sound.Origin switch
    {
        SoundOrigin.File => "",
        SoundOrigin.Generated when Sound.Recipe is not null => "\uE790",
        SoundOrigin.Generated => "",
        SoundOrigin.Link => "",
        _ => "",
    };

    public bool IsCurrent { get => isCurrent; set => Set(ref isCurrent, value); }
    public bool IsPlaying { get => isPlaying; set { if (Set(ref isPlaying, value)) Raise(nameof(Glyph)); } }
    public bool IsRenaming { get => isRenaming; set => Set(ref isRenaming, value); }

    public void Update(Sound updated)
    {
        Sound = updated;
        Raise(nameof(Title), nameof(Detail), nameof(Sound));
    }
}

/// <summary>An import in progress: a row with a progress bar and a cancel button.</summary>
public sealed class ImportJob(Guid id, string title, string step) : Observable
{
    string title = title, detail = step;
    double progress;
    bool hasProgress, isConverting;

    public Guid Id { get; } = id;
    public CancellationTokenSource Cancellation { get; } = new();
    public string Title { get => title; set => Set(ref title, value); }
    public string Detail { get => detail; set => Set(ref detail, value); }
    public double Progress { get => progress; set => Set(ref progress, value); }
    public bool HasProgress { get => hasProgress; set => Set(ref hasProgress, value); }
    public bool IsConverting { get => isConverting; set => Set(ref isConverting, value); }
    internal DateTime LastRedraw;
}

public enum CookieProblem
{
    None, Unreadable,
}

/// <summary>The sound library, playback and imports. Lives on the UI thread.</summary>
public sealed class AppModel : Observable
{
    readonly Dispatcher dispatcher;
    readonly SoundStore store;
    readonly ExternalTools tools;
    readonly MediaFoundationProbe probe = new();
    readonly string settingsPath;
    readonly AppSettings settings;
    readonly List<Sound> sounds = [];
    DispatcherTimer? sleepTimer;
    Guid? currentId;
    string? errorMessage;
    string linkText = "";
    bool isInstallingYtDlp;
    DateTimeOffset? sleepDeadline;
    long cacheSize;
    CookieProblem cookieProblem;
    string cookieProblemDetail = "";

    public LoopPlayer Player { get; }
    public ObservableCollection<SoundRow> Rows { get; } = [];
    public ObservableCollection<ImportJob> Jobs { get; } = [];
    public ObservableCollection<Uri> LinksWaitingForYtDlp { get; } = [];
    /// <summary>Video links YouTube refused without a signed-in session, waiting for the user to pick one.</summary>
    public ObservableCollection<Uri> LinksNeedingSignIn { get; } = [];
    public IReadOnlyList<CookieBrowser> InstalledCookieBrowsers { get; } = CookieBrowsers.Installed();
    public string SoundsDirectory => store.SoundsDirectory;
    public string DataDirectory => store.Root;
    internal AppSettings Settings => settings;

    public AppModel(Dispatcher dispatcher, SoundStore store)
    {
        this.dispatcher = dispatcher;
        this.store = store;
        settingsPath = Path.Combine(store.Root, "settings.json");
        settings = AppSettings.Load(settingsPath);
        tools = new ExternalTools(store.ToolsDirectory);
        Player = new LoopPlayer(dispatcher) { Volume = (float)settings.Volume };
        Player.StateChanged += () =>
        {
            RefreshRowStates();
            Raise(nameof(IsPlaying), nameof(Status), nameof(PlayGlyph));
        };
        Player.OutputFailed += error => Show(error, "Playback stopped: the sound output keeps failing");
        Jobs.CollectionChanged += (_, _) => Raise(nameof(IsEmpty), nameof(IsImporting));
        Rows.CollectionChanged += (_, _) => Raise(nameof(IsEmpty), nameof(HasSounds), nameof(Status));
        LoadLibrary();
    }

    // MARK: Bindable state

    public Sound? CurrentSound => currentId is { } id ? sounds.FirstOrDefault(s => s.Id == id) : null;
    public bool IsPlaying => Player.State == PlayerState.Playing;
    public bool IsImporting => Jobs.Count > 0;
    public bool IsEmpty => Rows.Count == 0 && Jobs.Count == 0;
    public bool HasSounds => Rows.Count > 0;
    public string PlayGlyph => IsPlaying ? "" : "";
    public string NowPlayingTitle => CurrentSound?.Title ?? "Nothing playing";
    public CookieSource? CookieSource => settings.CookieSource;
    public CookieProblem CookieProblem { get => cookieProblem; private set => Set(ref cookieProblem, value); }
    public string CookieProblemDetail => cookieProblemDetail;
    public bool IsInstallingYtDlp { get => isInstallingYtDlp; private set => Set(ref isInstallingYtDlp, value); }
    public string? ErrorMessage { get => errorMessage; set => Set(ref errorMessage, value); }
    public string LinkText { get => linkText; set => Set(ref linkText, value); }
    public string CacheSizeText => FormatBytes(cacheSize);

    public DateTimeOffset? SleepDeadline
    {
        get => sleepDeadline;
        private set { if (Set(ref sleepDeadline, value)) Raise(nameof(Status), nameof(SleepGlyph)); }
    }

    public string SleepGlyph => SleepDeadline is null ? "" : "";

    public double Volume
    {
        get => settings.Volume;
        set
        {
            settings.Volume = Math.Clamp(value, 0, 1);
            Player.Volume = (float)settings.Volume;
            Raise();
            SaveSettings();
        }
    }

    /// <summary>Under the title: the sleep timer, or what the player is doing.</summary>
    public string Status
    {
        get
        {
            if (SleepDeadline is { } deadline)
            {
                var left = deadline - DateTimeOffset.Now;
                if (left < TimeSpan.Zero) left = TimeSpan.Zero;
                return $"Stops in {(int)left.TotalMinutes}:{left.Seconds:00}";
            }
            return Player.State switch
            {
                PlayerState.Playing => "Looping",
                PlayerState.Paused => "Paused",
                _ when Rows.Count == 0 => "Add a sound below",
                _ => CurrentSound is null ? "Pick a sound to loop" : "Ready",
            };
        }
    }

    /// <summary>The sleep timer's countdown moves once a second; the popup asks for a redraw.</summary>
    public void RefreshStatus() => Raise(nameof(Status));

    // MARK: Playback

    /// <summary>Clicking a row: toggles the current sound, or switches to another one.</summary>
    public void Select(SoundRow row)
    {
        if (row.Id == currentId && Player.State != PlayerState.Idle) TogglePlayback();
        else Play(row.Sound);
    }

    public void Play(Sound sound, double position = 0)
    {
        settings.BreakPause = null; // Your choice now; the end of the break leaves it alone.
        SetCurrent(sound.Id);
        _ = Run(() => Player.PlayAsync(store.FilePath(sound), position), $"Couldn't play “{sound.Title}”");
    }

    public void TogglePlayback()
    {
        settings.BreakPause = null;
        SaveSettings();
        switch (Player.State)
        {
            case PlayerState.Playing: _ = Player.PauseAsync(); break;
            case PlayerState.Paused: _ = Run(Player.ResumeAsync, "Couldn't resume"); break;
            default:
                if ((CurrentSound ?? sounds.FirstOrDefault()) is { } sound) Play(sound);
                break;
        }
    }

    /// <summary>
    /// Pomodoro breaks pause the loop. Only a sound the break interrupted comes back afterwards,
    /// from where it stopped. Playing, pausing or removing it by hand during the break cancels that.
    /// </summary>
    public void PauseForBreak()
    {
        if (!IsPlaying || currentId is not { } id) return;
        settings.BreakPause = new BreakPause(id, Player.Position ?? 0);
        SaveSettings();
        _ = Player.PauseAsync();
    }

    public void EndBreak(bool resumingPlayback)
    {
        if (settings.BreakPause is not { } pause) return;
        settings.BreakPause = null;
        SaveSettings();
        if (!resumingPlayback) return;
        switch (Player.State)
        {
            case PlayerState.Paused:
                TogglePlayback();
                break;
            case PlayerState.Idle:
                // Seseragi was quit during the break: start the sound again where it was.
                if (sounds.FirstOrDefault(s => s.Id == pause.SoundId) is { } sound) Play(sound, pause.Position);
                break;
        }
    }

    public void SetSleepTimer(int? minutes)
    {
        sleepTimer?.Stop();
        sleepTimer = null;
        if (minutes is not { } value)
        {
            SleepDeadline = null;
            return;
        }
        SleepDeadline = DateTimeOffset.Now.AddMinutes(value);
        sleepTimer = new DispatcherTimer(TimeSpan.FromMinutes(value), DispatcherPriority.Normal, (_, _) =>
        {
            sleepTimer?.Stop();
            sleepTimer = null;
            SleepDeadline = null;
            settings.BreakPause = null;
            _ = Player.StopAsync(fadeSeconds: 8);
        }, dispatcher);
        sleepTimer.Start();
    }

    // MARK: Adding sounds

    public void SubmitLink()
    {
        if (string.IsNullOrWhiteSpace(LinkText)) return;
        if (LinkKind.Parse(LinkText) is not { } link)
        {
            ErrorMessage = "That doesn't look like a link. Paste a YouTube, SoundCloud or direct audio URL.";
            return;
        }
        LinkText = "";
        Add(link);
    }

    public void Add(LinkKind link)
    {
        var url = link.Url;
        if (link.IsDirectAudio)
        {
            StartImport(Path.GetFileName(url.AbsolutePath), SoundOrigin.Link, url,
                (importer, id, update, token) => importer.ImportAudioLinkAsync(url, id, update, token));
            return;
        }
        if (tools.YtDlp() is not { } ytdlp)
        {
            if (!LinksWaitingForYtDlp.Contains(url)) LinksWaitingForYtDlp.Add(url);
            return;
        }
        var cookies = settings.CookieSource;
        StartImport(LinkKind.ShortDescription(url), SoundOrigin.Video, url,
            (importer, id, update, token) => importer.ImportVideoLinkAsync(url, id, ytdlp, cookies, update, token));
    }

    public void AddDropped(IEnumerable<string> files, IEnumerable<string> links)
    {
        AddFiles(files);
        foreach (var text in links)
        {
            if (LinkKind.Parse(text) is { } link) Add(link);
        }
    }

    public const string AudioFileFilter =
        "Audio and video|*.mp3;*.m4a;*.aac;*.wav;*.wave;*.aif;*.aiff;*.flac;*.ogg;*.oga;*.opus;*.wma;*.mp4;*.m4v;*.mov;*.mkv;*.webm;*.avi;*.wmv|All files|*.*";

    public void AddFiles(IEnumerable<string> paths)
    {
        foreach (var path in paths)
        {
            if (!File.Exists(path)) continue;
            StartImport(Path.GetFileNameWithoutExtension(path), SoundOrigin.File, null,
                (importer, id, update, token) => importer.ImportFileAsync(path, id, update, token));
        }
    }

    public void AddNoise(NoiseColor color) =>
        StartImport(color.Title(), SoundOrigin.Generated, null, (importer, id, _, _) => importer.GenerateNoiseAsync(color, id));

    /// <summary>Renders a Sound Studio mix into the library, with an import row while it works.</summary>
    public void AddSoundscape(Soundscape scape, string title) =>
        StartImport(title, SoundOrigin.Generated, null,
            (importer, id, _, token) => importer.GenerateSoundscapeAsync(scape, title, id, token), recipe: scape);

    public void CancelImport(ImportJob job) => job.Cancellation.Cancel();

    public async void InstallYtDlp()
    {
        if (IsInstallingYtDlp) return;
        IsInstallingYtDlp = true;
        try
        {
            if (tools.YtDlp() is null) await tools.InstallYtDlpAsync();
            var waiting = LinksWaitingForYtDlp.ToList();
            LinksWaitingForYtDlp.Clear();
            foreach (var url in waiting) Add(new LinkKind(url, false));
        }
        catch (Exception error)
        {
            Show(error, "Couldn't install yt-dlp");
        }
        finally
        {
            IsInstallingYtDlp = false;
        }
    }

    public void DismissYtDlpPrompt() => LinksWaitingForYtDlp.Clear();

    // MARK: YouTube sign-in

    string CookiesFilePath => Path.Combine(store.Root, "cookies.txt");

    public void UseCookies(CookieSource? source)
    {
        settings.CookieSource = source;
        SaveSettings();
        Raise(nameof(CookieSource));
        if (source?.File is null)
        {
            try { File.Delete(CookiesFilePath); } catch (IOException) { } // Don't keep a copy of the login around.
        }
    }

    public void RetrySignIn(CookieSource source)
    {
        UseCookies(source);
        CookieProblem = CookieProblem.None;
        var links = LinksNeedingSignIn.ToList();
        LinksNeedingSignIn.Clear();
        foreach (var url in links) Add(new LinkKind(url, false));
    }

    public void DismissSignInPrompt()
    {
        LinksNeedingSignIn.Clear();
        CookieProblem = CookieProblem.None;
    }

    /// <summary>
    /// For browsers yt-dlp can't read: a cookies.txt exported with a browser extension. It's copied into
    /// the app's folder, so the export itself can be deleted.
    /// </summary>
    public void UseCookiesFile(string picked, bool retrying)
    {
        try
        {
            File.Copy(picked, CookiesFilePath, overwrite: true);
        }
        catch (Exception error)
        {
            Show(error, "Couldn't use that cookies file");
            return;
        }
        var source = CookieSource.FromFile(CookiesFilePath);
        if (retrying) RetrySignIn(source);
        else UseCookies(source);
    }

    void NeedsSignIn(Uri url)
    {
        if (!LinksNeedingSignIn.Contains(url)) LinksNeedingSignIn.Add(url);
    }

    // MARK: Library

    public void BeginRename(SoundRow row)
    {
        foreach (var other in Rows) other.IsRenaming = other == row;
    }

    public void Rename(SoundRow row, string title)
    {
        row.IsRenaming = false;
        title = title.Trim();
        var index = sounds.FindIndex(s => s.Id == row.Id);
        if (title.Length == 0 || index < 0) return;
        sounds[index] = sounds[index] with { Title = title };
        row.Update(sounds[index]);
        Persist();
        Raise(nameof(NowPlayingTitle));
    }

    public void Remove(SoundRow row)
    {
        var sound = row.Sound;
        if (sound.Id == currentId)
        {
            SetCurrent(null);
            _ = Player.StopAsync();
        }
        if (settings.BreakPause?.SoundId == sound.Id) settings.BreakPause = null;
        Player.Forget(store.FilePath(sound));
        sounds.RemoveAll(s => s.Id == sound.Id);
        Rows.Remove(row);
        store.Delete(sound);
        Persist();
        RefreshCacheSize();
    }

    public void ShowInExplorer(SoundRow row) =>
        Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{store.FilePath(row.Sound)}\"") { UseShellExecute = true });

    public void OpenSource(SoundRow row)
    {
        if (row.Sound.SourceUrl is { } url) Open(url.AbsoluteUri);
    }

    public void RevealCache() => Open(store.SoundsDirectory);

    public static void Open(string target) => Process.Start(new ProcessStartInfo(target) { UseShellExecute = true });

    // MARK: Start with Windows

    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";

    public bool LaunchesAtLogin
    {
        get
        {
            using var key = Registry.CurrentUser.OpenSubKey(RunKey);
            return key?.GetValue("Seseragi") is string;
        }
        set
        {
            try
            {
                using var key = Registry.CurrentUser.CreateSubKey(RunKey);
                if (value) key.SetValue("Seseragi", $"\"{Environment.ProcessPath}\"");
                else key.DeleteValue("Seseragi", throwOnMissingValue: false);
            }
            catch (Exception error)
            {
                Show(error, "Couldn't change the startup setting");
            }
            Raise();
        }
    }

    // MARK: Private

    delegate Task<ImportedAudio> ImportWork(Importer importer, Guid id, Action<ImportUpdate> onUpdate, CancellationToken token);

    void StartImport(string title, SoundOrigin origin, Uri? source, ImportWork work, Soundscape? recipe = null)
    {
        var firstStep = origin switch
        {
            SoundOrigin.Video => "Looking up video…",
            SoundOrigin.Link => "Connecting…",
            SoundOrigin.File => "Importing…",
            _ => "Generating…",
        };
        var job = new ImportJob(Guid.NewGuid(), title, firstStep);
        Jobs.Insert(0, job);
        var importer = new Importer(store, tools, probe);
        _ = Task.Run(async () =>
        {
            try
            {
                var result = await work(importer, job.Id, update => dispatcher.BeginInvoke(() => Apply(update, job)), job.Cancellation.Token);
                await dispatcher.InvokeAsync(() =>
                {
                    var sound = new Sound
                    {
                        Id = Guid.NewGuid(), Title = result.Title, FileName = result.FileName,
                        Origin = origin, SourceUrl = source, Duration = result.Duration, Recipe = recipe,
                    };
                    sounds.Insert(0, sound);
                    Rows.Insert(0, new SoundRow(sound));
                    Persist();
                });
            }
            catch (Exception error)
            {
                store.DiscardFiles(job.Id);
                await dispatcher.InvokeAsync(() => Failed(job, source, error));
            }
            await dispatcher.InvokeAsync(() =>
            {
                Jobs.Remove(job);
                RefreshCacheSize();
            });
        });
    }

    void Failed(ImportJob job, Uri? source, Exception error)
    {
        if (job.Cancellation.IsCancellationRequested || error is OperationCanceledException) return; // Cancelled: nothing to report.
        if (source is not null && error is SeseragiException { Kind: SeseragiErrorKind.SignInRequired })
        {
            NeedsSignIn(source);
        }
        else if (source is not null && error is SeseragiException { Kind: SeseragiErrorKind.CookiesUnreadable } cookies)
        {
            // Keep the link in the sign-in prompt, where the user can fix this and retry.
            cookieProblemDetail = cookies.Detail;
            CookieProblem = CookieProblem.Unreadable;
            Raise(nameof(CookieProblemDetail));
            NeedsSignIn(source);
        }
        else
        {
            Show(error, $"Couldn't add “{job.Title}”");
        }
    }

    void Apply(ImportUpdate update, ImportJob job)
    {
        switch (update)
        {
            case ImportUpdate.Title title:
                job.Title = title.Value;
                break;
            case ImportUpdate.Downloading downloading:
                // Updates hop over separately; a late one mustn't drag a conversion back to "downloading".
                if (job.IsConverting) return;
                // yt-dlp reports many times a second; redrawing ~8 times a second is plenty.
                var now = DateTime.UtcNow;
                if (downloading.Received < downloading.Total && now - job.LastRedraw < TimeSpan.FromMilliseconds(120)) return;
                job.LastRedraw = now;
                job.HasProgress = true;
                job.Progress = (double)downloading.Received / downloading.Total;
                job.Detail = ProgressDetail(downloading.Received, downloading.Total, downloading.SecondsLeft);
                break;
            case ImportUpdate.Converting:
                job.IsConverting = true;
                job.HasProgress = false;
                job.Detail = "Converting audio…";
                break;
        }
    }

    /// <summary>"45% of 106 MB · 2 min left"</summary>
    internal static string ProgressDetail(long received, long total, int? secondsLeft)
    {
        var percent = (int)((double)received / total * 100);
        var text = $"{percent}% of {FormatBytes(total)}";
        if (secondsLeft is > 0 && received < total)
        {
            var s = secondsLeft.Value;
            text += " · " + (s < 60 ? $"{s} s left" : s < 3600 ? $"{s / 60} min left" : $"{s / 3600} h {s % 3600 / 60} min left");
        }
        return text;
    }

    internal static string FormatBytes(long bytes) => bytes switch
    {
        < 1000 => $"{bytes} bytes",
        < 1000 * 1000 => $"{bytes / 1000.0:0} KB",
        < 1000L * 1000 * 1000 => $"{bytes / 1e6:0.#} MB",
        _ => $"{bytes / 1e9:0.##} GB",
    };

    void LoadLibrary()
    {
        var isFirstRun = !store.HasLibrary;
        try
        {
            store.Prepare();
            sounds.AddRange(store.Load());
            store.RemoveOrphans(sounds);
        }
        catch (Exception error)
        {
            Show(error, "Couldn't read your sound library");
        }
        foreach (var sound in sounds) Rows.Add(new SoundRow(sound));

        if (settings.LastSound is { } id && sounds.FirstOrDefault(s => s.Id == id) is { } last)
        {
            SetCurrent(id);
            Player.Preload(store.FilePath(last));
        }
        if (isFirstRun) SeedBuiltInNoise();
        RefreshCacheSize();
    }

    /// <summary>First run only: one at a time, so the list reliably reads brown, pink, white.</summary>
    async void SeedBuiltInNoise()
    {
        Persist(); // Creates library.json right away: this marks the first run as done.
        var importer = new Importer(store, tools, probe);
        foreach (var color in Enum.GetValues<NoiseColor>())
        {
            var id = Guid.NewGuid();
            try
            {
                var noise = await Task.Run(() => importer.GenerateNoiseAsync(color, id));
                var sound = new Sound { Id = id, Title = noise.Title, FileName = noise.FileName, Origin = SoundOrigin.Generated, Duration = noise.Duration };
                sounds.Add(sound);
                Rows.Add(new SoundRow(sound));
            }
            catch (Exception)
            {
                store.DiscardFiles(id);
            }
        }
        Persist();
        RefreshCacheSize();
    }

    void SetCurrent(Guid? id)
    {
        currentId = id;
        settings.LastSound = id;
        SaveSettings();
        RefreshRowStates();
        Raise(nameof(CurrentSound), nameof(NowPlayingTitle), nameof(Status));
    }

    void RefreshRowStates()
    {
        foreach (var row in Rows)
        {
            row.IsCurrent = row.Id == currentId;
            row.IsPlaying = row.IsCurrent && Player.State == PlayerState.Playing;
        }
    }

    void Persist()
    {
        try { store.Save(sounds); }
        catch (Exception error) { Show(error, "Couldn't save your sound library"); }
    }

    internal void SaveSettings()
    {
        try { settings.Save(settingsPath); } catch (IOException) { }
    }

    void RefreshCacheSize()
    {
        cacheSize = store.CacheSize();
        Raise(nameof(CacheSizeText));
    }

    async Task Run(Func<Task> action, string context)
    {
        try { await action(); }
        catch (Exception error) { Show(error, context); }
    }

    public void Show(Exception error, string context) => ErrorMessage = $"{context}. {error.Message}";
}
