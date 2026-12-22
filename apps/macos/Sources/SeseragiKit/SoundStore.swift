import Foundation

/// On-disk layout: `library.json`, the cached audio in `Sounds/`, and helper binaries in `Tools/`.
public struct SoundStore: Sendable {
    /// Posted (between processes) after `seseragi mcp` adds a sound, so the app reloads the library.
    public static let didChangeNotification = Notification.Name("app.seseragi.libraryChanged")

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// `~/Library/Application Support/Seseragi`, or `$SESERAGI_DATA_DIR` when set (the demo
    /// recorder uses that, so it never touches your own library or checklist).
    public static func standard() throws -> SoundStore {
        if let override = ProcessInfo.processInfo.environment["SESERAGI_DATA_DIR"], !override.isEmpty {
            return SoundStore(root: URL(filePath: override, directoryHint: .isDirectory))
        }
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let root = base.appending(path: "Seseragi", directoryHint: .isDirectory)
        adoptLegacyFolder(base.appending(path: legacyFolderName, directoryHint: .isDirectory), as: root)
        return SoundStore(root: root)
    }

    /// The app was called SoundFocus before 0.3.
    static let legacyFolderName = "SoundFocus"

    /// Moves the folder from before the rename into place, once: only while the new one doesn't
    /// exist yet, so nothing is ever overwritten.
    static func adoptLegacyFolder(_ legacy: URL, as root: URL) {
        let manager = FileManager.default
        guard !manager.fileExists(atPath: root.path(percentEncoded: false)),
              manager.fileExists(atPath: legacy.path(percentEncoded: false)) else { return }
        try? manager.moveItem(at: legacy, to: root)
    }

    public var soundsDirectory: URL { root.appending(path: "Sounds", directoryHint: .isDirectory) }
    public var toolsDirectory: URL { root.appending(path: "Tools", directoryHint: .isDirectory) }
    var libraryURL: URL { root.appending(path: "library.json") }
    public var lockURL: URL { root.appending(path: ".lock") }

    /// False only before the very first save, which makes it the reliable "first run" signal.
    public var hasLibrary: Bool {
        FileManager.default.fileExists(atPath: libraryURL.path(percentEncoded: false))
    }

    public func prepare() throws {
        for directory in [soundsDirectory, toolsDirectory] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    public func load() throws -> [Sound] {
        guard FileManager.default.fileExists(atPath: libraryURL.path(percentEncoded: false)) else { return [] }
        let data = try Data(contentsOf: libraryURL)
        do {
            return try Self.decoder().decode([Sound].self, from: data)
        } catch {
            // Keep the unreadable file around instead of overwriting it on the next save.
            let stamp = Int(Date.now.timeIntervalSince1970)
            let backup = root.appending(path: "library-unreadable-\(stamp).json")
            try? FileManager.default.moveItem(at: libraryURL, to: backup)
            throw error
        }
    }

    public func save(_ sounds: [Sound]) throws {
        let data = try Self.encoder().encode(sounds)
        try data.write(to: libraryURL, options: .atomic)
    }

    /// Applies `change` to the latest library on disk and saves the result, under a lock. The app and
    /// `seseragi mcp` both change the library, and this keeps either from overwriting the other.
    @discardableResult
    public func update<Result>(_ change: (inout [Sound]) throws -> Result) throws -> Result {
        // library.json is replaced on every save, so the lock lives in a file of its own.
        let lockPath = libraryURL.appendingPathExtension("lock").path(percentEncoded: false)
        let descriptor = open(lockPath, O_CREAT | O_RDWR, 0o644)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: lockPath]) }
        defer { close(descriptor) } // Closing releases the lock.
        flock(descriptor, LOCK_EX)

        var sounds = try load()
        let result = try change(&sounds)
        try save(sounds)
        return result
    }

    public func fileURL(for sound: Sound) -> URL {
        soundsDirectory.appending(path: sound.fileName)
    }

    public func delete(_ sound: Sound) {
        try? FileManager.default.removeItem(at: fileURL(for: sound))
    }

    /// Removes whatever a failed or cancelled import left behind. Every import names its files `<id>…`.
    public func discardFiles(for id: UUID) {
        let prefix = id.uuidString
        for url in cachedFiles() where url.lastPathComponent.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Deletes cached files no library entry points at (leftovers from a crash mid-download).
    public func removeOrphans(keeping sounds: [Sound]) {
        let referenced = Set(sounds.map(\.fileName))
        for url in cachedFiles() where !referenced.contains(url.lastPathComponent) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    public func cacheSize() -> Int64 {
        cachedFiles().reduce(into: 0) { total, url in
            let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey])
            total += Int64(values?.totalFileAllocatedSize ?? 0)
        }
    }

    private func cachedFiles() -> [URL] {
        let contents = try? FileManager.default.contentsOfDirectory(
            at: soundsDirectory,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey],
            options: [.skipsHiddenFiles]
        )
        return contents ?? []
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
