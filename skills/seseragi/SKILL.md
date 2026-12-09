---
name: seseragi
description: Reads and updates the user's Seseragi focus checklist, the to-do list that goes with their pomodoro timer, through the `seseragi todo` command. Use when the user asks what's on their focus list or checklist, wants something added to it, wants items checked off, unchecked or removed, or has finished work they tied to an item on that list.
allowed-tools: Bash(seseragi todo:*)
---

# Seseragi checklist

Seseragi is a menu bar app (macOS) or system tray app (Windows) with a pomodoro timer. Its focus checklist holds what the user
plans to work on during focus sessions. `seseragi todo` reads and edits that list. The app shows
changes right away, and the command works whether the app is running or not.

## Commands

| Command | What it does |
|---|---|
| `seseragi todo list --json` | The list as JSON: `number`, `id`, `title`, `done`. |
| `seseragi todo` | The list for people: `1. [ ] Write the release notes`. |
| `seseragi todo add "<text>" …` | Adds one item per argument, at the end. |
| `seseragi todo done <item> …` | Checks items off. |
| `seseragi todo undo <item> …` | Unchecks items. |
| `seseragi todo remove <item> …` | Deletes items. |

`<item>` is a number from the latest list, or text: the full title, or any part of it that fits
only one item, ignoring case. When text fits several items, `done` picks the open one and `undo`
the checked one.

Exit status 0 means it worked. 1 means an item wasn't found or the text fit several; nothing
changed, and stderr lists the candidates with their numbers. 2 means a usage error.

## Working with the list

1. Run `seseragi todo list --json` before changing anything, and use the numbers from that
   output. Numbers shift when items are removed, so list again after a `remove`.
2. Check an item off only when its work is actually done: the user says so, or you finished it in
   this session. If it's unclear which item the work belongs to, ask.
3. Tell the user what changed, using the lines the command prints (`Checked off: …`).
4. Don't remove items unless asked. Checked-off items clear themselves when the next focus session
   starts.
5. Add items in the user's words, short like a to-do line: the app shows each on a single line.

The command can't start, pause or skip the timer. That stays in the app.

If `seseragi` isn't on the PATH, use `/Applications/Seseragi.app/Contents/MacOS/Seseragi todo …` on a Mac,
or `%LOCALAPPDATA%\Programs\Seseragi\bin\seseragi.exe todo …` on Windows.
