using System.Globalization;
using System.Text.RegularExpressions;

namespace Seseragi.Core;

/// <summary>The yt-dlp command line we use, and the parsing of what it prints back.</summary>
public static partial class YtDlp
{
    public abstract record Event
    {
        public sealed record Title(string Value) : Event;
        public sealed record File(string Path) : Event;
        public sealed record Progress(long Received, long Total, int? SecondsLeft) : Event;
        /// <summary>A post-processor (ExtractAudio, FixupM4a, MoveFiles, …) started.</summary>
        public sealed record Postprocessing(string Name) : Event;

        internal const string TitleTag = "SFTITLE ";
        internal const string FileTag = "SFFILE ";
        internal const string ProgressTag = "SFPROG ";
        internal const string PostprocessTag = "SFPOST ";

        public static Event? Parse(string line)
        {
            if (line.StartsWith(TitleTag, StringComparison.Ordinal)) return new Title(line[TitleTag.Length..]);
            if (line.StartsWith(FileTag, StringComparison.Ordinal)) return new File(line[FileTag.Length..]);
            if (line.StartsWith(ProgressTag, StringComparison.Ordinal))
            {
                // "<received> <total or estimate> <eta>", where any field can be "NA".
                var parts = line[ProgressTag.Length..].Split(' ', StringSplitOptions.RemoveEmptyEntries);
                if (parts.Length < 2 || !TryNumber(parts[0], out var received) || !TryNumber(parts[1], out var total) || total <= 0)
                {
                    return null;
                }
                int? eta = parts.Length > 2 && TryNumber(parts[2], out var seconds) ? (int)seconds : null;
                return new Progress((long)Math.Clamp(received, 0, total), (long)total, eta);
            }
            if (line.StartsWith(PostprocessTag, StringComparison.Ordinal))
            {
                var parts = line[PostprocessTag.Length..].Split(' ', 2);
                return parts.Length == 2 && parts[0] == "started" ? new Postprocessing(parts[1]) : null;
            }
            return null;
        }

        static bool TryNumber(string text, out double value) =>
            double.TryParse(text, NumberStyles.Float, CultureInfo.InvariantCulture, out value);
    }

    public static List<string> Arguments(
        Uri url,
        string outputTemplate,
        string? ffmpeg,
        ExternalTools.JavaScriptRuntime? jsRuntime,
        CookieSource? cookies = null)
    {
        var arguments = new List<string>
        {
            "--no-playlist", "--playlist-items", "1",
            "--match-filter", "!is_live",
            "--no-mtime", "--no-simulate",
            "--newline", "--progress",
            "--progress-template",
            $"download:{Event.ProgressTag}%(progress.downloaded_bytes)s %(progress.total_bytes,progress.total_bytes_estimate)s %(progress.eta)s",
            "--progress-template",
            $"postprocess:{Event.PostprocessTag}%(progress.status)s %(progress.postprocessor)s",
            "--print", $"video:{Event.TitleTag}%(title)s",
            "--print", $"after_move:{Event.FileTag}%(filepath)s",
            "-o", outputTemplate,
        };
        if (ffmpeg is not null)
        {
            // Grab the best audio and convert it to AAC, which Windows always plays.
            arguments.AddRange(["-f", "bestaudio[ext=m4a]/bestaudio/best", "-x", "--audio-format", "m4a", "--ffmpeg-location", ffmpeg]);
        }
        else
        {
            // Without ffmpeg only formats Windows reads natively are any use.
            arguments.AddRange(["-f", "bestaudio[ext=m4a]/best[ext=mp4]"]);
        }
        if (jsRuntime is not null) arguments.AddRange(["--js-runtimes", $"{jsRuntime.Name}:{jsRuntime.Path}"]);
        if (cookies is not null) arguments.AddRange(cookies.YtDlpArguments);
        arguments.AddRange(["--", url.AbsoluteUri]);
        return arguments;
    }

    static readonly string[] CookieProblems =
    [
        "cookies database", "cookie database", "cookies.sqlite", "Netscape format", "DPAPI",
        "app-bound encryption", "Permission denied", "Operation not permitted",
    ];

    /// <summary>Failures the user can fix themselves get their own error; everything else is yt-dlp's message.</summary>
    public static SeseragiException Failure(IReadOnlyList<string> stderr, int status)
    {
        var summary = ErrorSummary(stderr, status);
        if (summary.Contains("sign in to confirm", StringComparison.OrdinalIgnoreCase))
        {
            return new SeseragiException(SeseragiErrorKind.SignInRequired);
        }
        if (CookieProblems.Any(problem => summary.Contains(problem, StringComparison.OrdinalIgnoreCase)))
        {
            return new SeseragiException(SeseragiErrorKind.CookiesUnreadable, summary);
        }
        return new SeseragiException(SeseragiErrorKind.ToolFailed, summary);
    }

    /// <summary>Turns <c>ERROR: [youtube] abc123: Video unavailable</c> into <c>Video unavailable</c>.</summary>
    public static string ErrorSummary(IReadOnlyList<string> stderr, int status)
    {
        var error = stderr.LastOrDefault(line => line.StartsWith("ERROR:", StringComparison.Ordinal));
        if (error is not null) return ExtractorPrefix().Replace(error["ERROR:".Length..].Trim(), "");
        var last = stderr.LastOrDefault(line => !string.IsNullOrWhiteSpace(line));
        return last ?? $"yt-dlp stopped with exit code {status}.";
    }

    [GeneratedRegex(@"^\[[^\]]+\]\s*[^:\s]+:\s*")]
    private static partial Regex ExtractorPrefix();
}
