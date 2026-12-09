import Foundation

/// One line on the focus checklist.
public struct FocusTask: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var isDone: Bool

    public init(id: UUID = UUID(), title: String, isDone: Bool = false) {
        self.id = id
        self.title = title
        self.isDone = isDone
    }
}

extension Array where Element == FocusTask {
    /// Moves an item to `index` (clamped to the list), the others shifting to make room.
    public mutating func moveTask(id: UUID, to index: Int) {
        guard let from = firstIndex(where: { $0.id == id }) else { return }
        let task = remove(at: from)
        insert(task, at: Swift.min(Swift.max(index, 0), count))
    }
}

/// The focus checklist on disk, shared by the app and `soundfocus todo`. Every change is a
/// read-modify-write under a lock, so neither one overwrites the other's edits.
public struct FocusTaskStore: Sendable {
    /// Posted (between processes) after `soundfocus todo` changes the list, so the app reloads it.
    public static let didChangeNotification = Notification.Name("app.soundfocus.focusTasksChanged")

    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// `focus-tasks.json` next to the sound library.
    public static func standard() throws -> FocusTaskStore {
        FocusTaskStore(url: try SoundStore.standard().root.appending(path: "focus-tasks.json"))
    }

    public var exists: Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    /// The list as it is on disk; empty when there's no file yet.
    public func load() throws -> [FocusTask] {
        guard exists else { return [] }
        return try JSONDecoder().decode([FocusTask].self, from: Data(contentsOf: url))
    }

    /// Applies `change` to the latest list on disk and saves the result.
    @discardableResult
    public func update<Result>(_ change: (inout [FocusTask]) throws -> Result) throws -> Result {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // The data file is replaced on every save, so the lock lives in a file of its own.
        let lockPath = url.appendingPathExtension("lock").path(percentEncoded: false)
        let descriptor = open(lockPath, O_CREAT | O_RDWR, 0o644)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: lockPath]) }
        defer { close(descriptor) } // Closing releases the lock.
        flock(descriptor, LOCK_EX)

        var tasks = try load()
        let result = try change(&tasks)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(tasks).write(to: url, options: .atomic)
        return result
    }
}
