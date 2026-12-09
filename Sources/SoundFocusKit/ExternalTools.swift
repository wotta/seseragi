import Foundation

/// Finds the command-line helpers SoundFocus leans on (yt-dlp, ffmpeg, a JS runtime for yt-dlp)
/// and can install a private copy of yt-dlp when none is around.
public struct ExternalTools: Sendable {
    public struct JavaScriptRuntime: Sendable, Equatable {
        public let name: String
        public let url: URL
    }

    public static let ytdlpDownloadURL = URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos")!

    public let managedDirectory: URL
    public let searchDirectories: [URL]

    public init(managedDirectory: URL, searchDirectories: [URL] = ExternalTools.defaultSearchDirectories()) {
        self.managedDirectory = managedDirectory
        self.searchDirectories = searchDirectories
    }

    public var managedYTDLP: URL { managedDirectory.appending(path: "yt-dlp") }

    /// Prefers a user-installed yt-dlp (kept fresh by Homebrew), then our own copy.
    public func ytdlp() -> URL? {
        find("yt-dlp") ?? executable(at: managedYTDLP)
    }

    public func ffmpeg() -> URL? {
        find("ffmpeg")
    }

    public func isManaged(_ url: URL) -> Bool {
        url.standardizedFileURL == managedYTDLP.standardizedFileURL
    }

    /// yt-dlp needs a JavaScript runtime for YouTube. It finds Deno by itself; Bun and Node must be passed in.
    public func javaScriptRuntime() -> JavaScriptRuntime? {
        for name in ["deno", "bun", "node"] {
            if let url = find(name) {
                return JavaScriptRuntime(name: name, url: url)
            }
        }
        return latestNVMNode().map { JavaScriptRuntime(name: "node", url: $0) }
    }

    /// GUI apps get a bare PATH; give child processes the same view of the system a terminal has.
    public var environment: [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let current = (environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        var seen = Set<String>()
        let path = (searchDirectories.map { $0.path(percentEncoded: false) } + current).filter { seen.insert($0).inserted }
        environment["PATH"] = path.joined(separator: ":")
        return environment
    }

    /// Downloads the standalone yt-dlp build from GitHub into the app's own Tools folder.
    public func installYTDLP() async throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: managedDirectory, withIntermediateDirectories: true)

        let (download, response) = try await URLSession.shared.download(from: Self.ytdlpDownloadURL)
        defer { try? fileManager.removeItem(at: download) }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw SoundFocusError.httpStatus(http.statusCode)
        }

        let target = managedYTDLP
        if fileManager.fileExists(atPath: target.path(percentEncoded: false)) {
            try fileManager.removeItem(at: target)
        }
        try fileManager.moveItem(at: download, to: target)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path(percentEncoded: false))

        let check = try await ProcessRunner.run(target, arguments: ["--version"], environment: environment)
        guard check.status == 0 else {
            try? fileManager.removeItem(at: target)
            throw SoundFocusError.toolFailed("The downloaded yt-dlp doesn't run on this Mac.")
        }
        return target
    }

    public static func defaultSearchDirectories() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let system = ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin"]
            .map { URL(filePath: $0, directoryHint: .isDirectory) }
        let personal = [".local/bin", "bin", ".deno/bin", ".bun/bin"]
            .map { home.appending(path: $0, directoryHint: .isDirectory) }
        let path = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map { URL(filePath: String($0), directoryHint: .isDirectory) }

        var seen = Set<String>()
        return (system + personal + path).filter { seen.insert($0.standardizedFileURL.path(percentEncoded: false)).inserted }
    }

    func find(_ name: String) -> URL? {
        for directory in searchDirectories {
            if let url = executable(at: directory.appending(path: name)) {
                return url
            }
        }
        return nil
    }

    private func executable(at url: URL) -> URL? {
        var isDirectory: ObjCBool = false
        let path = url.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue,
              FileManager.default.isExecutableFile(atPath: path) else { return nil }
        return url
    }

    private func latestNVMNode() -> URL? {
        let root = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".nvm/versions/node")
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false))) ?? []
        for version in versions.sorted(by: { $0.compare($1, options: .numeric) == .orderedDescending }) {
            if let node = executable(at: root.appending(path: version).appending(path: "bin/node")) {
                return node
            }
        }
        return nil
    }
}
