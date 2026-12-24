# Cyclop

Cyclop turns the top centre of a Mac's screen (the notch, or one it draws) into a panel of small tools that opens while the pointer is on it and collapses when the pointer leaves. A name in parentheses is the label of a control or setting, English «Russian»; a bare «…» is the Russian word for the term in the Russian UI and docs.

## Language

### The panel

**Notch**:
The black shape at the top centre of a display that the panel grows out of: a physical notch or a drawn notch.
_Avoid_: island, cutout (for the drawn one)

**Physical notch**:
The camera cutout of a MacBook display; nothing is painted over it while the panel is collapsed.
_Avoid_: real notch, hole

**Drawn notch**:
The notch Cyclop draws on a display without a cutout: a thin strip along the top edge, or the full menu bar height when Full-Height Notch Without a Cutout «Высокая чёлка на экранах без выреза» is on.
_Avoid_: fake notch, synthetic notch

**Panel** (Open Panel «Открыть панель»):
The surface that opens downward from the notch: one per display, or one on the notched (else the main) display when Show on All Displays «Показывать на всех дисплеях» is off. All panels show the same tab.
_Avoid_: window, popover, island

**Open**:
The panel's state while it is out below the notch, showing the rails and a pane.
_Avoid_: expanded, unfolded

**Collapsed**:
The panel's resting state, when only the notch shows.
_Avoid_: folded, closed, hidden

**Header**:
The strip of the open panel level with the notch: the tab's title and a small per-tab badge. Nothing in it reacts to clicks.
_Avoid_: title bar

**Rail**:
A column of tab icons beside the pane. The panel has a left rail and a right rail. The owner arranges both by holding an icon and dragging it, across rails too.
_Avoid_: sidebar, tab bar, column

**Tab** «Вкладка»:
One of the things the panel does, chosen from a rail. All displays share the current tab.
_Avoid_: section (that belongs to Hide Contents), page, mode

**Default tab**:
The tab the panel shows after launch: the first tab that is not a hidden tab, reading the left rail before the right. From then on the panel stays on whichever tab was chosen last, with one exception: a request that has arrived and is still waiting when the panel opens counts as choosing Agents. One answered in Claude before the opening moves nothing. With the switch Open Panel for Requests «Выезжать при запросе» on (the default), such a request opens the panel by itself, on Agents, when nothing is showing.
_Avoid_: home tab, start tab

**Pane**:
What a tab shows between the two rails.
_Avoid_: tab (the tab is the choice; the pane is its content)

**Dwell** (Dwell «Пауза»):
The pause that turns hovering into choosing: on the notch before the panel opens, and on a rail icon before the tab switches. The setting adjusts the pause on a physical notch only.
_Avoid_: hover delay

**Depth** (Depth «Глубина»):
How far into a physical notch the pointer has to be before the dwell starts counting, so a pointer that only brushes the edge opens nothing.
_Avoid_: sensitivity, inset, slack

**Typing tab**:
A tab that takes the keyboard on arrival without activating Cyclop: Translate, Currency, Layout, Snippets and To-Do, and the Teleprompter while its script is empty. Agents is not one: it takes the keyboard only when the owner asks to type an answer. The keyboard goes back when the tab is left, the panel collapses or another app is clicked; Esc gives it back in no tab; in Translate, Currency, Layout, Snippets and To-Do it clears the field.
_Avoid_: focus mode

**Pin**:
A running teleprompter holding the panel open on one display: the one exception to "open while the pointer is on it".
_Avoid_: sticky, keep-open

**Hidden tab** (Show in Panel «Показывать в панели», switched off):
A tab switched off in Settings: its icon leaves the rail and its background work stops.
_Avoid_: disabled tab; "hidden" alone, which clashes with Hide Contents

**Background work**:
What a tab keeps running while the panel is collapsed or on another tab, such as a poll or a timer. It runs only while the tab is on a rail, so hiding the tab stops it. A recording is a tab's own work in this sense: it goes on with the panel collapsed, and switching the tab off ends it and keeps what was recorded.
_Avoid_: service, daemon

**Menu bar icon** (Show Menu Bar Icon «Показывать иконку в меню-баре»):
The eye in the menu bar, holding Open Panel, Hide Contents and Quit.
_Avoid_: tray icon, status bar menu

### Tabs

**Shelf** «Полка»:
Files dropped on the notch, held as references (never copies); dragging a card out hands the file on and leaves the card. Clipboard screenshots and new files in the watched screenshots folder land here too.
_Avoid_: tray, drop zone

**Clipboard** «Буфер»:
The recent history of things copied anywhere on the Mac; clicking an entry copies it again. Copies from password managers never enter it.
_Avoid_: pasteboard history

