# Research: what each Dota 2 screen state looks like

Researched 2026-12-16, current patch 7.42a. Frames come from 2025–2026 YouTube videos (patches 7.39–7.42a) and were read with Apple Vision OCR. They live in `.scratch/web-frames/`, which is not committed. `sources.md` there maps every file to its video, time, resolution and window aspect. Web frames carry webcam overlays and come from Windows clients at 16:9 or 21:9. The owner's fixtures (ticket 05) replace them for the MacBook display profile.

Conventions in this note:
- A region is `(x, y, w, h)` in proportions of a **16:9** window, top-left origin, unless it says otherwise.
- Every region has an anchor: **C** (centre), **L** (left edge) or **R** (right edge). It converts to another aspect with the formulas in [Layout and aspect ratio](#layout-and-aspect-ratio).
- Text in quotes is the exact English string that Vision OCR read at confidence 1.00. Capitals are as on screen.

## Layout and aspect ratio

**The UI scales with the window height and keeps fixed horizontal anchors.** This was measured on the same screens at 16:9 (V2–V6) and 21:9 (V1):

| Element | 16:9 | 21:9 measured | 21:9 predicted | Anchor |
|---|---|---|---|---|
| "YOUR GAME IS READY" (y) | 0.351 | 0.351 | — | vertical: same |
| "YOUR GAME IS READY" (w) | 0.125 | 0.093 | 0.093 (×1.778/2.39) | C |
| STRENGTH header (x) | 0.068 | 0.179 | 0.179 | C |
| LOCK IN (x) | 0.703 | 0.650 | 0.651 | C |
| "BANNING PHASE - …" (x, w) | 0.229, 0.542 | 0.298, 0.404 | 0.298, 0.403 | C |
| HEROES in the top nav (x) | 0.221 | 0.164 | 0.164 | L |
| FINDING MATCH right edge | 0.942 | 0.957 | 0.957 | R |

y and h are the same at every aspect. For a window of aspect `a = W/H`, a 16:9 region `(x0, w0)` becomes:

| Anchor | x | w |
|---|---|---|
| C | `0.5 + (x0 − 0.5)·1.778/a` | `w0·1.778/a` |
| L | `x0·1.778/a` | `w0·1.778/a` |
| R | `1 − (1 − x0)·1.778/a` | `w0·1.778/a` |

At 16:10 (`a = 1.6`) the factor is 1.111: a centred element 0.4 W wide at 16:9 is 0.444 W wide at 16:10.

**What is anchored where:**
- **Centre (C):**
  - the match-found, accepted-waiting and requeue dialog;
  - the whole draft screen: timer, mode and phase labels, title, hero grid, right hero panel, LOCK IN and RANDOM, chat log;
  - the loading header.
- **Left (L):** the dashboard top nav (HEROES, ARMORY, WATCH, LEARN, ARCADE) and the profile panel.
- **Right (R):** the bottom-right corner of the dashboard. It holds PLAY DOTA, the queue panel, the minimised accepted-waiting box, RETURN TO GAME and DISCONNECT.

**Window size is not settled.** A notched MacBook gives a window of 1512×982 pt (aspect 1.54) when the game covers the camera area, or 1512×945 pt (exactly 16:10) when it is scaled below the camera. Both work with the formulas, but only the owner's fixture tells which one applies.

## Main menu

Images: `main_menu__1.png` (V6, 7.39, 16:9, clean), `main_menu_game_in_progress__1.png` (V5, 7.42a).

- **Top nav (L):** "HEROES", "ARMORY", "WATCH", "LEARN", "ARCADE" at y 0.020. HEROES sits at x 0.219.
- **Bottom right (R):** "PLAY DOTA" at (0.840, 0.945, 0.089, 0.026).
- **Elsewhere:** the left profile panel ("Main Menu" under the player name), news tiles on the right and the party chat input at the bottom centre.
- **Confused with queue searching:** while searching, the same corner shows the queue panel instead of PLAY DOTA.
- **Confused with a game in progress:** the corner shows "DISCONNECT ✕" (y 0.883), a green "RETURN TO GAME" (0.811, 0.932, 0.144, 0.024) and a red "Leaving this match will result in negative consequences" (y 0.971).
- **Detector:** OCR on an R region of about (0.76, 0.86, 0.22, 0.13). "PLAY DOTA" means MAIN_MENU, "FINDING MATCH" means QUEUE_SEARCHING and "RETURN TO GAME" means a game is in progress. One region tells apart three states. Text beats a template here because the button art changes with events.

## Main menu with a news popup

Image: `main_menu_news_popup__1.png` (V1, 7.41c, 21:9). A TI 2026 news article is open over the dashboard while the player searches.

- **What is on screen:** a large centred article panel (21:9: x 0.36–0.64, y 0.17–0.70). It has a title image ("The International") and long body text. The dashboard stays visible around it, and the bottom-right queue panel stays visible and readable.
- **Event pages** (`queue_searching__3.png`, an Oracle event page) are dashboard pages, not modals. They also keep the corner panel.
- **Detector:** do not detect the popup as such. The corner region from [Main menu](#main-menu) still classifies the state. Only an action that clicks in the centre (opening the play panel) needs to close the article first, with Esc, and the closing step is checked by the next observed state.
- **Gap:** the article's close button was not captured.

## Play panel (Ranked, Turbo) and role selection

Image: `popup_low_priority__1.png` (V7, 7.39e). The frame is a crop of an inset play panel, so its coordinates are relative to the panel, not the window.

- **What is on screen:** the header "UNRANKED" with a ▶ arrow to the next page. The arrow presumably leads to the Ranked page.
- **Below the header:**
  - checkbox tiles "ALL PICK" and "TURBO";
  - "SHOW ALL MODES" (SINGLE DRAFT, RANDOM DRAFT, ABILITY DRAFT);
  - "NEW PLAYER MODE";
  - "SELECT LANGUAGE" and the region;
  - a green "FIND MATCH" button at the bottom.
- **Ranked vs Turbo:** Turbo is a tile on the Unranked page. Ranked is a separate page, which was **not found** in any 2025–2026 frame. Role selection was not found either.
- **Role rules** come from text only:
  - Ranked solo players must pick at least one high-demand role or spend a Role Queue game (Valve update notes 2026-07-01, via the [dota2.com patch-notes datafeed](https://www.dota2.com/datafeed/patchnotes)).
  - Settings → GAME has "Strict Solo Role Queue Matchmaking" (`settings_bring_to_front__1.png`).
- **Detector:** OCR on the panel header ("UNRANKED", presumably "RANKED") and on the "FIND MATCH" text.
- **Settled by fixtures:** the panel position in the window and the role-icon layout.

## Queue searching

Images: `queue_searching__1.png` (V5, Ranked, 7.42a), `queue_searching__2.png` (V1, Turbo, 21:9), `queue_searching__3.png` (V5, event page open).

- **Bottom-right panel (R), two lines:**
  - Line 1 at y 0.915 names the queue: "RANKED MATCH / ALL PICK / US WEST, US EAST" (0.767, 0.915, 0.173, 0.016) or "NORMAL MATCH / TURBO / EUROPE EAST" (0.782, 0.915, 0.158, 0.016). The elapsed time ("0:40") sits at x 0.952.
  - Line 2: "FINDING MATCH" (0.814, 0.948, 0.128, 0.023) with a red ✕ cancel button to its right.
- **Profile panel:** the left profile panel says "Finding A Match".
- **Ranked vs Turbo:** line 1 says "RANKED MATCH / ALL PICK" or "NORMAL MATCH / TURBO". This lets the daemon check that the right mode was queued.
- **Confused with queue confirming:** about one second before the dialog, line 2 changes to "CONFIRMING MATCH" (0.779, 0.948, 0.163, 0.024) in the same place (`queue_confirming__1.png`, `queue_confirming__2.png`).
  - Players report the client getting stuck on "CONFIRMING MATCH" with no dialog ([esports.gg](https://esports.gg/guides/dota-2/confirming-match-how-to-fix/), [hawk.live](https://hawk.live/posts/dota-2-confirming-match-bug)).
  - Treat it as part of searching and let the stall timeout handle a hang.
- **Detector:** OCR on the corner region, with "FINDING MATCH" or "CONFIRMING MATCH" in line 2 and the mode words in line 1. Text survives event-page backgrounds; a template does not.

## Match found

Images: `match_found__1.png` (V1, Turbo, 21:9, no overlay on the dialog), `match_found__2.png` (V5, Ranked, cursor on ACCEPT), `match_found__3.png` (V2, Turbo).

**What is on screen.** A centred dialog over a dimmed dashboard, with a green glow and particles around its edge.

| Element | Region (16:9, C) | Text |
|---|---|---|
| Dialog box | (0.30, 0.334, 0.40, 0.24) | — |
| Title | (0.438, 0.351, 0.125, 0.026) | "YOUR GAME IS READY" |
| Mode | (0.46, 0.381, 0.08, 0.03) | "TURBO" or "ALL PICK" |
| ACCEPT button | (0.417, 0.446, 0.166, 0.057), centre (0.500, 0.474) | "ACCEPT" |
| Decline link | (0.619, 0.553, 0.071, 0.019) | "ⓘ Decline Match" |

At 16:10 the ACCEPT button spans x 0.407–0.593, at the same y. Its size is about 0.29 H × 0.057 H at every aspect.

**Answers to the brief:**
- **Where Accept is:** a large button in the dialog's centre, just below the mode name. Decline is a small separate link in the dialog's bottom-right corner, well away from Accept.
- **The accept timer is about 40 s, with no visible countdown.** In V2, Ep. 039 (7.41f, a declined game):
  - the dialog appeared at 1:09;
  - "WAITING FOR PLAYERS … 9 / 10 ACCEPTED" showed from 1:13;
  - "Returning to matchmaking..." appeared at 1:49–1:50.

  This matches the 40 s countdown in [teamsmurf](https://teamsmurf.com/?p=16417) (2026). The 30 s figure in another teamsmurf article does not match. No 2026 frame shows digits or a ring on the dialog.
- **The dialog does not cover the window:** the dashboard stays visible, dimmed, around it.

**Ranked vs Turbo.** The mode line says "TURBO" for Turbo and "ALL PICK" for Ranked. The word "RANKED" does not appear in the dialog; the bottom-right line 1 carries it.

**ACCEPT colour.** The button is dark teal normally and bright green under the cursor (`match_found__2.png`). A pixel probe must accept both, or the cursor must be parked elsewhere before probing.

**Confused with accepted waiting.** It is the same frame with another title. The title text separates them.

**Detector:**
- OCR "YOUR GAME IS READY" in a C region of about (0.35, 0.32, 0.30, 0.10).
- Then click the centre of the ACCEPT region.
- A template of the button only confirms the click target.
- Pin Vision's recognition language to en-US: with automatic detection, "ACCEPT" was read once as Cyrillic "АССЕРТ".

## Accepted waiting

Images: `accepted_waiting__1.png` (V1, "8 / 10 ACCEPTED"), `accepted_waiting__3.png` (V2, "9 / 10 ACCEPTED"), `accepted_waiting__2.png` (V5, minimised).

- **Centred dialog:**
  - title "WAITING FOR PLAYERS" (0.436, 0.354, 0.128, 0.021);
  - the mode below it at y 0.382;
  - a row of 10 person boxes, green when that player has accepted and grey otherwise;
  - "N / 10 ACCEPTED" at (0.581, 0.527, 0.102, 0.021).
- **Minimise:** an icon (⤡) at the dialog's top-right minimises it. The minimised box sits in the bottom-right corner (R) as "6/10 ACCEPTED" at (0.828, 0.879, 0.101, 0.028).
- **Detector:** OCR "WAITING FOR PLAYERS" in the centre region, or "ACCEPTED" in the corner region. The count gives progress for the report.
- **Gap:** it is unclear whether the dialog minimises by itself. In V5 the minimised box appears one second after the click on ACCEPT.

## Requeued

Images: `requeued__1.png`, `requeued__2.png` (V2, 7.41f).

- **What happens:** when someone does not accept, the waiting dialog's body changes to "Returning to matchmaking..." at (0.408, 0.466, 0.185, 0.042, C). The title still says "WAITING FOR PLAYERS".
- **Timing:** about one second later the dashboard shows "FINDING MATCH" in the corner again. Players who accepted are requeued automatically.
- **The player who failed to accept** gets a queue cooldown and a behaviour-score hit ([teamsmurf](https://teamsmurf.com/dota-2-match-decline-draft-leave-penalties/)).
- **Detector:** the text is on screen for only about a second, so the state machine should not depend on catching it. The GLOSSARY transition (accepted waiting, then queue searching) is the reliable signal. Seeing the text speeds up detection only.

## Penalty or cooldown message

**Not captured.**

- **Low-priority text** (`popup_low_priority__1.png`): red text above FIND MATCH in the play panel reads "You will only be able to match in the low priority matchmaking pool due to abandoning games or receiving excessive reports. Victories remaining: 2".
- **Matchmaking ban text, second-hand:** [Dotesports](https://dotesports.com/?p=1173171) describes a notice over the Find Match button. It says matchmaking is disabled for "excessive reports, failing to ready-up, or abandoning".
- **Short cooldowns:** Steam Community threads from 2017–2021 report 10–20 minute cooldowns after failing to ready up, and 24 hours after repeated failures. Abandoning a low-priority game gives a 20-minute matchmaking ban ([Dota 2 wiki, Low Priority](https://dota2.fandom.com/wiki/Low_Priority)).
- **Detector:** OCR the area just above FIND MATCH in the play panel. Any text containing "low priority", "disabled", "abandon" or "Victories remaining" ends the session as a failure with the text in the report.

## Loading

Image: `loading__1.png` (V3, 7.41f).

- **What is on screen:**
  - "PLAYERS CONNECTING..." at the top centre, (0.430, 0.023, 0.141, 0.026, C);
  - a countdown below it ("0:36") at y 0.059;
  - the ten player names in a row at y 0.08;
  - the draft background, dark;
  - the allies chat input at the bottom ("To (Allies): Type here to chat.").
- **Detector:** GSI is the primary signal: `map.game_state` reports `WAIT_FOR_PLAYERS_TO_LOAD` (see the landscape note). The OCR text is a fallback.

## Ban nomination

Images: `ban_nomination__1.png` (V3, Turbo, 16:9), `ban_nomination__2.png` (V1, Turbo, 21:9).

**Top centre strip (C):**

| Element | Region (16:9) | Text |
|---|---|---|
| Timer box | (0.469, 0.013, 0.061, 0.050) | — |
| Mode | y 0.059 | "TURBO" or "ALL PICK" |
| Phase | (0.480, 0.088, 0.041, 0.013) | "BAN PHASE" |
| Title | (0.229, 0.133, 0.542, 0.037) | "BANNING PHASE - YOU MAY NOMINATE ONE HERO FOR BANNING." |

**Right hero panel:** "NOMINATE A HERO FOR BANNING" at (0.711, 0.579), or the selected hero with a red "BAN" button.

**Turbo vs Ranked.**
- In Turbo the ban phase lasts about 10 s, bans apply at once, and the chat logs "<Hero> has been Banned.".
- In Ranked All Pick, all ten players get 15 s to vote. Each vote then has a 50% chance to succeed, and the system tops up to 16 bans in total ([Dota 2 wiki, Game modes](https://dota2.fandom.com/wiki/Game_modes)).
- No Ranked ban frame was captured. The title text is presumably the same.

**Detector:** OCR "BAN PHASE" under the timer. GSI reports `HERO_SELECTION` for both ban and pick, so only the screen tells them apart.

## Draft: layout, Pick, Random, timer and search

Images: `draft_my_turn__1.png` and `draft_my_turn__2.png` (V5, Ranked, 7.42a), `draft_my_turn__3.png` (V4, unranked All Pick), `turbo_draft_start__1.png` (V3, Turbo), `draft_hero_selected__1.png` (V5).

**Draft screen (16:9, all C):**

| Element | Region | Text / notes |
|---|---|---|
| Pick timer | (0.469, 0.013, 0.061, 0.050) | digits, e.g. "0:42" |
| Mode label | (0.46, 0.055, 0.08, 0.03) | "ALL PICK" / "TURBO" / "STRATEGY TIME" |
| Phase label | (0.46, 0.082, 0.08, 0.025) | "BAN PHASE" / "PICK PHASE" with round pips |
| Player cards | y 0.07–0.11 across the top | Ranked adds the rank ("Archon III") and the assigned role (Safe Lane, Mid Lane, Off Lane, Support, Hard Support) |
| Title | (0.25, 0.128, 0.50, 0.045) | see the states below |
| Attribute headers | y 0.170 | "STRENGTH", "AGILITY", "INTELLIGENCE", "UNIVERSAL" |
| Hero grid | (0.068, 0.19, 0.607, 0.46) | four attribute columns of portraits |
| Right panel, hero name | (0.719, 0.170, 0.160, 0.040) | "CHOOSE YOUR HERO" when empty, else the hero's name |
| LOCK IN (Pick) | (0.700, 0.735, 0.140, 0.060) | "LOCK IN" over the hero name; greyed until a hero is selected |
| RANDOM | (0.847, 0.735, 0.048, 0.060) | dice icon, "RANDOM" label at y 0.780 |
| Filter row | y 0.744, left of LOCK IN | "SORT: Attributes", TYPE, COMPLEXITY, TAGS, GUILD, STICKERS, TICKETS |
| Chat log | (0.437, 0.80, 0.20, 0.14) | "<Hero> has been Banned.", "<Hero> was chosen by both teams!" |
| Dota Plus panel | (0.243, 0.817, 0.10, 0.09) | see [Popups](#popups) |

**Pick, Random and timer:**
- The Pick button is labelled "LOCK IN".
- Random's tooltip: "Randomly picks from a pool of heroes you frequently play. In some game modes, grants a free Faerie Fire and Mango."
- The pick timer is the single box at the top centre. Its digits are large, so OCR reads them reliably.

**Search box: none is visible in 2025–2026 frames.** Valve's 7.00 hero-selection page ([dota2.com/700/pregame](https://www.dota2.com/700/pregame), December 2016) says you can "type a name to quickly locate a specific hero". Players' threads from 2015 describe typing to highlight a hero. It is not verified whether typing in 2026 filters the grid, dims the others or only highlights a match. It is also not verified where the typed text shows. Ticket 05's "draft search typed" fixture settles this.

**Selected-hero check:** the right panel's hero name and the hero name under "LOCK IN" both name the hero that would be locked in. OCR on either verifies a click on a grid portrait before LOCK IN is pressed (`draft_hero_selected__1.png`).

## Draft my turn and draft not my turn

Images: `draft_my_turn__1.png`, `draft_my_turn__2.png`, `draft_my_turn__3.png`, `draft_not_my_turn__1.png` (V5 8:16).

**Ranked All Pick has no per-player turn** ([Dota 2 wiki, Game modes](https://dota2.fandom.com/wiki/Game_modes)):
- Picks run in three rounds of 25 s, 25 s and 20 s. In rounds 1 and 2 two players from each team pick, in round 3 one.
- Any teammate can fill the round's slots.
- Picks stay hidden until the round ends. A hero chosen by both teams is banned, and the round restarts ("Mirana was chosen by both teams!" in the chat).
- Only first-round players may random, and not in the last 10 s.

**The title says what the team may do now:**
- "SELECT TWO HEROES FOR YOUR TEAM": two slots are open this round (0.344, 0.137, 0.311, 0.026).
- "SELECT ONE MORE HERO FOR YOUR TEAM": one slot is open (0.323, 0.137, 0.353, 0.026).
- "WAITING ON DIRE": not my turn; the team's slots are full and the other team is still picking (0.427, 0.137, 0.147, 0.026). It is presumably "WAITING ON RADIANT" for a Dire player.

Unranked All Pick (V4) uses the same titles and rounds.

**Detector:**
- My turn: OCR of the title begins with "SELECT", and the right panel has not yet locked a hero for me. The sequence "PICK PHASE", then my hero in the right panel, then "ENTERING BATTLE AS" confirms the pick.
- Not my turn: the title begins with "WAITING ON".

## Turbo draft (start, last 5 s)

Images: `turbo_draft_start__1.png` (V3, 7.41f), `draft_hero_picked__1.png` (V3).

- **Title:** "CHOOSE YOUR HERO" (0.414, 0.137, 0.172, 0.026). Every player picks at once, and picks are blind ([Hotspawn](https://www.hotspawn.com/dota2/news/what-is-turbo-mode-in-dota)). There is no "SELECT … FOR YOUR TEAM" round text.
- **Timer:** the wiki gives 30 s ([Turbo](https://dota2.fandom.com/wiki/Turbo)). In V3 (7.41f, 2026-11) the timer read 0:43 two seconds after the ten-second ban phase ended, so the 2026 pick window is about 45 s.
- **Last 5 s:** not captured. The timer region and digits are the same, so OCR of "0:05" … "0:00" in the timer box detects it.

## Draft hero unavailable (banned, taken)

Image: `draft_hero_unavailable__1.png` (V1, Turbo, Sniper banned).

- **Banned:** the portrait in the grid carries a red diagonal slash. The right panel shows the hero with "Hero Banned" across the portrait (OCR read "Hero Panned"). LOCK IN stays greyed.
- **Detector for banned:**
  - fuzzy OCR "Hero Banned" in the right panel (C, about (0.66, 0.43, 0.20, 0.06) at 16:9);
  - a pixel probe for LOCK IN's greyed state as a cross-check.
- **Taken:** not captured.
  - In Ranked All Pick a teammate's pick shows in their player card.
  - An enemy's same-round pick is hidden until the round ends, and then the hero is banned for both.
  - The likely look is the same greyed portrait. A fixture must confirm it.

## Draft hero picked

Images: `draft_hero_picked__1.png` (V3, Turbo), `draft_hero_picked__2.png` (V5, Ranked).

- **What is on screen:**
  - "ENTERING BATTLE AS" at top left, (0.094, 0.119, 0.098, 0.021), over the hero name;
  - tabs "STRATEGY / LOADOUT / WORLD & INTERFACE / GUIDES" at y 0.124;
  - "STRATEGY MAP", "CHOOSE YOUR LANE" and a starting-items panel.
- **Timer and labels:** the timer keeps running. The phase label still says "PICK PHASE" until strategy time begins.
- **Anchor:** only 16:9 frames exist, so the anchor of this layout is not measured.
- **Detector:** OCR "ENTERING BATTLE AS". Combined with the hero name, it is the verification step for a pick.

## Strategy time

Image: `strategy_time__1.png` (V4, 7.41f).

- **What is on screen:** the mode label slot reads "STRATEGY TIME" at (0.462, 0.062, 0.074, 0.021, C). The rest is the picked layout.
- **Duration:** 30 s in the wiki. It is longer by 15, 10 or 5 s in the first, second or third week after a numbered patch ([dota2.com, 7.36](https://www.dota2.com/patches/7.36)).
- **Detector:** GSI `STRATEGY_TIME` is primary; OCR is a fallback.

## Popups

- **Event:** `queue_searching__3.png` (an event page) and `main_menu_news_popup__1.png` (a news article). Both are dashboard pages, not modal dialogs. A true modal event splash at login was not captured.
- **Dota Plus:** `popup_dota_plus__1.png` (V2, during the draft).
  - The upsell is an inline panel, not a modal: "+ FRIENDS AND FOES / Identify good allies and bad counters in real time. / AVAILABLE IN DOTA PLUS" at (0.243, 0.817).
  - It does not block anything. A detector should ignore it.
- **Reconnect:** `main_menu_game_in_progress__1.png`. The client shows the dashboard with "RETURN TO GAME" and "DISCONNECT" in the corner (see [Main menu](#main-menu)). A separate reconnect modal was not captured.
- **Low priority:** `popup_low_priority__1.png`; see [Penalty or cooldown message](#penalty-or-cooldown-message).
  - Low priority limits matchmaking to a separate pool until the stated number of wins ([Steam Support](https://help.steampowered.com/en/faqs/view/0438-BAAC-F9CE-BA22), [Dota 2 wiki](https://dota2.fandom.com/wiki/Low_Priority)).

## Steam overlay toast

**Not captured.** The game chooses where Steam overlay notifications appear, through `SetOverlayNotificationPosition` (any corner, default bottom-right) plus an inset ([Steamworks API, Facepunch wiki](https://wiki.facepunch.com/steamworks/SteamUtils.SetOverlayNotificationInset)). Dota's setting was not found.

If Dota keeps the default, a toast covers the same bottom-right corner as the queue panel. In that case:
- detectors for that corner must tolerate a few seconds of occlusion;
- they must not treat a missing "FINDING MATCH" as a cancelled queue until debounce runs out.

## Bring Dota to front when match found

The setting still exists under a new name. Settings → GAME → section "WINDOW FOCUS" holds four checkboxes (`settings_bring_to_front__1.png`, V8, 2026-04-05, 7.41):
- "Bring Dota to the foreground on match found"
- "Bring Dota to the foreground for pick phase and game start"
- "Bring Dota to the foreground when unpaused"
- "Bring Dota to the foreground for ready checks"

The old label "Bring Dota 2 to front when match found" survives in older guides ([tsunamishadow](https://tsunamishadow.github.io/bonusheroes/dotasettings.html), undated). The spec's display profile should use the new label. It is not verified whether the setting raises the window on macOS.

## Implications for detectors

1. **Define regions by anchor and height, not by a fixed proportion of the width.**
   - The current `Region(x, y, w, h)` is right for exactly one aspect.
   - Either calibration converts every region to the active display profile with the formulas above, or `Region` gains an anchor (C, L or R) and stores x and w in height units.
   - The second way keeps one set of regions valid across 16:9 web frames, the 16:10 MacBook and a notched 1.54 window.
2. **OCR text anchors carry almost every state.**
   - Each state has a unique English string at a fixed place, and Vision read all of them at confidence 1.00 on 1080p and 4K frames.
   - Pin the recognition language to en-US and turn off language correction.
   - Match with normalised fuzzy compare: noise seen includes "Hero Panned", "ACHOOSE YOUR LANE" and pips after "PICK PHASE •".
   - Templates are needed only for the click targets (ACCEPT, LOCK IN, RANDOM, hero portraits). Pixel probes suit enabled versus greyed buttons.
3. **Three small regions classify the whole flow, so OCR stays cheap:**
   - the bottom-right corner (R), for menu, searching, confirming, minimised waiting and in-game;
   - the centre band at y 0.32–0.58 (C), for match found, accepted waiting and requeue;
   - the top-centre strip at y 0–0.18 (C), for loading, ban or pick phase, the timer, the title and strategy time.
4. **The flow moves fast:**
   - "CONFIRMING MATCH" lasts about one second;
   - "Returning to matchmaking..." about one second;
   - the dialog appears within a second of "CONFIRMING MATCH".

   Capture at no less than 2 frames per second. Debounce across 2–3 frames. Use transitions (waiting, then searching) rather than one-frame texts as the evidence.
5. **"My turn" in Ranked is a team round, not a personal turn.**
   - The title's "SELECT …" means slots are open, and a teammate may fill them first.
   - Read the title together with the right panel. Verify the pick through "ENTERING BATTLE AS" plus the hero name.
   - Respect the Random rules: first round only, and not in the last 10 s.
6. **GSI from loading onward** gives `HERO_SELECTION` and `STRATEGY_TIME`. It does not separate ban from pick or tell whose turn it is. The screen stays necessary for the draft.
7. **Hover changes colours** (ACCEPT turns bright green). Park the cursor outside the probed region, or probe colours that hold in both states.

## What only the owner's fixtures can settle

- The Ranked page of the play panel, role selection, and where FIND MATCH sits in the window.
- The real window size and aspect on the MacBook (notch handling), and Retina pixel density for OCR text height and template scale.
- Whether the accepted-waiting dialog minimises by itself, and whether the match-found dialog shows any countdown visual.
- How typing a hero name behaves in the draft (filter, highlight or nothing), and where the typed text shows.
- The penalty or cooldown message text and where it appears.
- A modal event splash, a reconnect modal and a Steam overlay toast: whether each appears and where.
- The Turbo draft in the last 5 s, and what timing out does (an automatic random?).
- What a hero taken by a teammate looks like.
- The Ranked ban phase, to confirm that its text matches Turbo's.
- Whether the macOS client renders the same Panorama layout and fonts, and whether "Bring Dota to the foreground on match found" works on macOS.

## Owner screenshots (2026-12-17): what changed

From the owner's client (`fixtures/macbook_builtin_2x/owner_screenshots`, details in ticket 03):

- The 1512×982 pt MacBook window draws a 16:10 picture letterboxed with black bars top and bottom, not a 1.54 picture. Regions go inside the content box.
- With Dota Plus, ACCEPT is at (0.498, 0.367), not (0.500, 0.474): the "Predicted match quality" panel sits under it, and a QUEUE AGAIN decline control below that at y ≈ 0.59.
- The play panel is a right-column accordion (RANKED expanded by default; UNRANKED holds the ALL PICK and TURBO tick tiles); FIND MATCH sits where PLAY DOTA was.
- The queue corner reads "RANKED MATCH / ALL PICK / REGIONS: 3", then FINDING MATCH with a red ✕ cancel to its right.

