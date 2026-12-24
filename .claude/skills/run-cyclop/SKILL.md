---
name: run-cyclop
description: Build, relaunch and check the Cyclop app to see a change working. Use for /run and /verify, and whenever a change to the panel or a tab should be checked in the running app.
---

# Run Cyclop

The app is the bundle `build/Cyclop.app`. `swift run` starts a bare binary without translations or the Info.plist, so it is not the app.

1. **Build**: `./Scripts/bundle.sh` (about 30 s, ad-hoc signed). Done when it prints `==> done: …/build/Cyclop.app`.
2. **Relaunch**: `.claude/skills/run-cyclop/scripts/relaunch.sh`. It quits the copy started from `build/`, opens the new bundle, waits 10 s (`WAIT=` to change) and checks that the app is still running. Done when it prints `Cyclop is running`. On a crash it prints the log since launch and the newest crash report. Exit 2 means another Cyclop is running (the script prints its path): ask the owner whether to quit it, since two copies both draw a panel.
3. **Logs**: `log stream --style compact --predicate 'process == "Cyclop"'` while reproducing, or `log show --last 5m` with the same predicate. The app logs through `NSLog` only when something fails, so silence is normal.
4. **Look**: the panel opens only under the pointer, and you cannot see it. Ask the owner to hover the notch and name exactly what to check: which tab, which rail, what should appear or be gone.
5. **Stop**: `.claude/skills/run-cyclop/scripts/relaunch.sh stop` when the owner is done with it.

CI's launch step in `.github/workflows/build.yml` checks only that the app launches and stays up for 15 s on a fresh runner. It seeds the shelf with a file but never opens the panel, so it does not reach QuickLook, where 0.8.0 crashed (#108). For a change near the shelf or its thumbnails, ask the owner to drop a file on the shelf while the app runs and to hover the panel open.

The run uses the owner's real state: `config.json` and the store files in `~/Library/Application Support/Cyclop/`, and per-Mac state such as the shelf in the `com.cyclop.app` defaults domain. Upstream Cyclop has the same bundle id, so an installed upstream copy shares both. Permission grants follow the signature. The build copy is signed with the self-signed «Cyclop Local» when it is in the keychain (the grants then survive a rebuild, `docs/signing.md`), otherwise ad-hoc, so it may be asked again for a permission the installed copy already has. Meetings asks for the microphone and system audio on the first Start Recording.

The Agents tab (`claude` in code) reads the real `~/.claude/sessions/` and, while bb.app runs, bb's threads, so it shows the owner's running sessions at once. Never press Connect to Claude in a run on the real `~/.claude/settings.json`: only the owner does that. To see requests, start the app with `CYCLOP_CLAUDE_SETTINGS` pointing at a throwaway project's `.claude/settings.json` (run the binary from a terminal with the variable set instead of `relaunch.sh`, which uses `open`), press Connect there, and drive a session in that folder with `.scratch/claude-tab/probe/host.py`. A running session picks up the entry from the project settings.

Offers around a call need a real call: ask the owner to join one (a Google Meet with a second participant, a Slack huddle) and see the strip under the notch within about five seconds, press Record, leave the call and see the offer to finish within about ten, then the offer to open the transcript. The strips and the Meetings window can be looked at without a call through the demo scenes: `.claude/skills/update-readme/shoot.sh offer-record offer-finish offer-transcript meetings-window summary-offer summary` (`--lang ru` for Russian).

Write Summary in the Meetings window sends the text of that meeting to Anthropic through the owner's `claude`: in the owner's app only the owner presses it. The demo build answers by itself and sends nothing.

The Layout tab keeps nothing, so it needs no setup: ask the owner to land on it and type `ghbdtn` at once, see `привет` below the field, copy with Return and with a click (the icon turns into a tick), break a line with Shift-Return, clear with Esc, then leave the tab and check that typing goes back to the app underneath.

The Trackpad tab acts on the real Mac: its edges change the owner's volume, brightness and keyboard light and skip their music, with the panel collapsed too. Only a finger can check it: ask the owner to slide along each edge, tap a corner twice, see the pointer stay put and the strip under the notch, and move Haptic Strength to feel the ticks.

The Dota 2 tab's Find Match queues and accepts a real Ranked or Turbo game on the owner's account and picks a hero in it, so only the owner presses it. Without a press the tab only asks the dota-autoq service for its last session. Its states can be looked at through the demo (`shoot.sh dota`), and the whole path without Dota through `DotaServiceTests`.

The To-Do tab reads and writes the owner's real `todo.json`, so do not add tasks in a run without saying so. To check a reminder, ask the owner to open To-Do, type a task, set the bell to In and `1` minute, press Return and wait: macOS asks for Notifications at the first one (the build signed with «Cyclop Local» keeps the grant across rebuilds), and a minute later a banner with the task's text rings; a click on it must open the panel on the task. The same task with the To-Do section covered in Hide Contents rings «Напоминание».
