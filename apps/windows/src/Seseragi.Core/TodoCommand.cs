using System.Globalization;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Seseragi.Core;

/// <summary><c>seseragi todo …</c>: the focus checklist from the command line, for scripts and agents.</summary>
public sealed class TodoCommand(FocusTaskStore store)
{
    public const string Usage = """
        Usage: seseragi todo [command] [arguments]

        Reads and edits the Seseragi focus checklist. A running Seseragi shows changes right away.

        Commands:
          list [--json]     Show the checklist. This is the default.
          add <text>...     Add an item for each argument.
          done <item>...    Check items off.
          undo <item>...    Uncheck items.
          remove <item>...  Delete items.

        <item> is a number from `list`, or an item's text: all of it or any part that fits only one
        item, ignoring case. Ticked-off items stay until the next focus session starts.

        Exit status: 0 on success, 1 when an item isn't found or is ambiguous, 2 on a usage error.
        """;

    internal sealed class Failure(string message, int status) : Exception(message)
    {
        public int Status { get; } = status;
        public static Failure ForUsage(string message) => new($"{message}\nRun `seseragi todo help` for usage.", 2);
        public static Failure NoMatch(string message) => new(message, 1);
    }

    /// <summary>One row of <c>list --json</c>.</summary>
    internal sealed record ListedItem(
        [property: JsonPropertyName("number")] int Number,
        [property: JsonPropertyName("id")] Guid Id,
        [property: JsonPropertyName("title")] string Title,
        [property: JsonPropertyName("done")] bool Done);

    public Action<string> StandardOutput { get; init; } = Console.Out.WriteLine;
    public Action<string> StandardError { get; init; } = Console.Error.WriteLine;

    /// <summary><c>seseragi todo …</c>. Returns the exit status.</summary>
    public static int Main(IReadOnlyList<string> arguments) => new TodoCommand(FocusTaskStore.Standard()).Run(arguments);

    public int Run(IReadOnlyList<string> arguments)
    {
        var command = arguments.Count > 0 ? arguments[0] : "list";
        var rest = arguments.Skip(1).ToList();
        try
        {
            switch (command)
            {
                case "list" or "ls":
                    var unknown = rest.Where(a => a != "--json").ToList();
                    if (unknown.Count > 0) throw Failure.ForUsage($"Unknown option for list: {string.Join(' ', unknown)}");
                    List(rest.Contains("--json"));
                    break;
                case "add": Add(rest); break;
                case "done" or "check": Mark(rest, done: true); break;
                case "undo" or "uncheck": Mark(rest, done: false); break;
                case "remove" or "rm": Remove(rest); break;
                case "help" or "--help" or "-h": StandardOutput(Usage); break;
                default: throw Failure.ForUsage($"Unknown command “{command}”.");
            }
            return 0;
        }
        catch (Failure failure)
        {
            StandardError(failure.Message);
            return failure.Status;
        }
        catch (Exception error) when (error is IOException or JsonException or UnauthorizedAccessException)
        {
            StandardError($"Couldn't update the checklist: {error.Message}");
            return 1;
        }
    }

    void List(bool json)
    {
        var tasks = store.Load();
        if (json)
        {
            var items = tasks.Select((task, index) => new ListedItem(index + 1, task.Id, task.Title, task.IsDone));
            StandardOutput(JsonSerializer.Serialize(items, Json.Options));
        }
        else if (tasks.Count == 0)
        {
            StandardOutput("The checklist is empty. Add to it with: seseragi todo add \"…\"");
        }
        else
        {
            for (var i = 0; i < tasks.Count; i++) StandardOutput($"{i + 1}. [{(tasks[i].IsDone ? "x" : " ")}] {tasks[i].Title}");
        }
    }

    void Add(List<string> titles)
    {
        titles = titles.Select(t => t.Trim()).Where(t => t.Length > 0).ToList();
        if (titles.Count == 0) throw Failure.ForUsage("add needs the text of at least one item.");
        store.Update(tasks => tasks.AddRange(titles.Select(title => new FocusTask { Title = title })));
        titles.ForEach(title => StandardOutput($"Added: {title}"));
    }

    void Mark(List<string> selectors, bool done)
    {
        if (selectors.Count == 0)
        {
            throw Failure.ForUsage($"{(done ? "done" : "undo")} needs an item: a number from `list`, or part of its text.");
        }
        var messages = store.Update(tasks =>
        {
            // Resolve everything first: one bad selector changes nothing.
            var ids = selectors.Select(s => Resolve(s, tasks, t => t.IsDone != done).Id).ToList();
            var lines = new List<string>();
            foreach (var id in ids)
            {
                var index = tasks.FindIndex(t => t.Id == id);
                if (index < 0) continue;
                var title = tasks[index].Title;
                if (tasks[index].IsDone == done)
                {
                    lines.Add($"Already {(done ? "done" : "open")}: {title}");
                    continue;
                }
                tasks[index] = tasks[index] with { IsDone = done };
                lines.Add($"{(done ? "Checked off" : "Unchecked")}: {title}");
            }
            return lines;
        });
        messages.ForEach(StandardOutput);
    }

    void Remove(List<string> selectors)
    {
        if (selectors.Count == 0) throw Failure.ForUsage("remove needs an item: a number from `list`, or part of its text.");
        var removed = store.Update(tasks =>
        {
            // Numbers refer to the list as it was, even when removing several at once.
            var doomed = selectors.Select(s => Resolve(s, tasks)).ToList();
            var ids = doomed.Select(t => t.Id).ToHashSet();
            tasks.RemoveAll(t => ids.Contains(t.Id));
            return doomed;
        });
        foreach (var task in removed.DistinctBy(t => t.Id)) StandardOutput($"Removed: {task.Title}");
    }

    static readonly CompareInfo Compare = CultureInfo.InvariantCulture.CompareInfo;
    const CompareOptions Loose = CompareOptions.IgnoreCase | CompareOptions.IgnoreNonSpace;

    /// <summary>
    /// A number from <c>list</c>, the full text, or a part of it that fits one item. When text fits several,
    /// the ones the command would actually change win, so <c>done release</c> picks the open one.
    /// </summary>
    internal static FocusTask Resolve(string selector, List<FocusTask> tasks, Func<FocusTask, bool>? isRelevant = null)
    {
        var text = selector.Trim();
        if (int.TryParse(text, NumberStyles.Integer, CultureInfo.InvariantCulture, out var number))
        {
            if (number < 1 || number > tasks.Count) throw Failure.NoMatch($"There's no item {number}: the list has {tasks.Count}.");
            return tasks[number - 1];
        }

        var exact = tasks.Where(t => Compare.Compare(t.Title, text, Loose) == 0).ToList();
        var matches = exact.Count > 0 ? exact : tasks.Where(t => text.Length > 0 && Compare.IndexOf(t.Title, text, Loose) >= 0).ToList();
        if (matches.Count > 1 && isRelevant is not null)
        {
            var relevant = matches.Where(isRelevant).ToList();
            if (relevant.Count > 0) matches = relevant;
        }

        return matches.Count switch
        {
            0 => throw Failure.NoMatch($"No item matches “{text}”."),
            1 => matches[0],
            _ => throw Failure.NoMatch(
                $"“{text}” fits {matches.Count} items. Use the number instead:\n" +
                string.Join('\n', matches.Select(m => $"  {tasks.FindIndex(t => t.Id == m.Id) + 1}. {m.Title}"))),
        };
    }
}
