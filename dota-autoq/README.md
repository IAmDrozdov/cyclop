# dota-autoq

The service behind Cyclop's Dota 2 tab: it queues Dota 2, accepts the match and picks a hero from your list. Late pick timing, Telegram updates and Game State Integration are planned (`.scratch/autoq-v1/issues/`). Cyclop is the "multi-app" of these docs.

It lives in Cyclop's repository but runs as a program of its own, for the reasons in [ADR 0007 of Cyclop](../docs/adr/0007-dota-autoq-lives-in-this-repository.md). `.scratch/` and `fixtures/macbook_builtin_2x/` exist only on the owner's Mac.

Built with Matt Pocock's skills (`npx skills add mattpocock/skills`). Project setup is already done: `CLAUDE.md` holds the agent rules and the `## Agent skills` block, `docs/agents/` holds the tracker, label and domain-doc conventions. You don't need `/setup-matt-pocock-skills`; if you run it, pick local markdown and it updates the block in place.

## Where things are

| Path | What |
|---|---|
| `CLAUDE.md` | Agent rules, stack, commands, skills config |
| `GLOSSARY.md` | Domain terms |
| `docs/adr/` | Architecture decisions |
| `docs/research/` | Cited research (Dota rules, macOS, prior art) |
| `.scratch/autoq-v1/spec.md` | v1 spec |
| `.scratch/autoq-v1/issues/` | v1 tickets 01–13, in dependency order |
| `src/autoq/` | The daemon, its API and the `autoq` CLI |
| `tests/` | Automated tests (no Dota client, no network) |
| `fixtures/` | Replay frames per display profile: `synthetic`, and the owner's own screens, which stay out of git |

## Working with the skills

- Build: `/implement` on a ticket (e.g. `.scratch/autoq-v1/issues/01-walking-skeleton.md`), or `/implement-spec` on `.scratch/autoq-v1/spec.md` for the whole feature.
- Add a task: `/to-tickets`, or copy the template from `docs/agents/issue-tracker.md` into the next free number.
- New feature: `/grill-with-docs` or `/grill-me` → `/to-spec` → `/to-tickets`.
- Review and ship: `/code-review`, `/pr`.

## Owner-only steps for v1

1. In this folder run `uv run autoq install-agent`, allow Python under Screen Recording and Accessibility when macOS asks, then run it again. The daemon must run as this service: started from an app, it is slowed down several times while Dota is in front.
2. In Steam, Dota's launch options must start with `/usr/bin/env SDL_MAC_USE_GCMOUSE=0 %command%`, or Dota ignores the program's clicks. Later, add the option printed by `autoq install-gsi`.
3. Set `TELEGRAM_BOT_TOKEN` and `TELEGRAM_CHAT_ID`.
4. In Dota: English client, borderless window, "Bring Dota to the foreground on match found" on (Settings → Game → Window focus).
5. Capture fixtures with `autoq calibrate` (ticket 05).
6. Play the live acceptance games (ticket 13).

A hero is found by typing the start of his name on the hero grid, so one who is not on the grid Dota shows (a custom grid can hide some: "N HEROES NOT VISIBLE") counts as unavailable.
