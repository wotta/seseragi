using System.Text.Json;

namespace Seseragi.Core;

/// <summary>The sound a pomodoro break paused, and where. Saved, so quitting during a break doesn't lose it.</summary>
public sealed record BreakPause(Guid SoundId, double Position);

/// <summary>Everything the app remembers between runs besides the library and the checklist: <c>settings.json</c>.</summary>
public sealed record AppSettings
{
    public double Volume { get; set; } = 0.6;
    public Guid? LastSound { get; set; }
    public CookieSource? CookieSource { get; set; }
    public BreakPause? BreakPause { get; set; }
    public Pomodoro Pomodoro { get; set; } = new();
    public PomodoroSettings PomodoroSettings { get; set; } = new();

    public static AppSettings Load(string path)
    {
        try
        {
            return File.Exists(path) ? JsonSerializer.Deserialize<AppSettings>(File.ReadAllText(path), Json.Options) ?? new() : new();
        }
        catch (Exception error) when (error is JsonException or IOException)
        {
            return new();
        }
    }

    public void Save(string path) => Json.WriteAtomically(path, JsonSerializer.Serialize(this, Json.Options));
}
