using System.Text.Json.Serialization;

namespace Seseragi.Core;

/// <summary>The Windows browsers yt-dlp can read cookies from. The JSON names are yt-dlp's.</summary>
public enum CookieBrowser
{
    Firefox, Chrome, Edge, Brave, Opera, Vivaldi, Chromium,
}

public static class CookieBrowsers
{
    public static string Title(this CookieBrowser browser) => browser switch
    {
        CookieBrowser.Chrome => "Google Chrome",
        CookieBrowser.Edge => "Microsoft Edge",
        _ => browser.ToString(),
    };

    public static string YtDlpName(this CookieBrowser browser) => browser.ToString().ToLowerInvariant();

    /// <summary>What can get in the way of reading this browser's cookies, if anything.</summary>
    public static string? PermissionHint(this CookieBrowser browser) => browser switch
    {
        CookieBrowser.Firefox => null,
        _ => $"Close {browser.Title()} completely first: Windows keeps its cookies locked while it runs. " +
             "Recent versions also encrypt them in a way yt-dlp may not read; Firefox or a cookies.txt always works.",
    };

    /// <summary>The browsers that have a profile on this PC, Firefox first because it always works.</summary>
    public static List<CookieBrowser> Installed()
    {
        string Local(string path) => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), path);
        string Roaming(string path) => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), path);
        var profiles = new (CookieBrowser Browser, string Folder)[]
        {
            (CookieBrowser.Firefox, Roaming(@"Mozilla\Firefox\Profiles")),
            (CookieBrowser.Chrome, Local(@"Google\Chrome\User Data")),
            (CookieBrowser.Edge, Local(@"Microsoft\Edge\User Data")),
            (CookieBrowser.Brave, Local(@"BraveSoftware\Brave-Browser\User Data")),
            (CookieBrowser.Opera, Roaming(@"Opera Software\Opera Stable")),
            (CookieBrowser.Vivaldi, Local(@"Vivaldi\User Data")),
            (CookieBrowser.Chromium, Local(@"Chromium\User Data")),
        };
        return profiles.Where(p => Directory.Exists(p.Folder)).Select(p => p.Browser).ToList();
    }
}

/// <summary>Where yt-dlp gets a signed-in session from when a site (YouTube) refuses anonymous downloads.</summary>
public sealed record CookieSource
{
    /// <summary>Set for a browser's own cookies.</summary>
    [JsonPropertyName("browser")] public CookieBrowser? Browser { get; init; }
    /// <summary>Set for a Netscape-format cookies.txt, for browsers yt-dlp can't read directly.</summary>
    [JsonPropertyName("file")] public string? File { get; init; }

    public static CookieSource FromBrowser(CookieBrowser browser) => new() { Browser = browser };
    public static CookieSource FromFile(string path) => new() { File = path };

    [JsonIgnore] public string Title => Browser?.Title() ?? "cookies.txt File";

    [JsonIgnore]
    public IReadOnlyList<string> YtDlpArguments => Browser is { } browser
        ? ["--cookies-from-browser", browser.YtDlpName()]
        : ["--cookies", File ?? ""];
}
