using System.Net.Http.Headers;

namespace Seseragi.Core;

/// <summary>
/// Finds the command-line helpers Seseragi leans on (yt-dlp, ffmpeg, a JavaScript runtime for yt-dlp)
/// and can install a private copy of yt-dlp when none is around.
/// </summary>
public sealed class ExternalTools
{
    public sealed record JavaScriptRuntime(string Name, string Path);

    public static readonly Uri YtDlpDownloadUrl = OperatingSystem.IsWindows()
        ? new("https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe")
        : new("https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_linux");

    static readonly string ExecutableSuffix = OperatingSystem.IsWindows() ? ".exe" : "";

    public string ManagedDirectory { get; }
    public IReadOnlyList<string> SearchDirectories { get; }

    public ExternalTools(string managedDirectory, IReadOnlyList<string>? searchDirectories = null)
    {
        ManagedDirectory = managedDirectory;
        SearchDirectories = searchDirectories ?? DefaultSearchDirectories();
    }

    public string ManagedYtDlp => Path.Combine(ManagedDirectory, "yt-dlp" + ExecutableSuffix);

    /// <summary>Prefers a user-installed yt-dlp (kept fresh by winget, Scoop, pip…), then our own copy.</summary>
    public string? YtDlp() => Find("yt-dlp") ?? (File.Exists(ManagedYtDlp) ? ManagedYtDlp : null);

    public string? Ffmpeg() => Find("ffmpeg");

    public bool IsManaged(string path) =>
        string.Equals(Path.GetFullPath(path), Path.GetFullPath(ManagedYtDlp), StringComparison.OrdinalIgnoreCase);

    /// <summary>yt-dlp needs a JavaScript runtime for YouTube. It finds Deno by itself; Bun and Node must be passed in.</summary>
    public JavaScriptRuntime? FindJavaScriptRuntime()
    {
        foreach (var name in new[] { "deno", "bun", "node" })
        {
            if (Find(name) is { } path) return new JavaScriptRuntime(name, path);
        }
        return null;
    }

    /// <summary>A launch from Explorer or at login can carry an old PATH; give child processes every folder we search.</summary>
    public Dictionary<string, string?> Environment()
    {
        var separator = Path.PathSeparator;
        var current = (System.Environment.GetEnvironmentVariable("PATH") ?? "").Split(separator, StringSplitOptions.RemoveEmptyEntries);
        var path = SearchDirectories.Concat(current).Distinct(StringComparer.OrdinalIgnoreCase);
        return new Dictionary<string, string?> { ["PATH"] = string.Join(separator, path) };
    }

    /// <summary>Downloads the standalone yt-dlp from GitHub into the app's own Tools folder.</summary>
    public async Task<string> InstallYtDlpAsync(CancellationToken cancellationToken = default)
    {
        Directory.CreateDirectory(ManagedDirectory);
        using var client = Http.CreateClient();
        using var response = await client.GetAsync(YtDlpDownloadUrl, HttpCompletionOption.ResponseHeadersRead, cancellationToken);
        if (!response.IsSuccessStatusCode)
        {
            throw new SeseragiException(SeseragiErrorKind.HttpStatus, ((int)response.StatusCode).ToString());
        }
        var download = ManagedYtDlp + ".download";
        await using (var file = File.Create(download))
        {
            await response.Content.CopyToAsync(file, cancellationToken);
        }
        File.Move(download, ManagedYtDlp, overwrite: true);
        if (!OperatingSystem.IsWindows())
        {
            File.SetUnixFileMode(ManagedYtDlp, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
        }

        var check = await ProcessRunner.RunAsync(ManagedYtDlp, ["--version"], Environment(), cancellationToken: cancellationToken);
        if (check.Status != 0)
        {
            File.Delete(ManagedYtDlp);
            throw new SeseragiException(SeseragiErrorKind.ToolFailed, "The downloaded yt-dlp doesn't run on this PC.");
        }
        return ManagedYtDlp;
    }

    /// <summary>PATH plus the places Windows package managers put programs that a stale PATH may not have yet.</summary>
    public static List<string> DefaultSearchDirectories()
    {
        string Env(string name) => System.Environment.GetEnvironmentVariable(name) ?? "";
        var home = System.Environment.GetFolderPath(System.Environment.SpecialFolder.UserProfile);
        var local = Env("LOCALAPPDATA");
        var candidates = new List<string>();
        candidates.AddRange((Env("PATH")).Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries));
        if (OperatingSystem.IsWindows())
        {
            candidates.AddRange([
                Path.Combine(local, @"Microsoft\WinGet\Links"),
                Path.Combine(home, @"scoop\shims"),
                Path.Combine(Env("ProgramData"), @"chocolatey\bin"),
                Path.Combine(Env("ProgramFiles"), "nodejs"),
                Path.Combine(home, @".deno\bin"),
                Path.Combine(home, @".bun\bin"),
                Path.Combine(local, @"Programs\Python\Launcher"),
            ]);
            candidates.AddRange(WinGetPackageFolders(local));
        }
        else
        {
            candidates.AddRange(["/usr/local/bin", "/usr/bin", Path.Combine(home, ".local/bin"), Path.Combine(home, ".deno/bin")]);
        }
        return candidates.Where(path => path.Length > 0).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
    }

    /// <summary>winget installs some portable packages (ffmpeg builds among them) without linking them on PATH.</summary>
    static IEnumerable<string> WinGetPackageFolders(string localAppData)
    {
        var packages = Path.Combine(localAppData, @"Microsoft\WinGet\Packages");
        if (!Directory.Exists(packages)) yield break;
        foreach (var package in SafeDirectories(packages))
        {
            var name = Path.GetFileName(package);
            if (!name.Contains("FFmpeg", StringComparison.OrdinalIgnoreCase) && !name.Contains("yt-dlp", StringComparison.OrdinalIgnoreCase)) continue;
            yield return package;
            foreach (var inner in SafeDirectories(package))
            {
                yield return inner;
                yield return Path.Combine(inner, "bin");
            }
        }
    }

    static IEnumerable<string> SafeDirectories(string path)
    {
        try { return Directory.GetDirectories(path); } catch (IOException) { return []; } catch (UnauthorizedAccessException) { return []; }
    }

    internal string? Find(string name)
    {
        foreach (var directory in SearchDirectories)
        {
            var candidate = Path.Combine(directory, name + ExecutableSuffix);
            if (File.Exists(candidate)) return candidate;
        }
        return null;
    }
}

static class Http
{
    public static HttpClient CreateClient()
    {
        var client = new HttpClient { Timeout = TimeSpan.FromMinutes(30) };
        client.DefaultRequestHeaders.UserAgent.Add(new ProductInfoHeaderValue("Seseragi", "0.3"));
        return client;
    }
}
