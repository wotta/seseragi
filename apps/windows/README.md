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
- **Sound Studio.** **+ › Create a Sound…** opens a window to mix your own sound from real recordings:
  rain, thunder, wind, waves, a campfire, birds, wind chimes, bells, guitar, hand drums, a city and more,
  each with volume, density and character sliders, presets and a live preview. **Add to Library** renders
  a 90-second loop that repeats without a seam. The recordings (about 31 MB) download the first time the
  studio opens, into `%APPDATA%\Seseragi\Studio`; until then it synthesizes every layer. See the
  [main README](../../README.md#sound-studio).
- Download progress, a sleep timer, fades on play and pause, **Start with Windows**.

The tray icon shows the logo, filled while a sound plays; a download arrow while something imports;
the minutes left while the timer runs; pause bars while it's paused. Hover it for details.

## Install

Download `Seseragi-Setup-<version>.exe` from the [releases](https://github.com/wotta/seseragi/releases)
and run it. It installs for you only, so it needs no admin rights: into
`%LOCALAPPDATA%\Programs\Seseragi`, with a Start menu shortcut and an entry under Settings › Apps to
uninstall it. It brings its own .NET, so there's nothing else to install. Run a newer setup to update;
it closes a running Seseragi first. Uninstalling keeps your sounds and checklist in `%APPDATA%\Seseragi`.

The setup isn't code-signed, so Windows SmartScreen warns before it starts: choose **More info › Run anyway**.

There's also a portable zip on each release. Unzip it and run `Seseragi.exe`, or run `install.ps1` in it
for the same install without the setup program.

## The checklist from the command line

The setup (or `install.ps1`) puts the `seseragi` command on your PATH, for cmd, PowerShell and Git Bash.
Open a new terminal afterwards:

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
scripts\build.ps1 -Install             # build into dist\Seseragi and install it (needs the .NET 8 Desktop Runtime)
scripts\build.ps1 -Installer           # the setup program, dist\Seseragi-Setup-<version>.exe (winget install NSIS.NSIS)
dotnet test                            # the engine's tests
```

From Linux or WSL it cross-compiles, and WSL can install straight onto the Windows side:

```sh
scripts/build.sh --install
scripts/build.sh --installer --zip     # the setup program and the portable zip (apt install nsis)
```

### Releases

[Jenkins](../../Jenkinsfile) tests and builds every push in Docker (`ci/Dockerfile`: the .NET SDK and
NSIS), and keeps the setup program and zip with each build. Pushing a version tag publishes them on
GitHub:

```sh
git tag v0.5.0 && git push origin v0.5.0
```

The tag's build attaches `Seseragi-Setup-0.4.0.exe` and `Seseragi-0.4.0-windows-x64.zip` to the
release for that tag (`ci/publish-release.sh`). When there's no release yet, it creates one as a
**draft** with generated notes: try the setup program, then publish the release on GitHub. Jenkins
only discovers tags when the folder has the "Discover tags" behaviour, and builds them when you press
Build Now on the tag. It needs the
Jenkins credential `github-seseragi-releases`: a secret text with a GitHub token that has Contents: read
and write on this repository.

A Debug build has two developer modes. Point `SESERAGI_DATA_DIR` at a scratch folder so they never
touch your own library: `Seseragi.exe --render <folder>` draws the popup offscreen to PNGs, and
`Seseragi.exe --self-test <file>` runs the audio pipeline (decoding, the loop seam, fades, WASAPI
output at zero volume) and writes the results.

## How it's built

- `src/Seseragi.Core`: the engine, platform-neutral so its tests run anywhere. The library and
  cache, imports through yt-dlp and ffmpeg, the pomodoro round, the checklist store, `seseragi todo`
  and `seseragi skill`, and the Sound Studio's renderer (`SoundscapeRenderer`, `SampleLibrary`,
  `SoundPack`). A close port of the Mac app's `SeseragiKit`.
- `src/Seseragi`: the WPF tray app. `Audio/` loops on WASAPI through
  [NAudio](https://github.com/naudio/NAudio), with Media Foundation decoding; it also decodes the
  studio's recordings and plays its live preview (`SoundscapePreview`). `StudioWindow` is the studio.
- `src/Seseragi.Cli`: the `seseragi` command, `SeseragiCli.exe` next to the app (so a bundled .NET is
  shared, and it doesn't clash with `Seseragi.exe`: Windows names ignore case), with small `seseragi.cmd`
  and `seseragi` launchers in `bin\`, which goes on PATH.
- `installer/Seseragi.nsi`: the setup program (NSIS, per user).
- `tests/Seseragi.Core.Tests`: xUnit tests for the engine.

The app draws its own icons from the logo's geometry (`IconRenderer.cs`, after
`assets/logo/icon.svg`); `Seseragi.exe --write-icon <path>` writes the `.ico` the build uses.
