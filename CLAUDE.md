# Cyclop

A macOS app that turns the notch into a hover panel of tabs. Swift 6 (SwiftUI + AppKit) on SwiftPM, with one package (FluidAudio) and one native library built with CMake: there is no Xcode project, and a script assembles the `.app`. macOS 15+. A personal fork of akalikbergenov/cyclop.

Domain words (tab, rail, pane, panel, drawn notch, Hide Contents) are defined in `CONTEXT.md`, with each tab's Russian UI name. Three go by another name in code: Hide Contents («Скрывать содержимое») is `PrivacyMode`; Layout («Раскладка») is `keyboardLayout`, because "layout" already means view layout in SwiftUI; and Agents («Агенты») is `claude` (`ClaudeStore`, `ClaudePane`), because it showed only Claude until Codex threads in bb joined it.

## Commands

Run from the repo root.

- `./Scripts/bundle.sh`: builds `build/Cyclop.app` (about 30 s; the first run also builds LocalVQE with CMake, which `brew install cmake` provides, and `CYCLOP_SKIP_LOCALVQE=1` skips it) and is the compile check. Plain `swift build` fails with Command Line Tools on the macOS 27 SDK, where `@State` is a macro; the script switches to an older SDK through `Scripts/sdk.sh`.
- `./Scripts/test.sh`: unit tests (`swift test` plus the Command Line Tools paths for `Testing`).
- `./Scripts/check-strings.py`: every on-screen string has a key in both `Resources/*.lproj/Localizable.strings`. CI runs the same check first.
- The Dota 2 service is a Python program in `dota-autoq/` with its own `CLAUDE.md`, words and tests: run `uv run pytest`, `uv run mypy` and `uv run ruff check src tests` there after changing it. `uv run autoq install-agent` puts the change into the owner's running service and ends a search that is on, so check first that none is. The list of heroes (`dota-autoq/src/autoq/heroes.json`) and the portraits (`Resources/Heroes/`) come from Valve through `./Scripts/heroes.py`: run it when a hero is added to the game.
- To run the app and see it working, use the `run-cyclop` skill.

## Done

A change is done when `bundle.sh`, `test.sh` and `check-strings.py` pass. Unit tests are for stores (`Services/*Store.swift`) only, and today `SnippetStore`, `CaffeineStore`, `MeetingStore`, `ClaudeStore` and `TodoStore` have them, plus the pure transcript assembly, echo filters and the cutting and merging of phrases (`SpeechSpansTests`) in `Services/Meetings/`, the call detector (`CallDetectorTests`: samples of who holds the sound, in seconds), the offers around a call (`CallOffersTests`) and the summary by Claude (`SummaryStoreTests`: the store with a fake writer, reading an answer, and the run with a shell script in place of `claude`), the rail order (`RailOrder`: how a saved order is read and how a drag moves an icon), the layout retype (`KeyboardLayout`) and the trackpad's edges (`EdgeGesturesTests` for the recogniser, `TrackpadStoreTests` for the store with a fake trackpad, levels, commands and haptics). The Agents tab's tests: the store (`ClaudeStoreTests`, `ClaudeRequestTests`: sessions, bb threads against a fake `BBConnecting`, requests, the unseen flag, replies), the plan hand-off (`ClaudeHandoffTests` for the pure route, commands, quoting and transcript tail, `ClaudeHandoffStoreTests` for the store with a fake runner and opener), the settings edit (`ClaudeSettingsEditTests`, with `ClaudeConnectionTests` for the file on disk) and the listener with the relay (`ClaudeListenerTests`). The To-Do tab's tests are `TodoStoreTests`: the 02:00 day, the days' arrows, the file, and reminders against a fake `ReminderPort` with a fixed `Calendar` and `now:`. The Dota 2 tab's are the store with a fake service (`DotaStoreTests`), the hero slots, their saving and the search by name (`DotaSettingsTests`), the HTTP client behind a `URLProtocol` (`DotaClientTests`) and a run against the real service on saved frames, skipped without `CYCLOP_DOTA_REPLAY` (`DotaServiceTests`; `docs/architecture.md`, "Dota"). Never start a `live` search or press Find Match: it queues a real Ranked game on the owner's account. The panel (notch, hover, rails, animation) is checked by eye by design, as the comment in `Package.swift` explains, so finish a UI change by telling the owner what to look at in the running app.

## Rules

- A new macOS permission or a new network request is the owner's call: ask first. `SECURITY.md` lists the current ones.
- The real `~/.claude/settings.json` is never edited by an agent: only the owner presses Connect to Claude. Tests use temporary files, and a run of the app that needs the connection sets `CYCLOP_CLAUDE_SETTINGS` to a throwaway project's settings file (`.claude/skills/run-cyclop/SKILL.md`).
- A tab's background work (poll, observer, timer) starts in `NotchViewModel.startBackground(of:)` and stops in `stopBackground(of:)`, so a tab switched off in Settings costs nothing.
- UI strings are keyed by their English text in both `Localizable.strings` tables; `ru.lproj` holds the translation.
- A comment is written in the language of the comments around it: English in most Swift files, Russian in `Scripts/`, `.github/`, `Package.swift` and the tests.
- Commit subjects are Russian and state the result: «Нарисованная чёлка открывается через 200 мс, а не через 300».
- The fork no longer merges upstream: a wanted upstream fix is cherry-picked by hand (`docs/adr/0001-fork-diverges-from-upstream.md`).
- A new or changed feature reaches GitHub with the README that describes it: before pushing, run `/update-readme` (the `update-readme` skill). The push gate `.claude/hooks/readme_gate.py` blocks `git push` while `drift.py gate` finds watched paths changed since the stamp.
- Bilingual docs change together: `README.md` with `README.ru.md`, `docs/architecture.md` with `docs/architecture.ru.md`. `docs/releases/*.md` are history and stay as they are.

## Where to look

- Why the window, hover and keyboard work the way they do: `docs/architecture.md`. Read the matching note before changing `Sources/Cyclop/Notch/`.
- Adding, removing or renaming a tab: `docs/agents/tabs.md`.
- Permissions, outgoing connections and what users are told about their data: `SECURITY.md`. Its file list is partial: the app's own files are the `Support.file(` and `Support.directory(` calls plus `ScreenshotVault`, and per-Mac state is in `UserDefaults`.

## Agent skills

### Issue tracker

Issues and specs live as local markdown files under `.scratch/<feature>/`. See `docs/agents/issue-tracker.md`.

### Triage labels

The five default roles (needs-triage, needs-info, ready-for-agent, ready-for-human, wontfix), recorded as a `Status:` line in each issue file. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `CONTEXT.md` at the repo root; ADRs go in `docs/adr/`, created with the first one. See `docs/agents/domain.md`.
