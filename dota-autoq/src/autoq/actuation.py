"""Actuation: the input actions the orchestrator asks for. It performs, never decides."""

import asyncio
import logging
from collections.abc import Callable, Collection
from datetime import datetime, timedelta
from functools import partial
from typing import Protocol

from autoq.clock import Clock
from autoq.desktop import ScreenPoint, WindowInfo
from autoq.heroes import Hero, catalogue, finds, search_letters
from autoq.perception import NO_FRAME, Observation, Perception, ScreenState
from autoq.perception.draft import Draft, Phase
from autoq.perception.layout import Point
from autoq.session import Mode, Role

log = logging.getLogger(__name__)

OWNER_IDLE_S = 1.0
"""No input is sent while the owner's last input is younger than this (spec)."""
OWNER_WAIT_S = 60.0
"""An action the owner keeps blocking for this long is given up and reported."""
SHORT_OWNER_WAIT_S = 2.0
"""Accept and cancel cannot wait: after this long they are clicked under moving hands too."""
MENU_CLICKS = 3
"""Tries to open the play panel: a menu that has just appeared ignores its first click."""
CLICKS_HINT = (
    "if Dota ignores every click, its Steam launch options must start with"
    " /usr/bin/env SDL_MAC_USE_GCMOUSE=0 %command%"
)
LAUNCH_FRONT_S = 120.0
"""A Dota that is still loading ignores its Dock icon: it is pressed again for at most this long."""
ACCEPT_TRY_S = 30.0
"""ACCEPT is clicked again while its dialog stays, for at most this long."""
ACCEPT_RECHECK_S = 1.0
"""From an ACCEPT click to the next look, for the dialog to change."""
DRAFT_LOOK_S = 0.2
"""Between looks while a pick is under way: a Ranked round lasts 20 to 25 s."""
SEARCH_S = 2.5
"""From the typed letters to the portraits they find."""
SELECT_S = 1.5
"""From a click on a portrait to its hero in the right panel."""
LOCK_S = 3.0
"""From LOCK IN or RANDOM to ENTERING BATTLE AS."""
PRESS_TRIES = 2
MAX_PORTRAITS = 8
"""Portraits tried for one hero: its letters may also find others."""
LONGEST_SEARCH = 16
"""Backspaces that clear the grid's search, whoever typed it."""
SEARCH_DIMS = 0.8
"""Typed letters bring the grid's level under this share of what it was (0.6 in the frames)."""
ROLE_CLICKS = 10
"""Clicks on role checkboxes before a page that keeps changing is given up; five are enough."""
FIND_TRIES = 5
"""Find Match is set up again when the page changed before the click, at most this many times."""
QUEUE_MODES = frozenset({"queue_turbo", "queue_ranked", "queue_all_pick"})
"""Facts the queue line gives about the queued mode."""


class ActionNotConfirmed(Exception):
    """An action whose effect the next observed screen did not show; `frame` is the evidence."""

    def __init__(self, message: str, frame: str | None = None) -> None:
        super().__init__(message)
        self.frame = frame


class TurnOver(ActionNotConfirmed):
    """The draft no longer lets the owner pick: the round ended or the team's slots are full."""


class _NotClicked(ActionNotConfirmed):
    """The click was not sent, so what it was for has not happened."""


class _HasHero(Exception):
    """The screen shows that the owner has a hero already, so there is nothing to pick."""

    def __init__(self, seen: Observation) -> None:
        super().__init__("the owner has a hero")
        self.seen = seen


class Desktop(Protocol):
    """The Mac as live actuation sees it; `autoq.desktop.MacDesktop` is the real one."""

    def dota_window(self) -> WindowInfo | None: ...

    def launch_dota(self) -> None: ...

    def bring_dota_to_front(self) -> None: ...

    def seconds_since_input(self) -> float: ...

    def move(self, point: ScreenPoint) -> None: ...

    def click(self, point: ScreenPoint) -> None: ...

    def type_letters(self, text: str) -> None: ...

    def erase(self, count: int) -> None: ...


