# Seseragi for Windows

The Windows version of Seseragi: a system tray app that loops background sounds, with the same
focus timer and checklist as the Mac app. Click the icon in the notification area to open it.

## Features

Everything the Mac app does, the Windows way:

- **Any source.** Drop audio or video files on the popup, paste a YouTube link (or anything else
  [yt-dlp](https://github.com/yt-dlp/yt-dlp) understands), or paste a direct link to an audio file.
  Built-in white, pink and brown noise are there from the first run.
- **Cached once, instant after.** Everything is stored in `%APPDATA%\Seseragi`.
- **Seamless loops.** Clips up to 2 minutes are decoded into memory and looped sample-accurately,
  with the end crossfaded into the start. Longer files stream from disk.
- **Follows your output device.** Plug in headphones and the sound moves along, from where it was.
- **Focus timer** with checklist, chime, "Pause sounds during breaks" and **Lock at break** (a 5 or
  10 second countdown, then Windows locks).
- Download progress, a sleep timer, fades on play and pause, **Start with Windows**.

The tray icon shows the logo, filled while a sound plays; a download arrow while something imports;
the minutes left while the timer runs; pause bars while it's paused. Hover it for details.

## Install

Needs Windows 10 or 11 and the [.NET 8 Desktop Runtime](https://dotnet.microsoft.com/download/dotnet/8.0)
(`winget install Microsoft.DotNet.DesktopRuntime.8`), unless you build it self-contained.

From a build folder (see below), run:

```powershell
.\install.ps1              # into %LOCALAPPDATA%\Programs\Seseragi, with a Start menu shortcut
.\install.ps1 -Uninstall   # removes the app; keeps your sounds and checklist
```

Run `install.ps1` again to update. It closes a running Seseragi first.

## The checklist from the command line

`install.ps1` puts the `seseragi` command on your PATH (open a new terminal afterwards):

```powershell
seseragi todo                        # 1. [ ] Write the release notes …
seseragi todo add "Review the PR"
seseragi todo done 2                 # by number, or any part of the text
seseragi todo list --json
seseragi skill install               # the Claude Code skill, into %USERPROFILE%\.claude\skills\seseragi
```

A running Seseragi shows the changes right away. It's the same command as on the Mac; see the
[main README](../../README.md#the-checklist-from-the-command-line).

## Optional tools

- **yt-dlp** for video links. One on your PATH is used (`winget install yt-dlp.yt-dlp`); otherwise
  Seseragi offers to download the standalone `yt-dlp.exe` into its own folder and keeps that copy
  updated.
- **ffmpeg** (`winget install Gyan.FFmpeg`) converts formats Windows can't play, such as WebM/Opus.
- YouTube needs a JavaScript runtime for yt-dlp: Deno, Bun or Node is picked up automatically.

### "Sign in to confirm you're not a bot"

Seseragi then asks which browser's YouTube login to use (change it later under **+ › YouTube Sign-In**).
**Firefox** works best. Chrome, Edge and other Chromium browsers lock their cookies while they run
and recent versions encrypt them in a way yt-dlp often can't read: close the browser first, or
export a `cookies.txt` with a browser extension and choose it with **Use cookies.txt…**.

## Build

Needs the [.NET 8 SDK](https://dotnet.microsoft.com/download/dotnet/8.0).

```powershell
scripts\build.ps1 -Install             # build into dist\Seseragi and install it
scripts\build.ps1 -SelfContained       # bundle the .NET runtime
dotnet test                            # the engine's tests
```

From Linux or WSL (it cross-compiles; WSL can install straight onto the Windows side):

```sh
scripts/build.sh --install
scripts/build.sh --zip                 # dist/Seseragi-windows-x64.zip
```

A Debug build has two developer modes. Point `SESERAGI_DATA_DIR` at a scratch folder so they never
touch your own library: `Seseragi.exe --render <folder>` draws the popup offscreen to PNGs, and
`Seseragi.exe --self-test <file>` runs the audio pipeline (decoding, the loop seam, fades, WASAPI
output at zero volume) and writes the results.

## How it's built

- `src/Seseragi.Core`: the engine, platform-neutral so its tests run anywhere. The library and
  cache, imports through yt-dlp and ffmpeg, the pomodoro round, the checklist store, `seseragi todo`
  and `seseragi skill`. A close port of the Mac app's `SeseragiKit`.
- `src/Seseragi`: the WPF tray app. `Audio/` loops on WASAPI through
  [NAudio](https://github.com/naudio/NAudio), with Media Foundation decoding.
- `src/Seseragi.Cli`: the `seseragi` command.
- `tests/Seseragi.Core.Tests`: xUnit tests for the engine.

The app draws its own icons from the logo's geometry (`IconRenderer.cs`, after
`Support/Logo/icon.svg`); `Seseragi.exe --write-icon <path>` writes the `.ico` the build uses.
