using System.Text.Json.Serialization;

namespace Seseragi.Core;

public enum SoundOrigin
{
    /// <summary>Copied from a local file.</summary>
    File,
    /// <summary>Downloaded from a direct audio URL.</summary>
    Link,
    /// <summary>Extracted from a video page (YouTube, SoundCloud, …) with yt-dlp.</summary>
    Video,
    /// <summary>Rendered by Seseragi itself: white/pink/brown noise, or a Sound Studio mix (with a recipe).</summary>
    Generated,
}

/// <summary>A cached, ready-to-loop sound in the library.</summary>
public sealed record Sound
{
    [JsonPropertyName("id")] public Guid Id { get; init; }
    [JsonPropertyName("title")] public string Title { get; set; } = "";
    /// <summary>File name inside the store's Sounds folder.</summary>
    [JsonPropertyName("fileName")] public string FileName { get; init; } = "";
    [JsonPropertyName("origin")] public SoundOrigin Origin { get; init; }
    [JsonPropertyName("sourceURL")] public Uri? SourceUrl { get; init; }
    [JsonPropertyName("duration")] public double Duration { get; init; }
    [JsonPropertyName("addedAt")] public DateTimeOffset AddedAt { get; init; } = DateTimeOffset.Now;
    /// <summary>How a Sound Studio mix was made, so it can be opened there again. Null for everything else.</summary>
    [JsonPropertyName("recipe")] public Soundscape? Recipe { get; init; }

    /// <summary>"3:20", or "1:02:03" past the hour.</summary>
    public string FormattedDuration
    {
        get
        {
            var total = (int)Math.Round(Duration);
            var hours = total / 3600;
            var minutes = total % 3600 / 60;
            var seconds = total % 60;
            return hours > 0 ? $"{hours}:{minutes:00}:{seconds:00}" : $"{minutes}:{seconds:00}";
        }
    }

    public string SourceLabel => Origin switch
    {
        SoundOrigin.File => "File",
        SoundOrigin.Generated => Recipe is null ? "Built-in" : "Sound Studio",
        _ => SourceUrl is { } url ? StripWww(url.Host) : "Web",
    };

    internal static string StripWww(string host) =>
        host.StartsWith("www.", StringComparison.OrdinalIgnoreCase) ? host[4..] : host;
}

public enum SeseragiErrorKind
{
    UnsupportedFormat,
    HttpStatus,
    ToolFailed,
    NothingDownloaded,
    CannotDecode,
    /// <summary>YouTube's "Sign in to confirm you're not a bot" (or age check). Cookies from a signed-in browser fix it.</summary>
    SignInRequired,
    CookiesUnreadable,
}

public sealed class SeseragiException : Exception
{
    public SeseragiErrorKind Kind { get; }
    /// <summary>The file extension, HTTP status, or the tool's message, depending on the kind.</summary>
    public string Detail { get; }

    public SeseragiException(SeseragiErrorKind kind, string detail = "") : base(Describe(kind, detail))
    {
        Kind = kind;
        Detail = detail;
    }

    static string Describe(SeseragiErrorKind kind, string detail) => kind switch
    {
        SeseragiErrorKind.UnsupportedFormat =>
            $"{(detail.Length == 0 ? "This file type" : $"A .{detail} file")} can't be played. " +
            "Install ffmpeg (winget install Gyan.FFmpeg) so Seseragi can convert it.",
        SeseragiErrorKind.HttpStatus => $"The server answered with HTTP {detail}.",
        SeseragiErrorKind.ToolFailed => detail,
        SeseragiErrorKind.NothingDownloaded => "Nothing was downloaded. Live streams can't be cached.",
        SeseragiErrorKind.CannotDecode => "The audio couldn't be decoded.",
        SeseragiErrorKind.SignInRequired => "YouTube wants a signed-in session before it hands over this video.",
        SeseragiErrorKind.CookiesUnreadable => $"Couldn't read the browser's cookies: {detail}",
        _ => detail,
    };
}