class Actuation(Protocol):
    async def ensure_client(self) -> None: ...

    async def start_search(self, mode: Mode, roles: Collection[Role] = ()) -> None:
        """Queue for `mode`; `roles` are left the only ones ticked for Ranked, none as they are."""
        ...

    async def cancel_search(self) -> None: ...

    async def accept_match(self) -> Observation | None:
        """Accept the match on screen; the screen after it, or None if the dialog went before
        any click, answered by the owner or timed out."""
        ...

    async def show_client(self) -> None:
        """Bring a running Dota back to the front."""
        ...

    async def pick_hero(self, hero: Hero) -> Observation | None:
        """Pick `hero` in the draft; the screen that shows the owner's hero, or None when it
        cannot be picked: banned, taken, or missing from the owner's grid."""
        ...

    async def pick_random(self) -> Observation | None:
        """Press RANDOM; the screen that shows the hero, or None when Dota does not offer it."""
        ...

    async def hover(self, at: Point) -> None:
        """Put the cursor on a window point and press nothing."""
        ...

    def describe_point(self, at: Point) -> str:
        """Where a window point is on the screen, for reports; sends no input."""
        ...


class DryRunActuation:
    """Records and logs each action instead of sending input."""

    def __init__(self) -> None:
        self.actions: list[str] = []

    async def ensure_client(self) -> None:
        self._record("ensure_client")

    async def start_search(self, mode: Mode, roles: Collection[Role] = ()) -> None:
        self._record(":".join(["start_search", mode, *roles]))

    async def cancel_search(self) -> None:
        self._record("cancel_search")

    async def accept_match(self) -> Observation | None:
        self._record("accept_match")
        return Observation(ScreenState.UNKNOWN, confidence=0.0, frame="dry-run")

    async def show_client(self) -> None:
        self._record("show_client")

    async def pick_hero(self, hero: Hero) -> Observation | None:
        self._record(f"pick_hero:{hero.key}")
        return self._picked(hero.key)

    async def pick_random(self) -> Observation | None:
        self._record("pick_random")
        return self._picked(None)

    def _picked(self, key: str | None) -> Observation:
        draft = Draft(Phase.PICK, has_hero=True, picked=key)
        return Observation(ScreenState.IN_MATCH, confidence=1.0, frame="dry-run", draft=draft)

    async def hover(self, at: Point) -> None:
        self._record(f"hover({at.x:.3f},{at.y:.3f})")

    def describe_point(self, at: Point) -> str:
        return f"window ({at.x:.3f}, {at.y:.3f})"

    def _record(self, action: str) -> None:
        self.actions.append(action)
        log.info("dry-run action %s", action)


def _ticks(roles: Collection[Role]) -> set[str]:
    """The facts of a Ranked page with `roles` the only ones ticked."""
    return {f"{role}_{'on' if role in roles else 'off'}" for role in Role}


