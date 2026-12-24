# Cyclop

*English · [Русский](README.ru.md)*

The MacBook notch as a working tool. Cyclop is invisible at rest; bring the
pointer to the notch and it unfolds into a panel of tabs: your agent sessions
(Claude Code, and Codex in bb) and Claude's requests, a shelf for files, clipboard history, snippets,
offline translation, a keep-awake timer, currency, a teleprompter, meeting
transcripts with a summary by Claude, a fix for text typed in the wrong keyboard layout, a to-do list
for each day with reminders, trackpad edges that work as sliders for volume
and brightness, and a button that finds a Dota 2 match. A native SwiftUI/AppKit app for macOS 15 and newer.

[![build](https://github.com/akalikbergenov/cyclop/actions/workflows/build.yml/badge.svg)](https://github.com/akalikbergenov/cyclop/actions/workflows/build.yml)
[![Buy Me a Coffee](https://img.shields.io/badge/buy%20me%20a%20coffee-%E2%98%95-FFDD00?style=flat-square&labelColor=000000)](https://buymeacoffee.com/akalikbergenov)

<img src="docs/images/readme/claude-request.png" alt="The Cyclop panel open from the notch on the Agents tab: a Claude Code session asks to run npm test, with Allow, Always Allow and Deny buttons" width="644">

This is a personal fork of [akalikbergenov/cyclop](https://github.com/akalikbergenov/cyclop),
which no longer merges upstream ([ADR 0001](docs/adr/0001-fork-diverges-from-upstream.md)).
The badges, the download link and the clone command below still point at upstream.

## A tour of the panel

The panel opens when the pointer reaches the notch and folds when it leaves.
Tabs sit on two rails, left and right of the content; a tab switches when the
pointer rests on its icon, so passing over one switches nothing. During a file
drag the panel opens by itself on the shelf. On a Mac without a notch the panel
draws one at the top centre of the screen.

Hold an icon (or press it hard on a Force Touch trackpad) to lift it, then drag
it along its rail or onto the other one. **Settings → Cyclop → Show in Panel**
switches any tab off: its icon leaves the rail and its background work stops. The
menu bar icon opens the panel, covers the contents of Clipboard, Snippets,
Agents and To-Do (**Hide Contents**) and quits.

### Agents

<img src="docs/images/readme/claude.png" alt="The Agents tab listing five sessions: a Claude Code session waiting in a terminal, two working in the Claude app and an editor, a Codex thread working in bb and an idle Claude Code session in bb, each with its folder and how long it has been in that state" width="644">

The agent sessions on this Mac, waiting ones first: working, waiting or idle,
where each runs (the Claude app, an editor, a terminal, bb) and for how long. A
Claude Code session started by bb, the agent app, goes by its thread's name there,
and bb's other agents are listed too (**Codex · bb**): while the panel is open,
Cyclop asks bb for its threads through bb's own command line. A click opens the
session where it runs, a bb one in its thread (**Open in bb**); Codex's
questions are answered in bb. After **Connect to Claude** in Settings, a Claude request (a permission, a question, a plan) slides the panel out (unless
**Open Panel for Requests** is off) and is answered right there, as in the picture at the top; Claude keeps asking in its
own window too, and the first answer counts. An approved plan can go on in a new
session with a cleared or compacted context ([ADR 0005](docs/adr/0005-an-approved-plan-can-go-on-in-a-new-session.md)).

### Shelf

<img src="docs/images/readme/shelf.png" alt="The Shelf tab holding five file cards with previews: two PDFs, two images and a Markdown file" width="644">

Drop files on the notch and they wait here; drag a card out and the file goes
wherever it is dropped. A click selects a card and copies it, ⌘-click selects
several to drag together, a double-click opens the file, and the right-click menu
has Show in Finder and Remove from Shelf. While the Clipboard tab and **Save
Clipboard Screenshots** in Settings are on (both are by default), a screenshot copied to the clipboard is saved as a file into `~/Pictures/Cyclop`
and lands here too; one copied on an iPhone arrives through Universal Clipboard
(the same Apple ID, Handoff on, the devices nearby).

### Clipboard

<img src="docs/images/readme/clipboard.png" alt="The Clipboard tab listing recent copies: a PDF file, a link, a sentence, a git command, a colour code and a delivery notice" width="644">

The last 40 copies, text and files. A click puts an entry back on the clipboard
and moves it to the top. Copies that password managers mark as concealed never
enter the list, and the list lives in memory only: it is empty after a relaunch.

### Snippets

<img src="docs/images/readme/snippets.png" alt="The Snippets tab with a search field and four saved snippets: a signature, a meeting link, an office address and a reply" width="644">

What you are tired of retyping: an address, a signature, a link. **+** adds one,
a click copies it, a double-click edits it, the arrows on hover reorder. The list
is `~/Library/Application Support/Cyclop/snippets.json` and can be edited there
too.

### Translate

<img src="docs/images/readme/translate.png" alt="The Translate tab: a Russian sentence on the left and its English translation on the right" width="644">

Type on the left and the translation appears on the right, offline, through the
macOS Translation framework. Russian goes to English or Polish, and those go to
Russian: the direction follows the script you type in, and a click on the column
title switches between English and Polish. macOS does not preinstall language
packs; the tab says so and opens the settings screen that downloads them.

### Caffeine

<img src="docs/images/readme/caffeine.png" alt="The Caffeine tab with a Stay Awake Indefinitely button, an hour and minute wheel set to 1 h 30 min, a Start button and a Stay Awake with the Lid Closed switch" width="644">

Keeps the Mac from sleeping: indefinitely, or for the time on the wheel. Only
the system stays awake; the screen still dims and locks on schedule. An
indefinite session shows how long it has been running. **Stay
Awake with the Lid Closed** keeps it working with the lid shut, so agents run on
while you are away. A session ends when you stop it, when the tab is switched
off, or when Cyclop quits.

### Currency

<img src="docs/images/readme/currency.png" alt="The Currency tab converting 250 US dollars to 229.67 euros, with the date of the rates in the header" width="644">

An amount on one side, the other currency on the other; type into either. Rates
come from the public [exchange-api](https://github.com/fawazahmed0/exchange-api)
table, refreshed every hour and whenever the tab opens, and only while the tab is
on.

### Teleprompter

<img src="docs/images/readme/teleprompter.png" alt="The Teleprompter tab showing the first lines of a script in large type, with play, speed and text size controls" width="644">

A script that scrolls under the camera at the speed you set, so your eyes stay
by the lens while you read. While the text moves the panel holds itself open,
because reading a script means not touching the trackpad.

### Meetings

<img src="docs/images/readme/meetings.png" alt="The Meetings tab with a Start Recording button, a Keep original tracks checkbox and the latest four transcribed meetings with their dates and lengths under an All Meetings link" width="644">

When a call begins in a browser, Zoom, Slack or another app for calls, a strip
under the notch offers to record it (**Record**). When the call ends it offers to
finish the recording, and once the transcript is written, to open it. Nothing is
recorded without a click; Cyclop sees which app the call is in, not which site.
**Offer to Record Calls** in Settings switches the offers off.

**Start Recording** does the same by hand. A recording has two tracks, the
microphone and everything the Mac plays. After **Stop** the meeting is transcribed
on this Mac: your lines are *Me*, the other side is *Speaker*, lettered when several
voices can be told apart. The language is detected for each stretch of the other
side's speech and for your own louder phrases, so one meeting can mix languages.
The audio is then kept compressed as `audio.m4a` (**Keep original tracks** keeps the
two raw tracks beside it), and **Export** puts the transcript, the audio and the
summary into Downloads. The speech models are downloaded once, by a button.

<img src="docs/images/readme/summary.png" alt="The Meetings window: a journal of four meetings with a search field on the left, and the Summary page of a quarter review on the right, with its topics, decisions and who does what next, and a Write Again button beside the Claude account" width="644">

**All Meetings** opens a window with the whole journal, a search and two pages for
each meeting, **Summary** and **Transcript**. **Write Summary** has Claude write a
title, the topics, the decisions and who does what, through your own Claude Code and
the account named beside the button. A real summary is always in Russian; the one in
the picture is invented. This is the one time a
meeting's text leaves the Mac: it goes to Anthropic, only on that press, and the
sound never does ([ADR 0006](docs/adr/0006-claude-writes-the-summary-of-a-meeting.md)).

### Layout

<img src="docs/images/readme/layout.png" alt="The Layout tab: a sentence typed with the wrong layout on in the field, and the same keystrokes in Russian below it" width="644">

`ghbdtn? rfr ltkf&` typed with the wrong layout on: paste or type it, and below
the field it comes back as `привет, как дела?`, retyped key for key between ABC
and Russian – PC, punctuation and Shift included. Mostly Cyrillic goes to ABC and
everything else to Russian. Return or a click copies the result, Esc clears the
field, and nothing is kept.

### To-Do

<img src="docs/images/readme/todo.png" alt="The To-Do tab on today: a field with a bell, and four tasks, one struck through as done and one with a reminder" width="644">

One list of tasks for each day, work and personal together, for logging what you
did and planning what you mean to do. It opens on today: type a task into the
field and press Return, and it lands on top; the box strikes it through (a second
click undoes that, and nothing is ever moved or removed by it), × deletes it, a
double click edits it. A day runs from 02:00 to 02:00, so a task written at half
past midnight belongs to the day before. The arrows step back one day at a time,
empty days included, no further than the earliest day with a task; forward stops at
today. Past days can be changed like today, and a task not done stays on its own
day: nothing is carried forward. The header shows how many of today's tasks are not
done.

The bell next to the field sets a reminder: **In** a number of minutes, or **At** a
time of day (the next time the clock shows it). The bell then lights up with that
time, and Return adds the task with it (**Add ⏎** in the field says so). A task's
reminder shows on its row as a blue bell and time: a click moves or removes it, and
a task without one gets a bell under the pointer. It rings as an ordinary macOS
notification with the task's text, or only *Reminder* while **Hide Contents**
covers To-Do (a section that starts uncovered: tick it once). A click on it opens
the panel on that task's day. Marking a task done or deleting it cancels its reminder; switching the tab off withdraws every
reminder, and switching it on brings back those still to come. The tasks are in
`todo.json`, which can be edited by hand.

### Trackpad

<img src="docs/images/readme/trackpad.png" alt="The Trackpad tab: a picture of the trackpad with a strip along each side and a button in each corner, the list of actions for the right edge with Volume chosen, and sliders for edge width, sensitivity and haptic strength" width="644">

The trackpad's edges work as sliders. One finger along the right edge changes the
volume, along the left one the display brightness, along the top one the keyboard
light; a slide along the bottom edge skips a track. Two quick touches of a corner,
without pressing, open Mission Control (top left) or mute the sound (top right). A
click on the picture picks a side or a corner, and the list beside it gives it
another action or none; a corner can also lock the screen. The pointer stays where
it was, the trackpad ticks at each step, and a strip under the notch shows the
level.

The picture is drawn to scale, and **Edge Width**, **Sensitivity** and **Haptic
Strength** show on it what they change. The edges work in every app with the panel
closed and are on from the start; **Edges and Corners** switches them off, and so
does switching the tab off.

### Dota 2

<img src="docs/images/readme/dota.png" alt="The Dota 2 tab during a search: Searching for a match, the time it has taken so far, the mode with its roles, the three chosen heroes and a Stop button" width="644">

**Find Match** opens Dota 2 if it is closed, starts a Ranked or Turbo search, whichever
the switch says, and accepts the match when it is found. The work is done by [dota-autoq](dota-autoq/README.md), a
service in this repository that macOS runs beside Cyclop, so that a full-screen game
does not slow it down. It is installed apart, once: `cd dota-autoq && uv run autoq
install-agent`, with Screen Recording and Accessibility for its Python. Without it the
button only says that the service is not answering. The tab shows how far the search has come, and **Stop**
ends it while it is in the queue: a found match is never declined.

For Ranked, five checkboxes choose the roles: before the search the service sets the same
ticks in Dota. With none of them ticked it searches with the roles ticked in Dota.
When Role Queue Tokens run out, Dota's own setting below the roles still decides whether it
queues for all of them.

Three slots take the heroes you want, the most wanted first: a click on one shows every
hero, and typing finds one by name, by initials (`cm`) or in the wrong keyboard layout.
On your turn the service picks the first of them who is neither banned nor taken, and a
random hero when all three are gone. It leaves the ban vote to you. With no heroes chosen
you pick yourself. A hero your own hero grid does not show cannot be found by the service
and counts as gone.

The panel folds after the press. During a search nothing of Cyclop comes out over the
game by itself, and while the service is clicking the panel does not open under the
pointer either. A match counts as started only when the hero pick opens: if somebody does
not accept or does not load, the search goes on by itself and the next match is accepted
too. Notifications say that a match is accepted, fell through or has started, which hero is
picked, or why the search ended. Keep Dota on screen: on a hidden desktop the service cannot
see it.

## Permissions

Nothing is asked at launch; each request comes with the first press of the
button that needs it.

- **Microphone and system audio**: the first **Start Recording** in Meetings, or
  **Record** when Cyclop offers to record a call.
- **Control of Terminal or iTerm**: the first **Open in Claude** on a terminal
  session, or a plan handed off to a new terminal session, so the session's own
  tab can be selected or a `claude` command typed. Refused, **Open in Claude** only
  brings the terminal forward, and a hand-off stops with *Automation is not allowed*
  and a **Copy Command** button.
- **Downloads**: the first **Export** of a meeting.
- **Notifications**: the first reminder set in To-Do, or the first **Find Match** in
  Dota 2. Refused, the bell says so and sets nothing, and a Dota search is told by
  its sound alone.
- **Files in protected folders**: a file put on the shelf from Downloads,
  Documents or the Desktop may make macOS ask when the shelf opens. Refused, the
  card stays without a preview.

The pointer is read through `NSEvent.mouseLocation`, the clipboard through the
public `NSPasteboard` and the fingers on the trackpad through macOS's private
`MultitouchSupport`; none of them needs a permission. **Connect to Claude** adds one
entry to Claude Code's settings file and keeps a copy of the file first;
**Disconnect from Claude** removes it ([ADR 0004](docs/adr/0004-claude-requests-are-answered-through-a-hook.md)).

## What stays on this Mac

Cyclop opens two kinds of outgoing connection, both described in
[SECURITY.md](SECURITY.md): the currency rates, and the speech models of
Meetings, downloaded from Hugging Face when you press the button. Translation,
transcription and the layout fix run on the Mac. The Agents tab reads Claude
Code's session files, asks a running bb for its threads through bb's command
line, which talks only to bb on this Mac, and answers requests through a local
socket. Cyclop starts `claude` itself in two cases, and both spend your Claude
tokens like any session: when you approve a plan into a new session, and when you
press **Write Summary**, which sends the text of that one meeting to Anthropic. To
notice a call Cyclop asks macOS every two seconds which apps hold the microphone and
play sound; it hears nothing and keeps none of it. The Trackpad tab reads where the
fingers are and keeps none of it. The Dota 2 tab talks to the dota-autoq service at
`127.0.0.1` and to nothing outside the Mac.

What Cyclop keeps is in `~/Library/Application Support/Cyclop/` (`config.json`,
`snippets.json`, `todo.json`, `teleprompter.txt`, the `Meetings/` folder, the last five copies
of Claude's settings file in `claude-settings-backups/`), the speech models in
`~/Library/Application Support/FluidAudio/`, in its
`com.cyclop.app` preferences (the shelf's list, a few choices) and in
`~/Pictures/Cyclop` (clipboard screenshots, never deleted automatically). The shelf
references files rather than copying them.

## Install

**[Download the latest release](https://github.com/akalikbergenov/cyclop/releases/latest)**,
open the `.dmg` and drag Cyclop into Applications. Releases are signed with a
Developer ID and notarised. The link is upstream's: this fork has no releases of
its own, so its own tabs come from a build from source.

### Build from source

You need macOS 15 or newer, a Swift 6 toolchain (Command Line Tools are enough)
and CMake for the Meetings echo canceller (`brew install cmake`;
`CYCLOP_SKIP_LOCALVQE=1` builds without it).

```bash
git clone https://github.com/akalikbergenov/cyclop.git
cd cyclop
./Scripts/bundle.sh          # swift build + assemble build/Cyclop.app + sign
open build/Cyclop.app
```

A build from source is ad-hoc signed and not notarised, so on another Mac the
first launch goes through **System Settings → Privacy & Security → Open Anyway**.
`./Scripts/test.sh` runs the unit tests and `./Scripts/check-strings.py` checks
that every on-screen string is translated.

### Images and releases

`./Scripts/dmg.sh` puts `build/Cyclop-<version>.dmg` next to the app.
`./Scripts/release.sh` checks the tree, tags `v<version>` and pushes the tag; the
release workflow then builds the signed image and publishes the GitHub release.
The script refuses to run without `gh`, without hand-written notes in
`docs/releases/<version>.md`, on a dirty tree, on unpushed commits, when the tag
exists or when CI on the commit is not green. The version lives in one place, `Scripts/version`.

## How it works

Why the window is shaped the way it is, why the pointer is polled on a timer,
what sitting idle costs: [docs/architecture.md](docs/architecture.md). The words
used for the parts of the panel are in [CONTEXT.md](CONTEXT.md), and the
decisions in [docs/adr/](docs/adr/).

The pictures in this README come from a demo build with invented data
(`./Scripts/bundle.sh demo`) and are re-taken by
`.claude/skills/update-readme/shoot.sh`.

## Contributing

The rules live in [CONTRIBUTING.md](CONTRIBUTING.md). The main one: the app keeps
to the permissions and connections [SECURITY.md](SECURITY.md) lists, and a change
that adds one is a separate conversation. Vulnerabilities go through the private
channel described in SECURITY.md.

## Thanks

Cyclop was created by [akalikbergenov](https://github.com/akalikbergenov) and is
free: no subscriptions, no ads, no data collection. If it turned out useful and
you feel like supporting it:

**[☕ Buy Me a Coffee](https://buymeacoffee.com/akalikbergenov)**

Special thanks to everyone who showed up in the first days and made the app
better: [@DontTrustMexD](https://github.com/DontTrustMexD),
[@a58becde](https://github.com/a58becde),
[@ispy4you](https://github.com/ispy4you),
[@iFuzYs](https://github.com/iFuzYs),
[@zhd-dm](https://github.com/zhd-dm),
[@komekovars](https://github.com/komekovars),
[@superkai-sdk1](https://github.com/superkai-sdk1),
[@Ariet2003](https://github.com/Ariet2003).

## Licence

[MIT](LICENSE)
