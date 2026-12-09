using System.Text.Json;

namespace Seseragi.Core;

/// <summary>On-disk layout: <c>library.json</c>, the cached audio in <c>Sounds\</c>, helper programs in <c>Tools\</c>.</summary>
public sealed class SoundStore
{
    public string Root { get; }

    public SoundStore(string root)
    {
        Root = root;
    }

    /// <summary><c>%APPDATA%\Seseragi</c>, or <c>%SESERAGI_DATA_DIR%</c> when set.</summary>
    public static SoundStore Standard()
    {
        var overridden = Environment.GetEnvironmentVariable("SESERAGI_DATA_DIR");
        if (!string.IsNullOrEmpty(overridden)) return new SoundStore(overridden);
        var appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        if (string.IsNullOrEmpty(appData))
        {
            // Not Windows (the tests, or a Linux shell): the XDG equivalent.
            appData = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".config");
        }
        return new SoundStore(Path.Combine(appData, "Seseragi"));
    }

    public string SoundsDirectory => Path.Combine(Root, "Sounds");
    public string ToolsDirectory => Path.Combine(Root, "Tools");
    public string LibraryPath => Path.Combine(Root, "library.json");
    public string LockPath => Path.Combine(Root, ".lock");

    /// <summary>False only before the very first save, which makes it the reliable "first run" signal.</summary>
    public bool HasLibrary => File.Exists(LibraryPath);

    public void Prepare()
    {
        Directory.CreateDirectory(SoundsDirectory);
        Directory.CreateDirectory(ToolsDirectory);
    }

    public List<Sound> Load()
    {
        if (!File.Exists(LibraryPath)) return [];
        var text = File.ReadAllText(LibraryPath);
        try
        {
            return JsonSerializer.Deserialize<List<Sound>>(text, Json.Options) ?? [];
        }
        catch (JsonException)
        {
            // Keep the unreadable file around instead of overwriting it on the next save.
            var stamp = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            File.Move(LibraryPath, Path.Combine(Root, $"library-unreadable-{stamp}.json"), overwrite: true);
            throw;
        }
    }

    public void Save(IEnumerable<Sound> sounds) =>
        Json.WriteAtomically(LibraryPath, JsonSerializer.Serialize(sounds, Json.Options));

    public string FilePath(Sound sound) => Path.Combine(SoundsDirectory, sound.FileName);

    public void Delete(Sound sound) => TryDelete(FilePath(sound));

    /// <summary>Removes whatever a failed or cancelled import left behind. Every import names its files <c>&lt;id&gt;…</c>.</summary>
    public void DiscardFiles(Guid id)
    {
        var prefix = id.ToString();
        foreach (var file in CachedFiles())
        {
            if (Path.GetFileName(file).StartsWith(prefix, StringComparison.OrdinalIgnoreCase)) TryDelete(file);
        }
    }

    /// <summary>Deletes cached files no library entry points at (leftovers from a crash mid-download).</summary>
    public void RemoveOrphans(IEnumerable<Sound> keeping)
    {
        var referenced = new HashSet<string>(keeping.Select(s => s.FileName), StringComparer.OrdinalIgnoreCase);
        foreach (var file in CachedFiles())
        {
            if (!referenced.Contains(Path.GetFileName(file))) TryDelete(file);
        }
    }

    public long CacheSize() => CachedFiles().Sum(file =>
    {
        try { return new FileInfo(file).Length; } catch (IOException) { return 0L; }
    });

    IEnumerable<string> CachedFiles()
    {
        if (!Directory.Exists(SoundsDirectory)) return [];
        return Directory.EnumerateFiles(SoundsDirectory)
            .Where(file => !Path.GetFileName(file).StartsWith('.'))
            .ToList();
    }

    static void TryDelete(string path)
    {
        try { File.Delete(path); } catch (IOException) { } catch (UnauthorizedAccessException) { }
    }
}
