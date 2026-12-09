using System.Text.Json;
using Seseragi.Core;

namespace Seseragi.Core.Tests;

public class LinkKindTests
{
    [Theory]
    [InlineData("https://www.youtube.com/watch?v=abc", false)]
    [InlineData("youtube.com/watch?v=abc", false)]
    [InlineData("https://example.com/rain.MP3", true)]
    [InlineData("  https://example.com/sounds/rain.flac  ", true)]
    public void RecognisesLinks(string text, bool direct)
    {
        var link = LinkKind.Parse(text);
        Assert.NotNull(link);
        Assert.Equal(direct, link.IsDirectAudio);
    }

    [Theory]
    [InlineData("")]
    [InlineData("not a link")]
    [InlineData("ftp://example.com/a.mp3")]
    [InlineData("localhost")]
    public void RejectsNonLinks(string text) => Assert.Null(LinkKind.Parse(text));

    [Fact]
    public void ShortDescriptionDropsSchemeAndWww() =>
        Assert.Equal("youtube.com/watch?v=abc", LinkKind.ShortDescription(new Uri("https://www.youtube.com/watch?v=abc")));
}

public class YtDlpTests
{
    [Fact]
    public void ParsesEvents()
    {
        Assert.Equal(new YtDlp.Event.Title("Rain on a tin roof"), YtDlp.Event.Parse("SFTITLE Rain on a tin roof"));
        Assert.Equal(new YtDlp.Event.File(@"C:\x\a.m4a"), YtDlp.Event.Parse(@"SFFILE C:\x\a.m4a"));
        Assert.Equal(new YtDlp.Event.Progress(500, 1000, 12), YtDlp.Event.Parse("SFPROG 500 1000 12"));
        Assert.Equal(new YtDlp.Event.Progress(500, 1000, null), YtDlp.Event.Parse("SFPROG 500 1000.0 NA"));
        Assert.Equal(new YtDlp.Event.Postprocessing("ExtractAudio"), YtDlp.Event.Parse("SFPOST started ExtractAudio"));
        Assert.Null(YtDlp.Event.Parse("SFPROG 500 NA NA"));
        Assert.Null(YtDlp.Event.Parse("SFPOST finished ExtractAudio"));
        Assert.Null(YtDlp.Event.Parse("[download] 5%"));
    }

    [Fact]
    public void ClassifiesFailures()
    {
        Assert.Equal(SeseragiErrorKind.SignInRequired,
            YtDlp.Failure(["ERROR: [youtube] abc: Sign in to confirm you’re not a bot."], 1).Kind);
        Assert.Equal(SeseragiErrorKind.CookiesUnreadable,
            YtDlp.Failure(["ERROR: Could not copy Chrome cookie database. See https://…"], 1).Kind);
        var other = YtDlp.Failure(["WARNING: x", "ERROR: [youtube] abc123: Video unavailable"], 1);
        Assert.Equal(SeseragiErrorKind.ToolFailed, other.Kind);
        Assert.Equal("Video unavailable", other.Detail);
        Assert.Equal("yt-dlp stopped with exit code 3.", YtDlp.ErrorSummary([], 3));
    }

    [Fact]
    public void ArgumentsEndWithTheUrlAndCarryCookies()
    {
        var arguments = YtDlp.Arguments(new Uri("https://youtu.be/x"), "out.%(ext)s", ffmpeg: null, jsRuntime: null,
            CookieSource.FromBrowser(CookieBrowser.Firefox));
        Assert.Equal(["--", "https://youtu.be/x"], arguments[^2..]);
        var cookies = arguments.IndexOf("--cookies-from-browser");
        Assert.Equal("firefox", arguments[cookies + 1]);
        Assert.DoesNotContain("-x", arguments);
    }
}

