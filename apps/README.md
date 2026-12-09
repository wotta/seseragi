# Apps

Seseragi for each platform, one folder each. What they share stays at the repository root: the
README, the license, the Claude Code skill (`skills/`) and the logo (`assets/logo/`).

| Folder | Platform | Built with |
|---|---|---|
| [`macos/`](macos/) | macOS 14 and later, menu bar | Swift 6.2, SwiftUI, AVFoundation |
| [`windows/`](windows/) | Windows 10 and 11, system tray | C#, .NET 8, WPF, NAudio |

Each app keeps the same data layout (`library.json`, `Sounds/`, `focus-tasks.json`), the same
`seseragi todo` command and the same behaviour where the platform allows, so the main
[README](../README.md) describes all of them. A new platform goes in a folder of its own here, with
a README covering what differs.
