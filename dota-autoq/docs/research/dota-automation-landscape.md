# Research: automating Dota 2 queue, accept and pick on macOS

Researched 2026-12-04. Game rules and timers change with patches; re-check in the client (ticket 03).

## Findings

**No ready-made tool covers the whole flow on macOS.** Pieces exist separately:

| Project | What it does | Relevance |
|---|---|---|
| [Dota2GameAccepter_python](https://github.com/Eberer/Dota2GameAccepter_python), [MOBAGameAccepter_python](https://github.com/shkippppper/MOBAGameAccepter_python) | Template-match the Accept button and click it | Same accept approach; relies on Dota's "Bring Dota 2 to front when match found" |
| [CS2-Auto-Accept](https://www.github.com/Walkoud/CS2-Auto-Accept) | Auto-accept for CS2, claims any resolution | Resolution-independent matching |
| [CSAuto](https://github.com/MurkyYT/CSAuto) | CS2 companion: auto-accept, auto-buy | Feature reference |
| [heropicker](https://github.com/lnsoso/heropicker), [ow-picker](https://github.com/ucarno/ow-picker) | Overwatch auto-pick by screen recognition; heropicker is 1920×1080 only | Same pick pattern; resolution lock-in to avoid |
| GSI libraries: [Dota2GSI (C#)](https://awesome.ecosyste.ms/projects/github.com%2Fantonpup%2Fdota2gsi), [dota2-gsi (Kotlin)](https://github.com/MrBean355/dota2-gsi/wiki/Library-Guide), [dota-gsi (Rust)](https://docs.rs/crate/dota-gsi/0.2.1/source/src/components/mod.rs) | Receive Dota's Game State Integration JSON | Payload schema reference |
| [node-dota2](https://github.com/niko150/node-dota2) | Game Coordinator client library | Rejected: separate client, easily detected, can't drive the running game |

**Game State Integration.** Dota posts JSON to a local endpoint once a cfg file exists in `game/dota/cfg/gamestate_integration/` and the `-gamestateintegration` launch option is set ([setup guide](https://github-wiki-see.page/m/MrBean355/dota2-gsi/wiki/Dota-2-Setup)). On macOS the Dota install is under `~/Library/Application Support/Steam/steamapps/common/dota 2 beta/`. Reported match states include `WAIT_FOR_PLAYERS_TO_LOAD`, `HERO_SELECTION`, `STRATEGY_TIME`, `PRE_GAME` ([Overwolf docs](https://dev.overwolf.com/ow-native/live-game-data-gep/supported-games/dota-2)). GSI says nothing about menus or the queue.

**Accept and penalties.** The match-found timer is reported as 30 s by one source and 40 s by another ([1](https://teamsmurf.com/?p=16563), [2](https://teamsmurf.com/?p=16417)). Not accepting counts as declining: queue cooldown plus a behaviour-score hit ([source](https://teamsmurf.com/dota-2-match-decline-draft-leave-penalties/)). Abandoning a matchmaking game leads to Low Priority: Single Draft only until a number of games are won ([Steam Support](https://help.steampowered.com/en/faqs/view/0438-BAAC-F9CE-BA22)).

**Ranked draft.** Players pick positions before searching and get one assigned ([Hotspawn](https://www.hotspawn.com/dota2/news/dota-2-ranking-system)). All ten players nominate one hero for a ~30 s ban phase; on timeout the game may nominate for you. Picks get ~30 s per player; a timeout assigns a random hero without bonus gold, while pressing Random grants bonus gold ([source](https://teamsmurf.com/?p=16563)).

**Turbo draft.** Bans apply immediately and the ~30 s pick phase is blind ([Hotspawn](https://www.hotspawn.com/dota2/news/what-is-turbo-mode-in-dota)).

**Hero grid file.** Custom grids live in `~/Library/Application Support/Steam/userdata/<steam_id>/570/remote/cfg/hero_grid_config.json` on macOS ([dota-grid-cli](https://www.npmjs.org/package/dota-grid-cli)).

**Ban risk.** Valve banned over 40,000 accounts that used software reading information hidden by the client ([PC Gamer](https://www.pcgamer.com/valve-lured-40000-dota-cheaters-into-a-trap-before-banning-them-in-one-day)) and tightened its stance on scripts in 2023–24 ([Strafe](https://www.strafe.com/news/read/smurfs-scripts-and-now-ai-as-valves-rage-against-dota-2-machines-continue/)).

**macOS client.** Sources disagree on whether Dota runs natively on Apple Silicon or under Rosetta 2 ([evetech](https://evezone.evetech.co.za/quick-bytes/can-you-play-dota-2-on-mac-in-2026), [teamsmurf](https://teamsmurf.com/?p=17141)). The Mac client broke after patch 7.41e ([esports.ru](https://esports.ru/dota-2/news/obnovlenie-741e-slomalo-dota2-na-kompyuterakh-apple/)), so UI and stability drift after patches is expected.
