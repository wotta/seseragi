import AppKit
import SoundFocusKit
import SwiftUI

/// The command-line tools run and exit without touching the UI or the running app's single-instance
/// lock. Anything else starts the menu bar app.
@main
enum Launcher {
    static let usage = """
        Usage: soundfocus [todo | skill] …

        Without arguments, starts the SoundFocus menu bar app.

          soundfocus todo …    Read and edit the focus checklist. See: soundfocus todo help
          soundfocus skill …   Install the Claude Code skill for it. See: soundfocus skill help
        """

    @MainActor static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        switch arguments.first {
        case "todo":
            exit(TodoCommand.main(Array(arguments.dropFirst())))
        case "skill":
            exit(SkillCommand.main(Array(arguments.dropFirst())))
        case "help", "--help", "-h":
            print(usage)
            exit(0)
        default:
            SoundFocusApp.main()
        }
    }
}

struct SoundFocusApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel
    @State private var focus: FocusModel

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        _focus = State(initialValue: FocusModel(sounds: model))
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContentView()
                .environment(model)
                .environment(focus)
        } label: {
            MenuBarLabel(model: model, focus: focus)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Its own view, so the timer's once-a-second tick redraws only this.
private struct MenuBarLabel: View {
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
        .accessibilityLabel("SoundFocus")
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