public class LoopMathTests
{
    [Theory]
    [InlineData(5, 10, 5)]
    [InlineData(12, 10, 2)]
    [InlineData(-1, 10, 9)]
    [InlineData(3, 0, 0)]
    [InlineData(double.NaN, 10, 0)]
    public void Wraps(double time, double length, double expected) => Assert.Equal(expected, LoopMath.Wrap(time, length), 6);

    [Fact]
    public void CrossfadeDropsTheTailAndBlendsItIntoTheHead()
    {
        // Mono: the head is 0, the tail is 1. After the fade the first sample is almost all tail.
        var samples = new float[100];
        for (var i = 80; i < 100; i++) samples[i] = 1;
        var kept = LoopMath.ApplySeamCrossfade(samples, channels: 1, fadeFrames: 20);
        Assert.Equal(80, kept);
        Assert.True(samples[0] > 0.95f);
        Assert.True(samples[19] < 0.1f);
    }

    [Fact]
    public void CrossfadeNeverTakesMoreThanAQuarter()
    {
        var samples = new float[2 * 40];
        Assert.Equal(30, LoopMath.ApplySeamCrossfade(samples, channels: 2, fadeFrames: 1000));
    }

    [Fact]
    public void ShortClipsGetNoCrossfade()
    {
        Assert.Equal(0, LoopMath.CrossfadeDuration(1.5));
        Assert.Equal(1, LoopMath.CrossfadeDuration(100));
    }
}

public class NoiseGeneratorTests
{
    [Theory]
    [InlineData(NoiseColor.Brown)]
    [InlineData(NoiseColor.Pink)]
    [InlineData(NoiseColor.White)]
    public void WritesAStereoWav(NoiseColor color)
    {
        var path = Path.GetTempFileName();
        try
        {
            NoiseGenerator.Write(color, path, seed: 42);
            var bytes = File.ReadAllBytes(path);
            Assert.Equal("RIFF", System.Text.Encoding.ASCII.GetString(bytes, 0, 4));
            Assert.Equal(2, BitConverter.ToInt16(bytes, 22));
            Assert.Equal(44 + (int)(NoiseGenerator.Duration * 44_100) * 4, bytes.Length);
            Assert.Contains(bytes.Skip(44).Take(10_000), b => b != 0);
        }
        finally
        {
            File.Delete(path);
        }
    }
}

public class PomodoroTests
{
    static readonly DateTimeOffset Start = new(2026, 12, 9, 9, 0, 0, TimeSpan.Zero);
    static readonly PomodoroSettings Settings = new() { FocusMinutes = 25, ShortBreakMinutes = 5, LongBreakMinutes = 15, SessionsPerRound = 2 };

    [Fact]
    public void FocusEndsInABreakThatEndsInBreakOver()
    {
        var pomodoro = new Pomodoro();
        pomodoro.StartFocus(Start, Settings);
        Assert.Empty(pomodoro.Advance(Start.AddMinutes(24), Settings));

        var events = pomodoro.Advance(Start.AddMinutes(25), Settings);
        Assert.Equal([new PomodoroEvent(true, PomodoroPhase.ShortBreak, Start.AddMinutes(25))], events);
        Assert.Equal(PomodoroPhase.ShortBreak, pomodoro.Phase);

        events = pomodoro.Advance(Start.AddMinutes(31), Settings);
        Assert.Single(events);
        Assert.False(events[0].StartsBreak);
        Assert.Equal(PomodoroStateKind.BreakOver, pomodoro.State.Kind);
    }

    [Fact]
    public void SleepingThroughABreakCatchesUpInOneGo()
    {
        var pomodoro = new Pomodoro();
        pomodoro.StartFocus(Start, Settings);
        var events = pomodoro.Advance(Start.AddHours(3), Settings);
        Assert.Equal(2, events.Count);
        Assert.Equal(Start.AddMinutes(30), events[1].Date);
    }

