# Apps

Seseragi for other platforms, one folder each. The macOS app lives at the root of the repository
(`Package.swift`, `Sources/`).

| Folder | Platform | Built with |
|---|---|---|
| [`windows/`](windows/) | Windows 10 and 11, system tray | C#, .NET 8, WPF, NAudio |

Each app keeps the same data layout (`library.json`, `Sounds/`, `focus-tasks.json`), the same
`seseragi todo` command and the same behaviour where the platform allows, so the main
[README](../README.md) describes all of them. A new platform goes in a folder of its own here, with
a README covering what differs.
