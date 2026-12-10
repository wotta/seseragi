import CryptoKit
import Foundation

/// The Sound Studio's recordings, downloaded on first use instead of shipped in the app or kept
/// in git. `assets/sounds/pack-sounds.py` makes the zip; it lives on its own GitHub release.
/// Each version unpacks into its own folder, so changing the version fetches the new one.
public enum SoundPack {
    public static let version = 1
    public static let url = URL(string: "https://github.com/wotta/seseragi/releases/download/sounds-v1/sounds-v1.zip")!
    public static let size: Int64 = 31_397_485
    static let sha256 = "54ad41e34b466706b49ebfccd6855d2a4dface0fc398b5ab96909bd5997cc267"

    /// `Studio/sounds-v<N>` in the app's data folder.
    public static func directory(in store: SoundStore) -> URL {
        store.root.appending(path: "Studio/sounds-v\(version)", directoryHint: .isDirectory)
    }

    public static func isInstalled(in store: SoundStore) -> Bool {
        SampleLibrary(directory: directory(in: store))?.entries.isEmpty == false
    }

    /// Downloads, checks and unpacks the recordings, then points `SampleLibrary.shared` at them.
    /// Only a complete, verified pack ever lands in the final folder.
    public static func install(
        in store: SoundStore,
        onProgress: @escaping @Sendable (_ received: Int64, _ total: Int64) -> Void = { _, _ in }
    ) async throws {
        let fileManager = FileManager.default
        let studio = store.root.appending(path: "Studio", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: studio, withIntermediateDirectories: true)

        let delegate = ProgressDelegate(onProgress: onProgress)
        let (download, response) = try await URLSession.shared.download(from: url, delegate: delegate)
        defer { try? fileManager.removeItem(at: download) }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw SeseragiError.httpStatus(http.statusCode)
        }
        let digest = SHA256.hash(data: try Data(contentsOf: download, options: .mappedIfSafe))
        guard digest.map({ String(format: "%02x", $0) }).joined() == sha256 else {
            throw SeseragiError.toolFailed("The downloaded recordings were damaged. Try again.")
        }

        // Unpack next to the destination (same volume), then move into place in one step.
        let staging = studio.appending(path: ".unpacking-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? fileManager.removeItem(at: staging) }
        let output = try await ProcessRunner.run(
            URL(filePath: "/usr/bin/ditto"),
            arguments: ["-x", "-k", download.path(percentEncoded: false), staging.path(percentEncoded: false)]
        )
        guard output.status == 0 else {
            throw SeseragiError.toolFailed("Couldn't unpack the recordings: \(output.stderr.joined(separator: " "))")
        }
        let destination = directory(in: store)
        try? fileManager.removeItem(at: destination)
        try fileManager.moveItem(at: staging, to: destination)

        // Older versions are no longer used.
        let others = (try? fileManager.contentsOfDirectory(at: studio, includingPropertiesForKeys: nil)) ?? []
        for url in others where url.lastPathComponent.hasPrefix("sounds-v") && url.lastPathComponent != destination.lastPathComponent {
            try? fileManager.removeItem(at: url)
        }
        SampleLibrary.reload()
    }

    private final class ProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let onProgress: @Sendable (Int64, Int64) -> Void
        private var observation: NSKeyValueObservation?

        init(onProgress: @escaping @Sendable (Int64, Int64) -> Void) {
            self.onProgress = onProgress
        }

        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            let onProgress = onProgress
            observation = task.observe(\.countOfBytesReceived) { task, _ in
                let total = task.countOfBytesExpectedToReceive
                onProgress(task.countOfBytesReceived, total > 0 ? total : SoundPack.size)
            }
        }
    }
}
