# dota-autoq lives in this repository and stays a program of its own

The Dota 2 tab was built on 2026-12-23 as a thin client of dota-autoq, a program with a folder of its own beside this one, and that task forbade porting, embedding or editing it. The same evening the folder was moved, the running service lost its files, and the first press of Find Match ended in an HTTP 500. On 2026-12-24 the owner had the program brought here, to `dota-autoq/`, and is fine with its code being public.

It is still a separate process that launchd starts, and Cyclop still only talks to it over `127.0.0.1`. macOS starves an ordinary app behind a full-screen game together with everything it starts: with Dota in front, reading one frame took such a process 390 to 710 ms and a LaunchAgent 90 to 120 ms. Screen Recording and Accessibility also stay with the service's Python, so Cyclop asks for neither.

## Considered Options

- Leaving the program outside, reached through a link at its old path: works until the next move.
- Running it inside Cyclop, or as its child: too slow behind the game to be sure of the match, and Cyclop would need both permissions.
- Rewriting it in Swift: the screen reading rests on OpenCV and 200 tests in Python, and the process would have to be separate all the same.

## Consequences

- One checkout holds both. `./Scripts/bundle.sh` does not touch the service: `uv run autoq install-agent` in `dota-autoq/` installs it, and again after a change to it or a move of the checkout. When the service does not answer or is broken, the tab shows that command with the path of the checkout it was built in.
- The service keeps its own rules, words, decisions and tests: `dota-autoq/CLAUDE.md`, `GLOSSARY.md`, `docs/adr/`, `uv run pytest`.
- The owner's screenshots of the game show other players, so they and the working notes (`.scratch/`) stay on the owner's Mac; the tests that read them are skipped without them. The four commits made before the move were not brought over.