    [Fact]
    public void TheLastSessionOfARoundEarnsALongBreak()
    {
        var pomodoro = new Pomodoro();
        pomodoro.StartFocus(Start, Settings);
        pomodoro.SkipToBreak(Start.AddMinutes(1), Settings);
        pomodoro.StartFocus(Start.AddMinutes(2), Settings);
        var events = pomodoro.SkipToBreak(Start.AddMinutes(3), Settings);
        Assert.Equal(PomodoroPhase.LongBreak, events.Single().BreakPhase);
        pomodoro.StartFocus(Start.AddMinutes(4), Settings);
        Assert.Equal(0, pomodoro.CompletedSessions);
    }

    [Fact]
    public void PauseFreezesTheClock()
    {
        var pomodoro = new Pomodoro();
        pomodoro.StartFocus(Start, Settings);
        pomodoro.Pause(Start.AddMinutes(10));
        Assert.Equal(15 * 60, pomodoro.Remaining(Start.AddHours(5)));
        pomodoro.Resume(Start.AddHours(5));
        Assert.Equal(Start.AddHours(5).AddMinutes(15), pomodoro.State.Until);
    }

    [Fact]
    public void SurvivesARoundTripThroughJson()
    {
        var settings = new AppSettings();
        settings.Pomodoro.StartFocus(Start, Settings);
        settings.Pomodoro.SkipToBreak(Start.AddMinutes(1), Settings);
        var json = JsonSerializer.Serialize(settings, Json.Options);
        var copy = JsonSerializer.Deserialize<AppSettings>(json, Json.Options)!;
        Assert.Equal(settings.Pomodoro.State, copy.Pomodoro.State);
        Assert.Equal(1, copy.Pomodoro.CompletedSessions);
    }
}

public class TodoCommandTests : IDisposable
{
    readonly string folder = Directory.CreateTempSubdirectory("seseragi-tests").FullName;
    readonly List<string> output = [];
    readonly List<string> errors = [];
    readonly FocusTaskStore store;

    public TodoCommandTests()
    {
        store = new FocusTaskStore(Path.Combine(folder, "focus-tasks.json"));
    }

    public void Dispose() => Directory.Delete(folder, recursive: true);

    int Run(params string[] arguments) =>
        new TodoCommand(store) { StandardOutput = output.Add, StandardError = errors.Add }.Run(arguments);

    [Fact]
    public void AddsChecksOffAndLists()
    {
        Assert.Equal(0, Run("add", "Write the release notes", "Review the PR"));
        Assert.Equal(0, Run("done", "release"));
        output.Clear();
        Assert.Equal(0, Run());
        Assert.Equal(["1. [x] Write the release notes", "2. [ ] Review the PR"], output);
    }

    [Fact]
    public void AmbiguousTextFailsAndChangesNothing()
    {
        Run("add", "Fix bug A", "Fix bug B");
        Assert.Equal(1, Run("done", "fix bug", "2"));
        Assert.Contains("fits 2 items", errors.Single());
        Assert.All(store.Load(), task => Assert.False(task.IsDone));
    }

    [Fact]
    public void DonePrefersTheOpenItem()
    {
        Run("add", "Release notes", "Release build");
        Run("done", "1");
        Assert.Equal(0, Run("done", "release"));
        Assert.All(store.Load(), task => Assert.True(task.IsDone));
    }

    [Fact]
    public void RemoveUsesNumbersFromBeforeTheRemoval()
    {
        Run("add", "a", "b", "c");
        Assert.Equal(0, Run("remove", "1", "3"));
        Assert.Equal(["b"], store.Load().Select(t => t.Title));
    }

    [Fact]
    public void ListsJson()
    {
        Run("add", "Ship it");
        output.Clear();
        Run("list", "--json");
        using var json = JsonDocument.Parse(output.Single());
        var item = json.RootElement[0];
        Assert.Equal(1, item.GetProperty("number").GetInt32());
        Assert.Equal("Ship it", item.GetProperty("title").GetString());
        Assert.False(item.GetProperty("done").GetBoolean());
    }

