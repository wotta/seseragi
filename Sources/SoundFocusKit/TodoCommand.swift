import Foundation

/// `soundfocus todo …`: the focus checklist from the command line, for scripts and agents.
public struct TodoCommand {
    public static let usage = """
        Usage: soundfocus todo [command] [arguments]

        Reads and edits the SoundFocus focus checklist. A running SoundFocus shows changes right away.

        Commands:
          list [--json]     Show the checklist. This is the default.
          add <text>...     Add an item for each argument.
          done <item>...    Check items off.
          undo <item>...    Uncheck items.
          remove <item>...  Delete items.

        <item> is a number from `list`, or an item's text: all of it or any part that fits only one
        item, ignoring case. Ticked-off items stay until the next focus session starts.

        Exit status: 0 on success, 1 when an item isn't found or is ambiguous, 2 on a usage error.
        """

    struct Failure: Error {
        let message: String
        let status: Int32

        static func usage(_ message: String) -> Failure {
            Failure(message: "\(message)\nRun `soundfocus todo help` for usage.", status: 2)
        }

        static func noMatch(_ message: String) -> Failure {
            Failure(message: message, status: 1)
        }
    }

    /// One row of `list --json`.
    struct ListedItem: Codable, Equatable {
        let number: Int
        let id: UUID
        let title: String
        let done: Bool
    }

    let store: FocusTaskStore
    var standardOutput: (String) -> Void = { print($0) }
    var standardError: (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
    /// Tells a running SoundFocus to reload the list.
    var notifyApp: () -> Void = {
        DistributedNotificationCenter.default().postNotificationName(
            FocusTaskStore.didChangeNotification, object: nil, userInfo: nil, deliverImmediately: true
        )
    }

    public init(store: FocusTaskStore) {
        self.store = store
    }

    /// `SoundFocus todo …`. Returns the exit status.
    public static func main(_ arguments: [String]) -> Int32 {
        do {
            return TodoCommand(store: try FocusTaskStore.standard()).run(arguments)
        } catch {
            FileHandle.standardError.write(Data("Couldn't find the SoundFocus folder: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    public func run(_ arguments: [String]) -> Int32 {
        var arguments = arguments[...]
        let command = arguments.popFirst() ?? "list"
        let rest = Array(arguments)
        do {
            switch command {
            case "list", "ls":
                let unknown = rest.filter { $0 != "--json" }
                guard unknown.isEmpty else { throw Failure.usage("Unknown option for list: \(unknown.joined(separator: " "))") }
                try list(json: rest.contains("--json"))
            case "add":
                try add(rest)
            case "done", "check":
                try mark(rest, done: true)
            case "undo", "uncheck":
                try mark(rest, done: false)
            case "remove", "rm":
                try remove(rest)
            case "help", "--help", "-h":
                standardOutput(Self.usage)
            default:
                throw Failure.usage("Unknown command “\(command)”.")
            }
            return 0
        } catch let failure as Failure {
            standardError(failure.message)
            return failure.status
        } catch {
            standardError("Couldn't update the checklist: \(error.localizedDescription)")
            return 1
        }
    }

    // MARK: Commands

    private func list(json: Bool) throws {
        let tasks = try store.load()
        if json {
            let items = tasks.enumerated().map {
                ListedItem(number: $0.offset + 1, id: $0.element.id, title: $0.element.title, done: $0.element.isDone)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            standardOutput(String(decoding: try encoder.encode(items), as: UTF8.self))
        } else if tasks.isEmpty {
            standardOutput("The checklist is empty. Add to it with: soundfocus todo add \"…\"")
        } else {
            for (index, task) in tasks.enumerated() {
                standardOutput("\(index + 1). [\(task.isDone ? "x" : " ")] \(task.title)")
            }
        }
    }

    private func add(_ titles: [String]) throws {
        let titles = titles.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !titles.isEmpty else { throw Failure.usage("add needs the text of at least one item.") }
        try store.update { $0.append(contentsOf: titles.map { FocusTask(title: $0) }) }
        notifyApp()
        titles.forEach { standardOutput("Added: \($0)") }
    }

    private func mark(_ selectors: [String], done: Bool) throws {
        guard !selectors.isEmpty else {
            throw Failure.usage("\(done ? "done" : "undo") needs an item: a number from `list`, or part of its text.")
        }
        let messages = try store.update { tasks in
            // Resolve everything first: one bad selector changes nothing.
            let ids = try selectors.map { try Self.resolve($0, in: tasks, preferring: { $0.isDone != done }).id }
            return ids.compactMap { id -> String? in
                guard let index = tasks.firstIndex(where: { $0.id == id }) else { return nil }
                let title = tasks[index].title
                if tasks[index].isDone == done {
                    return "Already \(done ? "done" : "open"): \(title)"
                }
                tasks[index].isDone = done
                return "\(done ? "Checked off" : "Unchecked"): \(title)"
            }
        }
        notifyApp()
        messages.forEach(standardOutput)
    }

    private func remove(_ selectors: [String]) throws {
        guard !selectors.isEmpty else { throw Failure.usage("remove needs an item: a number from `list`, or part of its text.") }
        let removed = try store.update { tasks in
            // Numbers refer to the list as it was, even when removing several at once.
            let doomed = try selectors.map { try Self.resolve($0, in: tasks) }
            let ids = Set(doomed.map(\.id))
            tasks.removeAll { ids.contains($0.id) }
            return doomed
        }
        notifyApp()
        var seen = Set<UUID>()
        for task in removed where seen.insert(task.id).inserted {
            standardOutput("Removed: \(task.title)")
        }
    }

    // MARK: Matching

    /// A number from `list`, the full text, or a part of it that fits one item. When text fits several,
    /// the ones the command would actually change win, so `done release` picks the open one.
    static func resolve(
        _ selector: String,
        in tasks: [FocusTask],
        preferring isRelevant: (FocusTask) -> Bool = { _ in true }
    ) throws -> FocusTask {
        let text = selector.trimmingCharacters(in: .whitespacesAndNewlines)
        if let number = Int(text) {
            guard tasks.indices.contains(number - 1) else {
                throw Failure.noMatch("There's no item \(number): the list has \(tasks.count).")
            }
            return tasks[number - 1]
        }

        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let exact = tasks.filter { $0.title.compare(text, options: options) == .orderedSame }
        var matches = exact.isEmpty ? tasks.filter { !text.isEmpty && $0.title.range(of: text, options: options) != nil } : exact
        if matches.count > 1 {
            let relevant = matches.filter(isRelevant)
            if !relevant.isEmpty { matches = relevant }
        }

        switch matches.count {
        case 0:
            throw Failure.noMatch("No item matches “\(text)”.")
        case 1:
            return matches[0]
        default:
            let candidates = matches.map { match in
                let number = (tasks.firstIndex { $0.id == match.id } ?? 0) + 1
                return "  \(number). \(match.title)"
            }
            throw Failure.noMatch(
                "“\(text)” fits \(matches.count) items. Use the number instead:\n" + candidates.joined(separator: "\n")
            )
        }
    }
}
