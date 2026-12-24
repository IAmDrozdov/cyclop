# dota-autoq

macOS daemon that starts a Dota 2 search, accepts the match, picks a hero from the owner's priority list and reports to Telegram. Cyclop's Dota 2 tab (the "multi-app" of these docs) triggers it through a local HTTP API. This folder is part of Cyclop's public repository: run the commands from here, and commit by Cyclop's rules (`../CLAUDE.md`). `.scratch/` and `fixtures/macbook_builtin_2x/` are not in git.

Current feature: `.scratch/autoq-v1/spec.md`. Background research with sources: `docs/research/dota-automation-landscape.md`.

## Hard rules

- Read the game only through the screen and Dota GSI. Never read process memory, never use Game Coordinator clients, never modify Dota files except the GSI config (and, later, the hero grid with a backup). See `docs/adr/0001-screen-and-gsi-only.md`.
- Never decline a found match. A session can be cancelled only while queueing. See `docs/adr/0003-never-decline.md`.
- Runtime decisions are deterministic. LLM vision is allowed only offline (labelling) and in RECOVER. See `docs/adr/0004-deterministic-runtime-perception.md`.
- Act only on a debounced state; verify every action by the next observed state.
- No automated test may need a running Dota client. Live checks are human-run acceptance steps listed in tickets.

## Working style

- Work autonomously. Take defaults from the spec; do not stop to ask the owner. Record a non-obvious choice in the ticket you are working on, or as an ADR if it meets the ADR bar.
- Use the terms in `GLOSSARY.md` in code, tests and tickets.
- Human-only steps (macOS permissions, Telegram token, screenshot capture, live games) never block the work: finish everything else and end with a short checklist of what the owner must do.

## Stack and commands

- Python 3.15, managed with `uv`; pyobjc (ScreenCaptureKit, Vision, Quartz), OpenCV, FastAPI, aiogram 3, pytest.
- `uv sync` — install
- `uv run pytest` — all automated tests
- `uv run mypy` — typecheck (strict); `uv run ruff check src tests` — lint
- `../Scripts/heroes.py` — update `src/autoq/heroes.json` and Cyclop's portraits when Dota gets a new hero
- `uv run autoq --help` — CLI (daemon, start, stop, status, calibrate, replay, install-gsi, label)
- `uv run autoq daemon`, then `uv run autoq start turbo --source replay:fixtures/synthetic/turbo_queue` — a session over synthetic frames with dry-run input
- `uv run autoq start turbo --source live:.scratch/live-frames --rehearsal` — a live session on the real Dota window that stops at match found and clicks nothing after it; frames land in `.scratch/live-frames/<timestamp>/` (gitignored)
- Without `--rehearsal` the same command accepts the match for real; the owner must have asked for it
- `uv run autoq install-agent` — run the daemon as a macOS service, and restart it on new code; log: `~/Library/Logs/autoq/daemon.log`. A daemon started from bb or a terminal is starved while Dota is in front

## Agent skills

### Issue tracker

Local markdown files under `.scratch/`. See `docs/agents/issue-tracker.md`.

### Triage labels

Default vocabulary: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`, plus `done` for finished local tickets. See `docs/agents/triage-labels.md`.

### Domain docs

Single context: `GLOSSARY.md` at the repo root, ADRs in `docs/adr/`. See `docs/agents/domain.md`.
