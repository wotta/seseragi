<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/logo/logo-dark.svg">
  <img src="assets/logo/logo.svg" alt="Seseragi" width="400">
</picture>

# Seseragi

A macOS menu bar app that loops background sounds. Think of the built-in Background Sounds,
but with your own audio: a rain video from YouTube, an MP3 from your Downloads folder, or the
built-in white, pink and brown noise.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="apps/macos/Support/demo-dark.gif">
  <img src="apps/macos/Support/demo.gif" alt="Picking a rain sound in the Seseragi popover, filling the focus checklist with seseragi todo in a terminal, starting the timer, and ticking an item off from the shell" width="880">
</picture>

*Seseragi* (せせらぎ) is Japanese for the murmur of a stream: the kind of sound you'd hear while
forest bathing, and the kind this app is for. It was called SoundFocus until 0.3; upgrading with
`apps/macos/scripts/build-app.sh --install` replaces the old app and brings your sounds, checklist and
settings along. The old `soundfocus` command keeps working if you had it.

**On Windows?** There's a system tray version with the same features: see
[apps/windows](apps/windows/README.md).

## Features

- **Any source.** Drop audio or video files on the popover, paste a YouTube link (or anything
  else [yt-dlp](https://github.com/yt-dlp/yt-dlp) understands: SoundCloud, Vimeo, …), or paste a
  direct link to an audio file.
- **Cached once, instant after.** Everything is stored in
  `~/Library/Application Support/Seseragi`, so playback starts right away and works offline.
- **Seamless loops.** Clips up to 2 minutes are decoded into memory and looped sample-accurately,
  with the end crossfaded into the start, so clips that weren't cut to loop don't click. Longer
  files (10-hour rain videos) stream from disk with the next pass already queued.
- **Download progress** for every import ("45% of 106 MB · 2 min left"), and a download arrow in
  the menu bar while something is importing.
- **Sound Studio.** Make a sound of your own: **+ › Create a Sound…**. See below.
- **Focus timer.** A pomodoro timer with a checklist, under the **Focus** tab. See below.
- Fades on play and pause, a sleep timer, follows output device changes (AirPods and the like),
  open at login.

## Sound Studio

Mix your own background sound from real recordings: rain, thunder, wind, ocean waves, a stream, a
campfire, falling leaves, birds and crickets; wind chimes, temple bells, a singing bowl, guitar and
hand drums; a city, New York with its horns and sirens, and footsteps on pavement or gravel; and
Japan (below). Each layer has three sliders: volume, how much is going on (drops, gusts, strikes,
tempo) and its character (pitch, brightness, how close it is). The bells, bowl and guitar are
retuned to a shared key and play a pentatonic scale, so they never clash.

The **Japan** group has the *piyo-piyo* and *kakkō* of pedestrian signals, a railway crossing, a
train station, Tokyo's cicadas, the bush warbler (*uguisu*), a glass wind bell (*fūrin*), a
*shishi-odoshi* knocking in a garden, a shrine, a street festival, the streets of Tokyo, an evening
in old Kyoto (nightingale floor included), and koto, shamisen, shakuhachi and taiko. The
instruments' **Mood** slider picks their scale: left of the middle the darker *in* scale of koto
music, from the middle on the *yo* scale of folk songs, which goes with every other instrument.

Press **Preview** to hear it while you move the sliders, start from a preset, or roll the dice for
a new variation of the same mix. **Add to Library** renders a 90-second loop that repeats without a
seam. Textures are stitched from random slices of several recordings and events are scattered
with small changes in pitch, level and place, so no two mixes are alike. To change a sound later,
choose **Open in Sound Studio…** from its menu.

The recordings are CC0, from [Freesound](https://freesound.org): see
[assets/sounds/CREDITS.md](assets/sounds/CREDITS.md). They aren't in the repository or the app:
the studio downloads them (about 52 MB) the first time it opens, into `Studio/` in the app's data
folder. Until then, or without a connection, it synthesizes every layer.

`assets/sounds/fetch-sounds.py` downloads, trims and normalises them from a list of Freesound ids,
so swapping one is a one-line change. `assets/sounds/pack-sounds.py` zips the result for a
`sounds-v<N>` GitHub release; put its version, size and SHA-256 in `SoundPack.swift` and
`SoundPack.cs`.

Japan, New York, footsteps and the MCP server are on macOS for now; the Windows app has the first
15 layers, and its own, older release of the recordings (`sounds-v1`).

### Let Claude mix (MCP)

`seseragi mcp` is an [MCP](https://modelcontextprotocol.io) server for the Sound Studio. Add it to
Claude Code once, then ask for things like "make the thunder in my storm sound stand out more":

```sh
claude mcp add --scope user seseragi -- seseragi mcp
```

| Tool | What it does |
|---|---|
| `list_sounds` | The library, and which sounds have a mix. |
| `get_mix` | A sound's layers and slider positions, in the percentages the Studio shows. |
| `list_layers` | Every layer, what its sliders are called, the presets and the keys. |
| `measure_mix` | Tries a mix without saving: how well each layer is heard over the others. |
| `save_mix` | Renders a mix as a new sound. A running Seseragi shows it right away. |

It only adds sounds: it can't change, delete or play one.

## Focus timer

1. Add what you'll work on to the checklist. Focus can't start with an empty list. Drag items to
   put the most important ones on top, or right-click › Move to Top.
2. Start Focus. The remaining time shows next to the menu bar icon. Add items or tick them off
   (click the row) while the timer runs.
3. When focus ends, a chime plays, the looping sound pauses, and the break starts. The 4th session
   of a round earns a long break. Done early? ⏭ starts the break now.
4. When the break ends, the timer waits for you. Open Seseragi and press **Resume Focus**: ticked-off
   items are cleared, and the rest carry over, along with the sound the break paused. It picks up
   where it stopped, even if you switched headphones or quit Seseragi in between.

Under ⚙ you can change the lengths, the chime, whether breaks pause the sound, and **Lock at break**:
a 5 or 10 second countdown when a break starts, then the screen locks. A floating panel shows the
countdown with **Don't Lock** and **Lock Now**.

The timer and checklist are saved as you go, so they survive the lock screen, sleep, and quitting.
If the Mac slept through the end of a phase, the timer catches up quietly: no chime and no lock
the moment you open the lid.

### The checklist from the command line

`seseragi todo` reads and edits the checklist, so scripts and agents (Claude Code, for one) can
tick items off without opening the popover. A running Seseragi shows the change right away.

```sh
seseragi todo                        # 1. [ ] Write the release notes …
seseragi todo add "Review the PR"    # one item per argument
seseragi todo done 2                 # by number…
seseragi todo done release           # …or by any part of the text that fits one item
seseragi todo undo 2
seseragi todo remove 3
seseragi todo list --json            # for tools
```

`apps/macos/scripts/build-app.sh --install` links `seseragi` into `~/.local/bin` when that folder exists.
Otherwise run `/Applications/Seseragi.app/Contents/MacOS/Seseragi todo`. The list lives in
`~/Library/Application Support/Seseragi/focus-tasks.json`.

### Claude Code skill

[`skills/seseragi/SKILL.md`](skills/seseragi/SKILL.md) teaches Claude Code to use
`seseragi todo`: list before changing anything, check items off only when their work is done,
and say what changed. While the skill is active, those commands run without permission prompts.

```sh
seseragi skill install     # into ~/.claude/skills/seseragi ($CLAUDE_CONFIG_DIR is respected)
seseragi skill uninstall
seseragi skill             # print it
```

The app carries its own copy, so this works without the repository. `build-app.sh --install`
updates an installed skill to match the new build.

## Requirements

- macOS 14 or later. Building needs Xcode 26 or later (Swift 6.2).
- **yt-dlp** for video links. A Homebrew install (`brew install yt-dlp`) is used when present;
  otherwise Seseragi offers to download the standalone build from yt-dlp's GitHub releases into
  its own folder, and updates that copy when a download fails.
- **ffmpeg** (optional, `brew install ffmpeg`) converts formats macOS can't play, such as
  WebM/Opus. Without it, only natively supported formats work.
- YouTube needs a JavaScript runtime for yt-dlp. Deno, Bun or Node is picked up automatically.

## Build and run

The macOS app lives in `apps/macos`; run these from there.

```sh
cd apps/macos
scripts/build-app.sh --install   # build, copy to /Applications and launch
scripts/build-app.sh             # only build build/Seseragi.app
swift run                        # run straight from the package
swift test                       # tests (plays audio at zero volume)
scripts/make-demo-gif.sh         # re-render Support/demo.gif (add "dark" for demo-dark.gif)
```

The build script signs with your Apple Development certificate when you have one (pick another
with `SIGN_IDENTITY`), so macOS keeps permissions such as Full Disk Access across rebuilds.
Without one it signs ad hoc. Only one copy of Seseragi runs at a time; a `swift run` build
keeps its own settings and runs with your terminal's permissions.

## "Sign in to confirm you're not a bot"

YouTube refuses anonymous downloads from some networks. Seseragi then asks which browser's
YouTube login to use. Change it later under **+ › YouTube Sign-In**.

- **Firefox** works without any extra permission.
- **Chrome, Brave, Edge and other Chromium browsers**: macOS asks once for the browser's
  "Safe Storage" keychain item. Choose Always Allow.
- **Safari** needs Full Disk Access for Seseragi (System Settings › Privacy & Security).
- **Browsers yt-dlp can't read (Dia, Arc, …)**: export a `cookies.txt` with a browser extension
  and choose it with "Use cookies.txt…". Seseragi keeps its own private copy, so you can
  delete the export.

Cookies stay on your Mac; yt-dlp only sends them to the site you're downloading from.

## How it's built

Each platform has its own folder in [`apps/`](apps/README.md): `apps/macos` (this app, Swift) and
`apps/windows` (C#). What they share stays at the root: this README, the license, the Claude Code
skill in `skills/`, and the logo in `assets/logo`.

- `apps/macos/Sources/SeseragiKit`: the engine, with tests.
  - `LoopPlayer`: gapless looping on `AVAudioEngine`, fades, device changes.
  - `LoopBuffer`: in-memory loops with a crossfaded seam.
  - `SoundscapeRenderer`, `SampleLibrary`, `SoundPack`, `SoundscapePreview`: the Sound Studio's
    engine (real recordings, with a synthesizer as fallback), its recordings and their download,
    and the live preview.
    Renders are exactly periodic; the saved WAV is laid out so `LoopBuffer`'s crossfade puts
    it back together sample for sample.
  - `Importer`, `YTDLP`, `ExternalTools`: getting audio into the cache.
  - `SoundStore`: the library and cache on disk.
  - `MCPCommand`, `MixMeter`: the MCP server, and how it judges what can be heard.
- `apps/macos/Sources/Seseragi`: the SwiftUI `MenuBarExtra` app.
- `assets/logo`: the logo and icon as SVG. `apps/macos/scripts/make-icon.sh` turns `icon.svg` into the app icon.
- `apps/macos/Support/demo.gif`: rendered, not recorded. A debug build's hidden `demo` mode draws the real
  popover offscreen with made-up sounds and a scratch checklist (`DemoRecorder.swift`), so it never
  touches your library and needs no screen recording permission. Needs ffmpeg.

## Please note

Downloading from YouTube can go against YouTube's Terms of Service. Seseragi is meant for
personal use: respect the people whose recordings you loop.

## License

[MIT](LICENSE). Seseragi doesn't include yt-dlp or ffmpeg; it runs the copies on your Mac.
Those have their own licenses (yt-dlp: Unlicense, its standalone macOS build GPLv3+;
Homebrew's ffmpeg: GPLv3+).
