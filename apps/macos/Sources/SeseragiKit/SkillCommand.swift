import Foundation

/// `seseragi skill …`: installs the Claude Code skill that teaches Claude to use `seseragi todo`.
public struct SkillCommand {
    public static let usage = """
        Usage: seseragi skill [command]

        The Claude Code skill that lets Claude read and tick off your focus checklist.

        Commands:
          show        Print the skill (SKILL.md). This is the default.
          install     Install it as a personal skill, or update it.
          uninstall   Remove it.
          path        Print where it's installed.

        Installs into ~/.claude/skills/seseragi, or $CLAUDE_CONFIG_DIR/skills/seseragi when that's set.
        """

    /// The SKILL.md that ships with Seseragi.
    let source: URL?
    /// The skill's folder in Claude's configuration.
    let destination: URL
    var standardOutput: (String) -> Void = { print($0) }
    var standardError: (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }

    private var installedFile: URL { destination.appending(path: "SKILL.md") }

    init(source: URL?, destination: URL) {
        self.source = source
        self.destination = destination
    }

    /// `Seseragi skill …`. Returns the exit status.
    public static func main(_ arguments: [String]) -> Int32 {
        SkillCommand(source: bundledSkill(), destination: defaultDestination()).run(arguments)
    }

    static func defaultDestination(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        let configuration = environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : URL(filePath: $0, directoryHint: .isDirectory) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude", directoryHint: .isDirectory)
        return configuration.appending(path: "skills/seseragi", directoryHint: .isDirectory)
    }

    /// In Seseragi.app's Resources (build-app.sh puts it there), or in the source tree for `swift run`
    /// builds. Symlinks are resolved first, so this also works through `~/.local/bin/seseragi`.
    static func bundledSkill() -> URL? {
        var candidates: [URL] = []
        if let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            let contents = executable.deletingLastPathComponent().deletingLastPathComponent()
            candidates.append(contents.appending(path: "Resources/SKILL.md"))
        }
        // Sources/SeseragiKit/SkillCommand.swift inside apps/macos: five folders up is the repository root.
        var repository = URL(filePath: #filePath)
        for _ in 0..<5 { repository = repository.deletingLastPathComponent() }
        candidates.append(repository.appending(path: "skills/seseragi/SKILL.md"))
        return candidates.first { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
    }

    func run(_ arguments: [String]) -> Int32 {
        guard arguments.count <= 1 else {
            standardError("Too many arguments.\n\n\(Self.usage)")
            return 2
        }
        do {
            switch arguments.first ?? "show" {
            case "show":
                var skill = String(decoding: try Data(contentsOf: try requireSource()), as: UTF8.self)
                while skill.hasSuffix("\n") { skill.removeLast() }
                standardOutput(skill)
            case "install":
                try install()
            case "uninstall":
                try uninstall()
            case "path":
                standardOutput(installedFile.path(percentEncoded: false))
            case "help", "--help", "-h":
                standardOutput(Self.usage)
            default:
                standardError("Unknown command “\(arguments[0])”.\n\n\(Self.usage)")
                return 2
            }
            return 0
        } catch {
            standardError((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            return 1
        }
    }

    private func install() throws {
        let skill = try Data(contentsOf: try requireSource())
        let existed = FileManager.default.fileExists(atPath: installedFile.path(percentEncoded: false))
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try skill.write(to: installedFile, options: .atomic)
        standardOutput("\(existed ? "Updated" : "Installed") the Seseragi skill: \(installedFile.path(percentEncoded: false))")
        standardOutput("New Claude Code sessions can use it.")
    }

    private func uninstall() throws {
        guard FileManager.default.fileExists(atPath: installedFile.path(percentEncoded: false)) else {
            standardOutput("The Seseragi skill isn't installed.")
            return
        }
        try FileManager.default.removeItem(at: installedFile)
        // Remove the folder too, unless something else was put in it.
        if (try? FileManager.default.contentsOfDirectory(atPath: destination.path(percentEncoded: false)))?.isEmpty == true {
            try FileManager.default.removeItem(at: destination)
        }
        standardOutput("Removed the Seseragi skill.")
    }

    private func requireSource() throws -> URL {
        guard let source else {
            throw CocoaError(.fileNoSuchFile, userInfo: [
                NSLocalizedDescriptionKey: "Couldn't find the SKILL.md that comes with Seseragi. Reinstall it with scripts/build-app.sh --install.",
            ])
        }
        return source
    }
}
