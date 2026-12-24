# Glossary

**Owner** — the single person who uses dota-autoq and plays the games.

**Multi-app** — the owner's existing desktop utility app; it starts and stops sessions through dota-autoq's local API.

**Session** — one run of dota-autoq from "Find match" to a confirmed pick, a cancellation or a stop. At most one session exists at a time.

**Preset** — a named set of session settings: mode, hero list, pick timing, exhausted-list behaviour. v1 presets: `ranked`, `turbo`.

**Mode** — the Dota matchmaking mode a session queues for: Ranked or Turbo (Unranked All Pick optional).

**Queue** — the period between pressing Find Match and a match being found.

**Match found** — the Dota dialog asking every player to accept the match within a short timer.

**Accept** — confirming the match-found dialog. dota-autoq accepts; it never declines.

**Rehearsal** — a live session that stops short of accepting: at match found it puts the cursor on ACCEPT, says it is ready to click, and leaves the dialog to the owner.

**Requeue** — Dota returning an accepted player to the queue because another player did not accept.

**Cancel** — stopping a session while it is still in the queue. Not possible once a match is found.

**Max queue time** — the queue duration after which a session cancels itself.

**Draft** — the hero selection phase after all players load, including Ranked ban nominations.

**Ban nomination** — the Ranked-only window in which each player nominates one hero for a possible ban.

**Pick window** — the period in which the owner may pick a hero: the owner's turn in Ranked, the whole blind-pick phase in Turbo.

**Pick timing** — when inside the pick window dota-autoq acts: `early` (as soon as the window opens) or `late` (just before it closes).

**Safety margin** — seconds before the end of the pick window by which a `late` pick must start.

**Hero list** — the owner's ordered list of preferred heroes for a session.

**Active list** — the hero list in force at pick time, after overrides and defaults are applied.

**Override** — a change to the active list sent during a session, from Telegram or the multi-app.

**Last played hero** — the hero the owner had in the most recent game dota-autoq observed; the default when no hero list is given.

**Exhausted list** — every hero in the active list is banned, taken or unavailable.

**Random** — the Dota button that assigns a random hero and grants bonus gold.

**Confirmed pick** — a pick that the game's own state report shows as the owner's hero.

**Screen state** — what the Dota window currently shows, as recognised from a captured frame (e.g. main menu, queue, match found).

**Game state** — the match phase as reported by Dota Game State Integration (e.g. waiting for players, hero selection).

**Detector** — a rule that recognises one screen state or element in a frame.

**Region (ROI)** — a rectangle of the Dota window, in proportions of the window size, that a detector looks at.

**Display profile** — a combination of display, scale and Dota client language that a set of templates and regions is valid for. v1: `macbook_builtin_2x`, English client.

**Fixture** — a saved, labelled screenshot of a screen state used in automated tests.

**Replay** — running detectors over fixtures instead of the live screen.

**Frame source** — where a session's frames come from: the live Dota window, or a replay directory of saved frames.

**Dry run** — actuation that records the actions it is asked for without sending any input.

**Transition** — one change of session state, recorded with its time, what triggered it and the frame that showed it.

**Calibration** — the guided capture of fixtures for a display profile on the owner's Mac.

**Recover** — the session state entered when the screen state is unknown or an action is not confirmed; dota-autoq tries to get back to a known state and alerts the owner if it cannot.

**Human-only step** — work only the owner can do: granting macOS permissions, providing credentials, capturing fixtures, playing live test games.
