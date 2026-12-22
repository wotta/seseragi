import AppKit
import SeseragiKit
import SwiftUI

/// The command-line tools run and exit without touching the UI or the running app's single-instance
/// lock. Anything else starts the menu bar app.
@main
enum Launcher {
    static let usage = """
        Usage: seseragi [todo | skill | mcp] …

        Without arguments, starts the Seseragi menu bar app.

          seseragi todo …    Read and edit the focus checklist. See: seseragi todo help
          seseragi skill …   Install the Claude Code skill for it. See: seseragi skill help
          seseragi mcp       Let an assistant mix sounds (MCP server). See: seseragi mcp help
        """

    @MainActor static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        switch arguments.first {
        case "todo":
            exit(TodoCommand.main(Array(arguments.dropFirst())))
        case "skill":
            exit(SkillCommand.main(Array(arguments.dropFirst())))
        case "mcp":
            exit(MCPCommand.main(Array(arguments.dropFirst())))
        #if DEBUG
        case "demo":
            DemoRecorder.main(Array(arguments.dropFirst()))
        #endif
        case "help", "--help", "-h":
            print(usage)
            exit(0)
        default:
            SeseragiApp.main()
        }
    }
}

struct SeseragiApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel
    @State private var focus: FocusModel
    @State private var studio: StudioModel

    init() {
        Self.adoptLegacySettings()
        let model = AppModel()
        _model = State(initialValue: model)
        _focus = State(initialValue: FocusModel(sounds: model))
        _studio = State(initialValue: StudioModel(sounds: model))
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContentView()
                .environment(model)
                .environment(focus)
                .environment(studio)
        } label: {
            MenuBarLabel(model: model, focus: focus)
        }
        .menuBarExtraStyle(.window)
    }

    /// Seseragi was called SoundFocus before 0.3, so its settings live under the old name. Copies
    /// them over once, the first time the new name has no settings of its own.
    private static func adoptLegacySettings() {
        let defaults = UserDefaults.standard
        // A `swift run` build has no bundle identifier; its settings go by the executable's name.
        let current = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        let legacyDomain = Bundle.main.bundleIdentifier == nil ? "SoundFocus" : "app.soundfocus.SoundFocus"
        guard defaults.persistentDomain(forName: current)?.isEmpty ?? true,
              let legacy = defaults.persistentDomain(forName: legacyDomain), !legacy.isEmpty else { return }
        defaults.setPersistentDomain(legacy, forName: current)
    }
}

/// Its own view, so the timer's once-a-second tick redraws only this.
struct MenuBarLabel: View {
    let model: AppModel
    let focus: FocusModel

    var body: some View {
        HStack(spacing: 4) {
            if let symbol = statusSymbol {
                Image(systemName: symbol)
            } else {
                Image(nsImage: model.isPlaying ? MenuBarIcon.playing : MenuBarIcon.idle)
            }
            if let time = focus.menuBarTime {
                Text(time)
                    .monospacedDigit()
            }
        }
        .accessibilityLabel("Seseragi")
    }

    /// Replaces the logo while something needs showing: an import's download arrow first, then a
    /// break or a paused timer.
    private var statusSymbol: String? {
        if !model.jobs.isEmpty { return "arrow.down.circle" }
        return focus.menuBarSymbol
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // Menu bar only, also when launched with `swift run` (the bundled app sets LSUIElement).
        NSApp.setActivationPolicy(.accessory)
    }
}
