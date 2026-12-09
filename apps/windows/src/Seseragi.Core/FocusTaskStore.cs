using System.Text.Json;
using System.Text.Json.Serialization;

namespace Seseragi.Core;

/// <summary>One line on the focus checklist.</summary>
public sealed record FocusTask
{
    [JsonPropertyName("id")] public Guid Id { get; init; } = Guid.NewGuid();
    [JsonPropertyName("title")] public string Title { get; init; } = "";
    [JsonPropertyName("isDone")] public bool IsDone { get; init; }
}

public static class FocusTaskList
{
    /// <summary>Moves an item to <paramref name="index"/> (clamped to the list), the others shifting to make room.</summary>
    public static void MoveTask(this List<FocusTask> tasks, Guid id, int index)
    {
        var from = tasks.FindIndex(t => t.Id == id);
        if (from < 0) return;
        var task = tasks[from];
        tasks.RemoveAt(from);
        tasks.Insert(Math.Clamp(index, 0, tasks.Count), task);
    }
}

/// <summary>
/// The focus checklist on disk, shared by the app and <c>seseragi todo</c>. Every change is a
/// read-modify-write under a lock, so neither one overwrites the other's edits. The app watches the
/// file, so a change from the command line shows up right away.
/// </summary>
public sealed class FocusTaskStore(string path)
{
    public string Path { get; } = path;

    /// <summary><c>focus-tasks.json</c> next to the sound library.</summary>
    public static FocusTaskStore Standard() => new(System.IO.Path.Combine(SoundStore.Standard().Root, "focus-tasks.json"));

    public bool Exists => File.Exists(Path);

    /// <summary>The list as it is on disk; empty when there's no file yet.</summary>
    public List<FocusTask> Load()
    {
        if (!Exists) return [];
        // The app may be swapping the file in right now; a moment later it's there again.
        for (var attempt = 0; ; attempt++)
        {
            try
            {
                return JsonSerializer.Deserialize<List<FocusTask>>(File.ReadAllText(Path), Json.Options) ?? [];
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException && attempt < 20)
            {
                Thread.Sleep(25);
            }
        }
    }

    /// <summary>Applies <paramref name="change"/> to the latest list on disk and saves the result.</summary>
    public T Update<T>(Func<List<FocusTask>, T> change)
    {
        Directory.CreateDirectory(System.IO.Path.GetDirectoryName(Path)!);
        // The data file is replaced on every save, so the lock lives in a file of its own.
        using var lockFile = AcquireLock(Path + ".lock");
        var tasks = Load();
        var result = change(tasks);
        Json.WriteAtomically(Path, JsonSerializer.Serialize(tasks, Json.Options));
        return result;
    }

    public void Update(Action<List<FocusTask>> change) => Update(tasks => { change(tasks); return 0; });

    static FileStream AcquireLock(string path)
    {
        var deadline = DateTime.UtcNow.AddSeconds(5);
        while (true)
        {
            try
            {
                return new FileStream(path, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None, 1, FileOptions.DeleteOnClose);
            }
            // Held by the other side: "in use", or "access denied" while its lock file is being deleted.
            catch (Exception error) when (error is IOException or UnauthorizedAccessException && DateTime.UtcNow < deadline)
            {
                Thread.Sleep(20);
            }
        }
    }
}
