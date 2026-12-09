namespace Seseragi.Core;

/// <summary>What to do with a pasted link: download it straight away, or hand it to yt-dlp.</summary>
public sealed record LinkKind(Uri Url, bool IsDirectAudio)
{
    public static readonly IReadOnlySet<string> AudioExtensions = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
    {
        "mp3", "m4a", "aac", "wav", "wave", "aif", "aiff", "aifc", "caf", "flac", "ogg", "oga", "opus", "m4b", "wma",
    };

    public static LinkKind? Parse(string text)
    {
        var value = text.Trim();
        if (value.Length == 0 || value.Any(char.IsWhiteSpace)) return null;
        if (!value.Contains("://")) value = "https://" + value;
        if (!Uri.TryCreate(value, UriKind.Absolute, out var url)) return null;
        if (url.Scheme != Uri.UriSchemeHttp && url.Scheme != Uri.UriSchemeHttps) return null;
        if (!url.Host.Contains('.')) return null;
        var extension = Path.GetExtension(url.AbsolutePath).TrimStart('.');
        return new LinkKind(url, AudioExtensions.Contains(extension));
    }

    /// <summary>"youtube.com/watch?v=…": what the link is, without the scheme.</summary>
    public static string ShortDescription(Uri url) =>
        Sound.StripWww(url.Host) + Uri.UnescapeDataString(url.AbsolutePath) + Uri.UnescapeDataString(url.Query);
}