**Clipboard screenshot** (Save Clipboard Screenshots «Сохранять скриншоты из буфера»):
An image that arrives on the clipboard, an iPhone screenshot copied over Universal Clipboard included. It is saved to the screenshot vault and put on the shelf instead of into the clipboard history.

**Screenshot vault**:
The folder Cyclop saves clipboard screenshots to. Nothing in it is deleted automatically.
_Avoid_: Screenshots folder (the UI also uses that name for the watched screenshots folder)

**Watched screenshots folder** (Watch Screenshots Folder «Отслеживать папку снимков»):
An opt-in folder where macOS saves ⌘⇧3 and ⌘⇧4 screenshots; new files in it are put on the shelf.

**Snippet** (the Snippets tab «Заготовки»):
One entry in a short, hand-kept list of text worth not retyping, such as an address, with an optional label; clicking it copies the text. The list is a file that can also be edited by hand.
_Avoid_: template, favourite, pinned clip

**Translate** «Перевод»:
Offline translation between Russian and a second language, English or Polish, switched by a click on its column title. Text in Cyrillic goes to the second language and everything else to Russian; the direction comes from the script, not from language detection.

**Layout** «Раскладка»:
Text typed in the wrong keyboard layout, retyped key for key in the other one: ABC and Russian – PC, punctuation and Shift included. Mostly Cyrillic goes to ABC and everything else to Russian; the direction comes from the script, as in Translate.
_Avoid_: transliteration (that goes by sound, not by key), layout switcher (nothing is switched in macOS), Punto

**Caffeine** «Кофеин»:
The tab that keeps the Mac from sleeping: by a caffeine session, or by lid-closed mode.
_Avoid_: Keep Awake (as its name), Amphetamine

**Meetings** «Встречи»:
The tab that records a call and keeps a journal of it. The sound stays on the Mac; the text leaves it only when the owner asks Claude for a summary.
_Avoid_: recorder, dictaphone

**Meeting** «встреча»:
One row of the journal: a folder holding the audio of a call, its transcript and, once written, its summary.
_Avoid_: recording, session

**Recording** «запись»:
Only the process, from Start Recording to Stop. It is neither a file nor a journal row.

**Call** «звонок»:
An app from a known list (a browser, Zoom, Slack and the like) holding the microphone and playing sound at once. It ends when both stop. Cyclop sees which app it is and nothing of what is said.
_Avoid_: meeting (that is the journal row a recorded call leaves), conference

