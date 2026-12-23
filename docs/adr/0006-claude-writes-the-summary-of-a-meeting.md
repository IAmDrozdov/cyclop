# Claude writes the summary of a meeting, when asked

Until 2026-12-23 nothing of a meeting left the Mac, and the summary was to come from a local model. That day the owner, shown two local summaries of a real call, chose Claude instead and chose to have it written only on a press of a button. So the text of one meeting goes to Anthropic each time the owner asks for its summary, and never otherwise. The sound still leaves nowhere.

Cyclop starts the owner's own `claude -p`, as it does for a plan ([ADR 0005](0005-an-approved-plan-can-go-on-in-a-new-session.md)), and opens no connection of its own. The model is Sonnet at medium effort: on a made-up call in Russian, Ukrainian and English it got every fact, name and task right in about 8 seconds, as Opus did.

## Considered Options

- Gemma 4 26B or E4B through llama.cpp: both ran on this Mac (39 s and 32 s for a 77-minute call) and built without Xcode, but cost 14.4 or 5.2 GB of disk and up to 18.3 or 6.4 GB of memory while writing, and the smaller one mixed up whose task was whose.
- Apple's on-device model: no Russian or Ukrainian.
- The Claude API with a key of Cyclop's own: a key to keep, a bill apart from the subscription and a connection the app opens itself.
- Writing the summary by itself after every transcript: rejected by the owner; it would also send every meeting without asking.

## Consequences

- Without Claude Code and a sign-in there is no summary; recording, transcript and search do not need it.
- Several sign-ins can live on one Mac (`~/.claude`, `~/.claude-*`). The window names the account, an organisation's comes first, and the last choice is kept.
- The prompt is adapted from Yogurt (MIT); its licence is in `Resources/Licenses`.