class LiveActuation:
    """Real input to the Dota window; every click is checked by the next debounced screen."""

    def __init__(
        self,
        perception: Perception,
        clock: Clock,
        desktop: Desktop,
        *,
        confirm_interval: float = 0.5,
        step_timeout: float = 10.0,
        launch_timeout: float = 300.0,
    ) -> None:
        self._desktop = desktop
        self._perception = perception
        self._clock = clock
        self._confirm_interval = confirm_interval
        self._step_timeout = step_timeout
        self._launch_timeout = launch_timeout
        self._last_input: datetime | None = None
        self._typed = False
        """Whether the letters of the last search may still be in the hero grid."""

    async def ensure_client(self) -> None:
        """Start Dota through Steam if it has no window, then bring it to the front."""
        window = await asyncio.to_thread(self._desktop.dota_window)
        if window is None:
            log.info("no Dota window; asking Steam to start Dota")
            await asyncio.to_thread(self._desktop.launch_dota)
            window = await self._wait_for_window(self._launch_timeout)
        if not window.frontmost:
            window = await self._bring_loading_to_front()
        log.info(
            "Dota window %d at (%.0f, %.0f) size %.0fx%.0f pt",
            window.number,
            window.x,
            window.y,
            window.width,
            window.height,
        )

    async def start_search(self, mode: Mode, roles: Collection[Role] = ()) -> None:
        """Main menu, then the play panel, the mode, its roles, Find Match; each step verified.

        A queue for another mode than `mode` is cancelled at once and reported.
        """
        found = {ScreenState.QUEUE_SEARCHING, ScreenState.MATCH_FOUND}
        ticks = _ticks(roles) if mode is Mode.RANKED and roles else set()
        for tries_left in reversed(range(FIND_TRIES)):
            seen = await self._ready_to_search(mode, roles)
            try:
                seen = await self.press(seen, "find_match", found, still=ticks)
                break
            except _NotClicked as exc:
                if not tries_left:
                    raise
                log.info("%s; setting the search up again", exc)
        if seen.screen is ScreenState.QUEUE_SEARCHING:
            await self._check_queued_mode(seen, mode)

    async def _ready_to_search(self, mode: Mode, roles: Collection[Role]) -> Observation:
        """The play panel with `mode` and `roles` on. Nothing is queued yet, so when the owner has
        switched away from Dota it is brought back and the steps begin again."""
        deadline = self._clock.now() + timedelta(seconds=LAUNCH_FRONT_S)
        while True:
            try:
                seen = await self.select_mode(await self.open_play_panel(), mode)
                if mode is Mode.RANKED and roles:
                    seen = await self.select_roles(seen, roles)
                return seen
            except ActionNotConfirmed as exc:
                window = await asyncio.to_thread(self._desktop.dota_window)
                if window is None or window.frontmost or self._clock.now() >= deadline:
                    raise
                log.info("%s; Dota is not in front, starting over", exc)
            await self._bring_loading_to_front()

    async def open_play_panel(self) -> Observation:
        seen = await self.settle({ScreenState.MAIN_MENU, ScreenState.PLAY_PANEL})
        if seen.screen is ScreenState.PLAY_PANEL:
            return seen
        for tries_left in reversed(range(MENU_CLICKS)):
            try:
                return await self.press(seen, "play_dota", {ScreenState.PLAY_PANEL})
            except ActionNotConfirmed as exc:
                if not tries_left:
                    raise ActionNotConfirmed(f"{exc}; {CLICKS_HINT}", exc.frame) from exc
                log.warning("%s; clicking again", exc)
            seen = await self.settle({ScreenState.MAIN_MENU, ScreenState.PLAY_PANEL})
            if seen.screen is ScreenState.PLAY_PANEL:
                break
        return seen

    async def select_mode(self, seen: Observation, mode: Mode) -> Observation:
        """Open the mode's page of the play panel; for Turbo, leave Turbo the only ticked mode."""
        panel = {ScreenState.PLAY_PANEL}
        if mode is Mode.RANKED:
            if "ranked_page" not in seen.facts:
                seen = await self.press(seen, "ranked", panel, want={"ranked_page"})
            return seen
        if "unranked_page" not in seen.facts:
            seen = await self.press(seen, "unranked", panel, want={"unranked_page"})
        if not seen.facts & {"turbo_on", "turbo_off"}:
            raise ActionNotConfirmed("cannot tell whether Turbo is ticked", seen.frame)
        if "turbo_off" in seen.facts:
            seen = await self.press(seen, "turbo", panel, want={"turbo_on"}, park="unranked")
        if "all_pick_on" in seen.facts:
            seen = await self.press(seen, "all_pick", panel, want={"all_pick_off"}, park="unranked")
        return seen

    async def select_roles(self, seen: Observation, roles: Collection[Role]) -> Observation:
        """Leave `roles` the only ones ticked on the Ranked page. The missing are ticked before
        the others are cleared, so the page never stands without a role."""
        if "ranked" in seen.targets:
            await self._wait_for_owner("ranked")
            await self._move(seen.targets["ranked"], "moving to ranked")
            await self._clock.sleep(self._confirm_interval)
            seen = await self._perception.observe()
        for _ in range(ROLE_CLICKS):
            seen = await self._roles_read(seen)
            missing = [role for role in Role if role in roles and f"{role}_off" in seen.facts]
            others = [role for role in Role if role not in roles and f"{role}_on" in seen.facts]
            if not missing and not others:
                return seen
            role = (missing or others)[0]
            want = {f"{role}_{'on' if role in roles else 'off'}"}
            seen = await self.press(seen, role, {ScreenState.PLAY_PANEL}, want, park="ranked")
        raise ActionNotConfirmed("the Ranked roles do not stay as they were set", seen.frame)

    async def _roles_read(self, seen: Observation) -> Observation:
        """A look at the Ranked page that tells of every role whether it is ticked."""
        deadline = self._clock.now() + timedelta(seconds=self._step_timeout)
        while True:
            unread = [role for role in Role if not seen.facts & {f"{role}_on", f"{role}_off"}]
            if not unread:
                return seen
            if self._clock.now() > deadline or seen.screen is not ScreenState.PLAY_PANEL:
                message = f"cannot tell whether these roles are ticked: {', '.join(unread)}"
                raise ActionNotConfirmed(message, seen.frame)
            await self._clock.sleep(self._confirm_interval)
            seen = await self._perception.observe()

    async def _bring_to_front(self) -> WindowInfo:
        log.info("Dota is behind another window or on another Space; bringing it to the front")
        await asyncio.to_thread(self._desktop.bring_dota_to_front)
        return await self._wait_for_window(self._step_timeout, frontmost=True)

    async def _bring_loading_to_front(self) -> WindowInfo:
        """As `_bring_to_front`, tried again while Dota may still be loading; every try waits for
        the owner's hands."""
        deadline = self._clock.now() + timedelta(seconds=LAUNCH_FRONT_S)
        while True:
            await self._wait_for_owner("bring_dota_to_front")
            try:
                return await self._bring_to_front()
            except (ActionNotConfirmed, OSError) as exc:
                if self._clock.now() >= deadline:
                    raise
                log.info("%s; trying again", exc)
            await self._clock.sleep(1.0)
            window = await asyncio.to_thread(self._desktop.dota_window)
            if window is not None and window.frontmost:
                return window

    async def cancel_search(self) -> None:
        window = await asyncio.to_thread(self._desktop.dota_window)
        if window is not None and not window.frontmost:
            await self._bring_to_front()
        seen = await self.settle({ScreenState.QUEUE_SEARCHING})
        menu = {ScreenState.MAIN_MENU, ScreenState.PLAY_PANEL}
        await self.press(seen, "cancel", menu, urgent=True)

    async def accept_match(self) -> Observation | None:
        """Click ACCEPT until its dialog is gone, taking the front if Dota lost it.

        The detector never names a point on a decline control, and every click follows a fresh
        look that still shows the dialog.
        """
        deadline = self._clock.now() + timedelta(seconds=ACCEPT_TRY_S)
        await self._wait_for_owner("accept", urgent=True)
        clicked = gone = False
        trouble = "ACCEPT was not located"
        frame: str | None = None
        while self._clock.now() <= deadline:
            pause = self._confirm_interval
            try:
                window = await asyncio.to_thread(self._desktop.dota_window)
                if window is not None and not window.frontmost:
                    await self._bring_to_front()
                seen = await self._perception.observe()
                frame = seen.frame
                if seen.screen is ScreenState.MATCH_FOUND:
                    gone = False
                    if "accept" in seen.targets:
                        await self._click(seen.targets["accept"], "accept")
                        clicked, pause = True, ACCEPT_RECHECK_S
                        trouble = "clicking ACCEPT did not close it"
                elif NO_FRAME not in seen.facts:
                    if gone:
                        return seen if clicked else None
                    gone = True
            except (ActionNotConfirmed, OSError) as exc:
                log.warning("accept: %s; trying again", exc)
                trouble = str(exc)
            await self._clock.sleep(pause)
        message = f"the match-found dialog is still open after {ACCEPT_TRY_S:.0f} s: {trouble}"
        raise ActionNotConfirmed(message, frame)

    async def show_client(self) -> None:
        window = await asyncio.to_thread(self._desktop.dota_window)
        if window is not None and not window.frontmost:
            await self._wait_for_owner("bring_dota_to_front")
            await self._bring_to_front()

    async def pick_hero(self, hero: Hero) -> Observation | None:
        """Type the hero's letters, click the portrait they find, check whose it is, LOCK IN.

        None only when the screen shows that the hero is not to be had; anything in doubt is an
        ActionNotConfirmed. Input waits for the owner's hands for as long as they are on the Mac:
        an owner who is there may be picking.
        """
        try:
            return await self._pick_hero(hero)
        except _HasHero as exc:
            return exc.seen

    async def _pick_hero(self, hero: Hero) -> Observation | None:
        _, draft = await self._our_turn(hero.name)
        if draft.shown != hero.key and not await self._select(hero, draft):
            return None

        def ready(now: Observation) -> bool:
            shown = now.draft is not None and now.draft.shown == hero.key
            return shown and not (now.draft and now.draft.shown_banned) and "lock_in" in now.targets

        if await self._draft_until(ready, SELECT_S) is None:
            seen, draft = await self._our_turn(hero.name)
            if draft.shown != hero.key:
                message = f"the right panel no longer shows {hero.name}"
                raise ActionNotConfirmed(message, seen.frame)
            if not ready(seen):
                why = "banned" if draft.shown_banned else "taken: LOCK IN stays grey"
                log.info("%s is %s", hero.name, why)
                return None
        return await self._press_pick("lock_in", ready)

    async def pick_random(self) -> Observation | None:
        try:
            await self._our_turn("a random hero")
        except _HasHero as exc:
            return exc.seen

        def ready(now: Observation) -> bool:
            return "random" in now.targets

        if await self._draft_until(ready, SELECT_S) is None:
            log.info("RANDOM is grey")
            return None
        return await self._press_pick("random", ready)

    async def _our_turn(self, what: str) -> tuple[Observation, Draft]:
        """A fresh look, once the owner's hands are off, that lets the owner pick; raises
        `_HasHero` when they already have."""
        await self._wait_for_owner(f"picking {what}")
        window = await asyncio.to_thread(self._desktop.dota_window)
        if window is not None and not window.frontmost:
            await self._bring_to_front()
        seen = await self._perception.observe()
        if seen.draft is not None and seen.draft.has_hero:
            raise _HasHero(seen)
        if seen.draft is None or not seen.draft.our_turn:
            raise TurnOver(f"no turn to pick {what}", seen.frame)
        return seen, seen.draft

    async def _select(self, hero: Hero, draft: Draft) -> bool:
        """Have the right panel show `hero`; False when the grid does not have him."""
        letters = search_letters(hero)
        if not await self._search(hero, letters, draft):
            log.info("%s is not in the hero grid, or banned", hero.name)
            return False
        clicked: list[Point] = []
        while len(clicked) < MAX_PORTRAITS:
            # A fresh look before every click: the owner may have had the mouse for a while.
            seen, draft = await self._our_turn(hero.name)
            if draft.shown == hero.key:
                return True
            if clicked and not (draft.shown and finds(letters, catalogue()[draft.shown])):
                message = f"a click on a portrait for {hero.name} selected nothing"
                raise ActionNotConfirmed(message, seen.frame)
            fresh = (at for at in draft.found if not any(_same_spot(at, old) for old in clicked))
            portrait = next(fresh, None)
            if portrait is None:
                break
            clicked.append(portrait)
            await self._click(portrait, f"a portrait for {hero.name}")
            await self._draft_until(
                lambda now: now.draft is not None and now.draft.shown == hero.key, SELECT_S
            )
        if not clicked:
            raise ActionNotConfirmed(f"the search for {hero.name} is gone from the grid")
        log.info("none of the portraits found by %s is %s", letters, hero.name)
        return False

    async def _search(self, hero: Hero, letters: str, draft: Draft) -> bool:
        """Type `letters` into the grid; False when they reached it and found no portrait."""
        if self._typed or draft.found:
            await self._erase()
            await self._clock.sleep(DRAFT_LOOK_S)
            _, draft = await self._our_turn(hero.name)
        while True:
            log.info("typing %s to find %s", letters, hero.name)
            self._typed = True
            await self._keys(self._desktop.type_letters, letters)
            lit = await self._draft_until(lambda now: bool(now.draft and now.draft.found), SEARCH_S)
            if lit is not None:
                return True
            seen, dimmed = await self._our_turn(hero.name)
            if dimmed.grid_level <= SEARCH_DIMS * draft.grid_level:
                return False
            # The letters joined a search that had found nothing, or went elsewhere, to the chat
            # for one. Either way they are taken back, and only a grid that lights up had them.
            await self._erase()
            brighter = dimmed.grid_level / SEARCH_DIMS
            cleared = await self._draft_until(partial(_grid_at_least, brighter), SEARCH_S)
            if cleared is None:
                message = f"typing {letters} did not reach the hero grid"
                raise ActionNotConfirmed(message, seen.frame)
            _, draft = await self._our_turn(hero.name)

    async def _erase(self) -> None:
        await self._keys(self._desktop.erase, LONGEST_SEARCH)
        self._typed = False

    async def _press_pick(
        self, target: str, ready: Callable[[Observation], bool]
    ) -> Observation | None:
        """Press LOCK IN or RANDOM until the screen shows the owner's hero; every press follows
        a fresh look on which `ready` still holds."""
        frame: str | None = None
        for _ in range(PRESS_TRIES):
            await self._wait_for_owner(target)
            seen = await self._perception.observe()
            frame = seen.frame
            if seen.draft is not None and seen.draft.has_hero:
                return seen
            if not ready(seen):
                raise TurnOver(f"{target} was no longer on offer", frame)
            await self._click(seen.targets[target], target)
            picked = await self._draft_until(
                lambda now: now.draft is not None and now.draft.has_hero, LOCK_S
            )
            if picked is not None:
                return picked
        raise ActionNotConfirmed(f"pressing {target} picked no hero", frame)

    async def _draft_until(
        self, test: Callable[[Observation], bool], timeout: float
    ) -> Observation | None:
        """The second of two looks in a row that pass `test`, or None after `timeout`."""
        deadline = self._clock.now() + timedelta(seconds=timeout)
        passed = False
        while True:
            seen = await self._perception.observe()
            if test(seen):
                if passed:
                    return seen
                passed = True
            else:
                passed = False
                if self._clock.now() > deadline:
                    return None
            await self._clock.sleep(DRAFT_LOOK_S)

    async def _keys[T](self, press: Callable[[T], None], what: T) -> None:
        """Send keys, only while Dota is the front window: they go to whatever is."""
        window = await asyncio.to_thread(self._desktop.dota_window)
        if window is None or not window.frontmost:
            raise ActionNotConfirmed("Dota is not the front window; not typing")
        await asyncio.to_thread(press, what)
        self._last_input = self._clock.now()

    def describe_point(self, at: Point) -> str:
        window = self._desktop.dota_window()
        if window is None:
            return f"window ({at.x:.3f}, {at.y:.3f}); no Dota window on screen"
        point = window.to_screen(at)
        return f"screen point ({point.x:.0f}, {point.y:.0f}), window ({at.x:.3f}, {at.y:.3f})"

    async def press(
        self,
        seen: Observation,
        target: str,
        expect: Collection[ScreenState],
        want: Collection[str] = (),
        *,
        still: Collection[str] = (),
        urgent: bool = False,
        park: str | None = None,
    ) -> Observation:
        """Click `target` on the screen `seen` shows, then wait for one of `expect` showing `want`.

        The screen is looked at once more right before the click, after any wait for the owner,
        and the click is dropped if it no longer shows `seen`'s state with that target, or lacks
        a fact in `still`. An
        `urgent` click waits for the owner's hands only briefly. The cursor is then left on the
        target `park`: a checkbox under it glows and may not read as empty.
        """
        if target not in seen.targets:
            message = f"{target} was not found on the {seen.screen} screen"
            raise ActionNotConfirmed(message, seen.frame)
        await self._wait_for_owner(target, urgent=urgent)
        now = await self._perception.observe()
        at = now.targets.get(target)
        if now.screen is not seen.screen or at is None:
            message = (
                f"before clicking {target} the screen changed from {seen.screen} to {now.screen}"
            )
            raise _NotClicked(message, now.frame)
        if not now.facts.issuperset(still):
            lacking = ", ".join(sorted(set(still) - now.facts))
            raise _NotClicked(f"before clicking {target} the screen lacks {lacking}", now.frame)
        await self._click(at, target)
        if park is not None and park in now.targets:
            await self._move(now.targets[park], f"moving to {park}")
        try:
            return await self.settle(expect, want)
        except ActionNotConfirmed as exc:
            raise ActionNotConfirmed(f"after clicking {target}: {exc}", exc.frame) from exc

    async def settle(
        self, expect: Collection[ScreenState], want: Collection[str] = ()
    ) -> Observation:
        """The first observation that agrees with the one before on a state in `expect`, both
        showing every fact in `want`. A match found instead stops the wait at once, so the
        session can answer it."""
        deadline = self._clock.now() + timedelta(seconds=self._step_timeout)
        previous: ScreenState | None = None
        while True:
            seen = await self._perception.observe()
            current = seen.screen if seen.facts.issuperset(want) else None
            if current in expect and current is previous:
                return seen
            found = seen.screen is ScreenState.MATCH_FOUND and seen.screen not in expect
            if found or self._clock.now() > deadline:
                wanted = " or ".join(sorted(expect))
                if want:
                    wanted += f" with {', '.join(sorted(want))}"
                facts = f" ({', '.join(sorted(seen.facts))})" if seen.facts else ""
                raise ActionNotConfirmed(
                    f"expected {wanted} within {self._step_timeout:.0f} s; the screen shows "
                    f"{seen.screen}{facts}",
                    seen.frame,
                )
            previous = current
            await self._clock.sleep(self._confirm_interval)

    async def _check_queued_mode(self, seen: Observation, mode: Mode) -> None:
        """Read the queue line; a queue for another mode, or one never read, is cancelled."""
        deadline = self._clock.now() + timedelta(seconds=self._step_timeout)
        while not seen.facts & QUEUE_MODES and self._clock.now() <= deadline:
            await self._clock.sleep(self._confirm_interval)
            seen = await self._perception.observe()
            if seen.screen is not ScreenState.QUEUE_SEARCHING:
                return  # a match found already; the session watches for it
        shown = seen.facts & QUEUE_MODES
        if mode is Mode.TURBO:
            right = shown == {"queue_turbo"}
        else:
            right = "queue_ranked" in shown and "queue_turbo" not in shown
        if right:
            return
        queued = ", ".join(sorted(shown)) if shown else "a mode the queue line did not show"
        await self.cancel_search()
        raise ActionNotConfirmed(f"queued {queued} instead of {mode}; search cancelled", seen.frame)

    async def hover(self, at: Point) -> None:
        window = await asyncio.to_thread(self._desktop.dota_window)
        if window is not None and not window.frontmost:
            await self._bring_to_front()
        await self._wait_for_owner("hover", urgent=True)
        await self._move(at, "hovering")

    async def _move(self, at: Point, what: str) -> None:
        point = await self._target(at, what)
        await asyncio.to_thread(self._desktop.move, point)
        self._last_input = self._clock.now()

    async def _target(self, at: Point, what: str) -> ScreenPoint:
        """The screen point of `at`, only while Dota is the front window and shows it."""
        window = await asyncio.to_thread(self._desktop.dota_window)
        if window is None or not window.frontmost:
            raise _NotClicked(f"Dota is not the front window; not {what}")
        point = window.to_screen(at)
        if not window.contains(point):
            raise _NotClicked(f"{point} is outside the Dota window; not {what}")
        return point

    async def _click(self, at: Point, what: str) -> None:
        point = await self._target(at, f"clicking {what}")
        log.info("click %s at screen point (%.0f, %.0f)", what, point.x, point.y)
        await asyncio.to_thread(self._desktop.click, point)
        self._last_input = self._clock.now()

    async def _wait_for_owner(self, what: str, *, urgent: bool = False) -> None:
        """Hold input while the owner is using the Mac; give up after OWNER_WAIT_S, or, when
        `urgent`, go ahead after SHORT_OWNER_WAIT_S."""
        limit = SHORT_OWNER_WAIT_S if urgent else OWNER_WAIT_S
        deadline = self._clock.now() + timedelta(seconds=limit)
        waiting = False
        while self._owner_active():
            if self._clock.now() > deadline:
                if urgent:
                    log.info("the owner is still using the Mac; doing %s now", what)
                    return
                message = f"the owner kept using the Mac for {limit:.0f} s; not doing {what}"
                raise ActionNotConfirmed(message)
            if not waiting:
                log.info("owner input in the last %.0f s; holding input", OWNER_IDLE_S)
                waiting = True
            await self._clock.sleep(0.5)

    def _owner_active(self) -> bool:
        idle = self._desktop.seconds_since_input()
        if idle >= OWNER_IDLE_S:
            return False
        if self._last_input is None:
            return True
        # Our own events reset the idle timer too; input newer than ours is the owner's.
        ours = (self._clock.now() - self._last_input).total_seconds()
        return idle < ours - 0.25

    async def _wait_for_window(self, timeout: float, *, frontmost: bool = False) -> WindowInfo:
        deadline = self._clock.now() + timedelta(seconds=timeout)
        while True:
            window = await asyncio.to_thread(self._desktop.dota_window)
            if window is not None and (window.frontmost or not frontmost):
                return window
            if self._clock.now() > deadline:
                state = "in front" if frontmost else "on screen"
                raise ActionNotConfirmed(f"no Dota window {state} after {timeout:.0f} s")
            await self._clock.sleep(1.0)


def _same_spot(a: Point, b: Point) -> bool:
    return abs(a.x - b.x) < 0.01 and abs(a.y - b.y) < 0.01


def _grid_at_least(level: float, seen: Observation) -> bool:
    return seen.draft is not None and seen.draft.grid_level >= level