**Offer** «предложение»:
The strip that comes out from under the notch around a call and asks one thing: to record it when it begins, to finish the recording when it ends, to open the transcript once it is written. Unlike a notice it takes clicks. Nothing starts or stops without one. Offer to Record Calls «Предлагать запись звонков» switches all three off.
_Avoid_: notification (that is macOS's own banner), prompt, popup

**Track** «дорожка»:
One of the two sides of a recording: the microphone, or the sound the Mac plays.

**Transcript** «транскрипт»:
The text of a meeting, in lines with a speaker and a time.

**Speaker** «говорящий»:
«Я» for the microphone track; «Собеседник A», «B», «C» for the voices told apart on the system track.

**Export** «Выгрузить»:
A copy of a meeting in Downloads; the meeting stays in the journal.

**Label** «метка»:
A word the owner puts on a meeting to group it with others. A meeting can carry several, and the journal can be narrowed to one. A label has a name and a colour and exists with no meetings on it.
_Avoid_: folder (a meeting is stored as one, and Export makes one), tag, group

**Label suggestion** «подсказка метки»:
An existing label proposed for a meeting once its summary is written. It counts only after the owner accepts it.

**Summary** «саммари»:
What a meeting was about, written by Claude from its transcript when the owner presses Write Summary «Написать саммари», in Russian whatever languages were spoken: topics with their points and decisions, then What's Next «Что дальше» with who will do what. Write Again «Пересобрать» replaces it; it is never edited by hand.
_Avoid_: notes, recap, minutes, конспект, итоги

**Title** «заголовок»:
The name of a meeting, written with its summary; until then a meeting goes by its date and time. A title the owner typed is never rewritten.
_Avoid_: name, subject

**Meetings window** «окно встреч»:
The ordinary window opened from the Meetings pane by All Meetings «Все встречи» or by a row: the whole journal with search and labels, and the summary and transcript of one meeting. The pane shows only the latest meetings.
_Avoid_: popup, floating window, journal window, library

**Models** «модели»:
The files that recognise speech and tell voices apart, downloaded once by a button in the tab.

**Claude account** «аккаунт Claude»:
Whose sign-in on this Mac a summary is asked from: the personal one or an organisation's. The Meetings window names it beside the button, and the one chosen last stays.
_Avoid_: profile, workspace

**Caffeine session** «сессия»:
A stretch during which the Mac does not fall asleep from idleness: indefinite, or for a chosen time. Only the system is kept awake; the screen still turns off and locks on its own schedule.
_Avoid_: timer (a timed session is one kind), keep-awake

**Lid-closed mode** (Stay Awake with the Lid Closed «Не спать с закрытой крышкой»):
A standing switch, independent of any caffeine session: while it is on and the lid is closed, the Mac stays awake, with or without an external display.
_Avoid_: clamshell mode (macOS's name for a closed Mac driving an external display), closed-display mode

**Currency** «Валюта»:
A two-sided converter between a chosen pair of currencies, on public daily rates; either side can be typed into.
_Avoid_: exchange

**Teleprompter** «Телесуфлёр»:
A script that scrolls under the camera at an adjustable speed. While it runs, the panel is pinned.
_Avoid_: prompter

**Script** «сценарий»:
The teleprompter's text.

**To-Do** «Дела»:
The tab that keeps a list of tasks for each day: what the owner means to do and what they did, at work or not, with nothing to tell the two apart. It opens on today; arrows step one day back at a time, and forward no further than today.
_Avoid_: Notes (the tab the fork deleted), Today, journal (that belongs to Meetings), checklist

**Task** «дело»:
One line in a day of To-Do, done or not. It stays on the day it was written: checking or unchecking it removes nothing, and a task not done by the end of its day is not carried to the next.
_Avoid_: note, item, todo, entry

**Day** «день» (in To-Do):
The span a task belongs to, from 02:00 to 02:00, so a task written at half past midnight belongs to the day before. Days follow one another, empty ones included.
_Avoid_: date

**Done** «сделано»:
A checked task. One that is not checked is not done; there is no third state.
_Avoid_: open (that is the panel's state), completed, closed

**Reminder** «напоминание» (In «Через», At «В»):
A macOS notification about one task, set to come in so many minutes or at a time of day. A task has at most one; a new one replaces it, and marking the task done or deleting it cancels it.
_Avoid_: alarm, alert, timer (one kind of reminder), Reminders (Apple's app, which Cyclop does not use)

**Agents** «Агенты»:
The tab that shows the agent sessions on this Mac and lets a Claude request be answered without switching to Claude. Called `claude` in code: until December 2026 it showed only Claude, under that name.
_Avoid_: Claude (as its name), Sessions (as its name), chat

**Agent session** «сессия»:
A Claude session, or another agent's thread in bb (today Codex's). The second kind is seen only through bb: its state and name, never its requests, which are answered in bb.
_Avoid_: chat, conversation; "session" alone outside the tab (a caffeine session is another thing)

**Claude session** «сессия»:
One running Claude Code on this Mac, started from the Claude app, an editor, a terminal or bb. Chats on claude.ai and cloud sessions are not Claude sessions: Cyclop cannot see them.
_Avoid_: chat, agent, conversation; "session" alone outside the tab (a caffeine session is another thing)

**bb** «bb»:
The owner's agent app, which runs Claude and Codex as threads. A Claude session in bb is listed from Claude's own files under the thread's name in bb's sidebar; another agent's thread is listed from bb itself.
_Avoid_: client, IDE (what bb calls itself)

**Working** «работает», **waiting** «ждёт», **idle** «свободна»:
The three states of a Claude session: busy on its own, stopped on a request, or done with its turn and ready for the owner's next message.
_Avoid_: running, finished, blocked

**Request** «запрос»:
What a waiting Claude session wants from the owner. One of three kinds: a permission «разрешение» to do one thing, such as run a command; a question «вопрос», with options and room for the owner's own words; a plan «план», to approve or send back with remarks.
_Avoid_: approval, prompt, dialog, card; "permission" alone in the docs, where it means a macOS permission

**Answer** «ответ»:
The owner's reply to a request, given in the panel or in Claude itself. The first one counts, and the other place stops asking.
_Avoid_: approve (one answer to one kind of request), decision

**Connection** (Connect to Claude «Подключить к Claude»):
What lets requests reach the panel: an entry Cyclop writes into Claude's settings at the press of a button and removes the same way. Without it the tab shows Claude sessions but cannot answer.
_Avoid_: hook (how it is made), integration, «соединение» (a network request)

**Open in Claude** «Открыть в Claude», **Open in bb** «Открыть в bb»:
Going to an agent session in the app it runs in; in a terminal, to the session's own tab when macOS allows Automation, else only the terminal is brought forward; in bb, to its thread.
_Avoid_: jump, focus

**Plan choice** «Как продолжить план»:
What the owner picks on a plan request: context (keep, compact, clear), model (the same or Sonnet), effort and mode. Copied from the defaults in Settings when the request arrives, changed on the card, kept in memory with the request.
_Avoid_: plan options, approval settings

**Hand-off** «Передача плана»:
Approving a plan by starting a new session, where the plan was made, instead of answering in the old one: when the plan choice clears or compacts the context, or changes the model. The old session stays idle in plan mode. Approving in the same session is not a hand-off.
_Avoid_: restart, fork (that is one way it is made), migration

**Settings** «Настройки»:
The tab that cannot be hidden.

**Settings pages** «Cyclop» and «Вкладки»:
Settings has two pages behind a switch at the top: Cyclop, for the app's own settings (General, Show in Panel, Displays, Configuration, Quit), and Tabs, for what belongs to one tab (Screenshots, Snippets, Agents). The page is not saved: Settings starts on Cyclop after launch and otherwise shows the page last chosen.
_Avoid_: section (that belongs to Hide Contents), tab (the page switch is not a tab)

### The trackpad

**Trackpad** «Трекпад»:
The tab that gives the trackpad's four sides and four corners something to do. A click on its picture of the trackpad picks the side or corner to set. The picture is to scale: a strip is as wide as the edge, and its marks are as far apart as the ticks of a slide.
_Avoid_: touchpad, «тачпад» (as its name)

**Edges and corners** (Edges and Corners «Края и углы»):
What the Trackpad tab makes of the trackpad's rim: four sides that work as sliders and four corners that work as buttons. They are the tab's background work: they go on with the panel collapsed, and hiding the tab or its own switch stops them.
_Avoid_: hot corners (macOS's own, moved into with the pointer), gestures (macOS's own)

**Edge** «край»:
One side of the trackpad with the thing a slide along it changes: volume, display brightness, keyboard light, tracks, or nothing. In the reel this came from it is «грань».
_Avoid_: side, border, zone

**Slide**:
One finger moving along an edge, from a touch that began at that edge until it lifts. The pointer stays where it was.
_Avoid_: swipe, drag, scroll

**Corner tap**:
Two quick touches of one corner without pressing: mute, lock the screen, Mission Control, or nothing.
_Avoid_: click (that is a press)

**Haptic strength** «Сила отклика»:
How hard the trackpad ticks under the finger at each step of a slide, at a skipped track and after a corner tap. At zero it does not tick.
_Avoid_: vibration, haptic steps

**Notice**:
The strip that comes out from under the notch for a moment to show what a slide or a corner tap has changed. It takes no clicks (an offer does), and it is not the panel.
_Avoid_: HUD, notification (that belongs to reminders), popup

### Dota

**Dota 2**:
The tab with the button Find Match «Найти матч»: it opens Dota, starts a search in the chosen mode, has the found match accepted and a hero picked.
_Avoid_: autoqueue, bot

**Service** «сервис»:
dota-autoq (the folder of that name here), a separate program on the same Mac that sees Dota, clicks in it, accepts the match and picks the hero. Cyclop asks it to and shows what it says.
_Avoid_: backend, helper, daemon (its own docs say that)

**Search** «поиск»:
One run of the service, from the press to its end. It goes on without Cyclop, and it can be stopped only in the queue: a found match is never declined.
_Avoid_: session (that is Claude's), match (that is what it finds)

**Mode**:
What the search is for: Ranked or Turbo, in both languages by the game's own words.
_Avoid_: preset (the service's word), queue

**Role** «роль»:
What the owner wants to play in a Ranked match, one of five by the game's own words: Hard Support, Support, Off Lane, Mid Lane, Safe Lane. Several can be ticked; with none, the ticks in Dota stay as they are.
_Avoid_: lane (only three of the five are), position

**Slot** «слот»:
One of the three places for a hero to pick, the first the most wanted. An empty one is skipped, and after the third comes a random hero; with all three empty the owner picks.
_Avoid_: select, hero list (the service's word for the filled ones)

**Started match** «матч начался»:
One whose hero pick is open: everyone has accepted and loaded. An accepted match is not one yet.
_Avoid_: accepted match (it can still fall through)

**Requeue**:
Someone else did not accept or did not load, so the accepted match falls through and the same search goes on.

### Across tabs

**Hide Contents** «Скрывать содержимое»:
A menu bar option that covers what chosen sections show with a field of drifting dots, for screen sharing and streams.
_Avoid_: privacy mode, blur, spoiler

**Section**:
One tab's share of Hide Contents: clipboard, snippets, agents or to-do. The Agents section covers the names of agent sessions and the text of requests, and a covered request cannot be answered until it is revealed.
_Avoid_: category

**Reveal** (Show «Показать»):
Uncovering one covered item (a row) until the last open panel collapses.
_Avoid_: unhide

**Config file** (Show Config File «Показать файл конфигурации»):
The hand-editable file holding the settings that make sense on another Mac.
_Avoid_: preferences

**Broken file**:
A hand-edited snippets list or config file that no longer parses. Cyclop keeps what it has and refuses to write over it.
_Avoid_: corrupt file