    [Fact]
    public void UsageErrorsExitWithTwo()
    {
        Assert.Equal(2, Run("frobnicate"));
        Assert.Equal(2, Run("add"));
        Assert.Equal(1, Run("done", "7"));
    }

    [Fact]
    public void MoveTaskClampsTheTarget()
    {
        var tasks = new List<FocusTask> { new() { Title = "a" }, new() { Title = "b" }, new() { Title = "c" } };
        tasks.MoveTask(tasks[0].Id, int.MaxValue);
        Assert.Equal(["b", "c", "a"], tasks.Select(t => t.Title));
    }
}

public class SoundStoreTests : IDisposable
{
    readonly string folder = Directory.CreateTempSubdirectory("seseragi-store").FullName;
    public void Dispose() => Directory.Delete(folder, recursive: true);

    [Fact]
    public void SavesLoadsAndCleansUp()
    {
        var store = new SoundStore(folder);
        store.Prepare();
        Assert.False(store.HasLibrary);
        var keep = new Sound { Id = Guid.NewGuid(), Title = "Rain", FileName = "keep.m4a", Origin = SoundOrigin.Video, SourceUrl = new Uri("https://www.youtube.com/watch?v=x"), Duration = 3723 };
        File.WriteAllText(Path.Combine(store.SoundsDirectory, "keep.m4a"), "x");
        File.WriteAllText(Path.Combine(store.SoundsDirectory, "orphan.wav"), "x");
        store.Save([keep]);
        store.RemoveOrphans(store.Load());

        var loaded = Assert.Single(store.Load());
        Assert.Equal(keep, loaded);
        Assert.Equal("1:02:03", loaded.FormattedDuration);
        Assert.Equal("youtube.com", loaded.SourceLabel);
        Assert.False(File.Exists(Path.Combine(store.SoundsDirectory, "orphan.wav")));
        Assert.Contains("\"origin\": \"video\"", File.ReadAllText(store.LibraryPath));
    }

    [Fact]
    public void AnUnreadableLibraryIsKeptAside()
    {
        var store = new SoundStore(folder);
        store.Prepare();
        File.WriteAllText(store.LibraryPath, "{ nope");
        Assert.ThrowsAny<JsonException>(() => store.Load());
        Assert.Single(Directory.GetFiles(folder, "library-unreadable-*.json"));
    }
}

public class RowReorderTests
{
    [Fact]
    public void DraggingDownOpensAGapBelow()
    {
        var rows = new RowReorder(From: 0, Count: 4, Pitch: 30, Translation: 65);
        Assert.Equal(2, rows.Target);
        Assert.Equal(-30, rows.OffsetOfRow(1));
        Assert.Equal(-30, rows.OffsetOfRow(2));
        Assert.Equal(0, rows.OffsetOfRow(3));
    }

    [Fact]
    public void TheTargetStaysInTheList() =>
        Assert.Equal(0, new RowReorder(From: 1, Count: 3, Pitch: 30, Translation: -500).Target);
}

public class SkillCommandTests : IDisposable
{
    readonly string folder = Directory.CreateTempSubdirectory("seseragi-skill").FullName;
    public void Dispose() => Directory.Delete(folder, recursive: true);

    [Fact]
    public void UpdateIfInstalledOnlyTouchesAnInstalledSkill()
    {
        var source = Path.Combine(folder, "SKILL.md");
        File.WriteAllText(source, "new");
        var destination = Path.Combine(folder, "claude", "skills", "seseragi");
        var command = new SkillCommand(source, destination) { StandardOutput = _ => { }, StandardError = _ => { } };

        Assert.Equal(0, command.Run(["update-if-installed"]));
        Assert.False(Directory.Exists(destination));

        Directory.CreateDirectory(destination);
        File.WriteAllText(Path.Combine(destination, "SKILL.md"), "old");
        Assert.Equal(0, command.Run(["update-if-installed"]));
        Assert.Equal("new", File.ReadAllText(Path.Combine(destination, "SKILL.md")));
    }
}
