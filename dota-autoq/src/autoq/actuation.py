"""Actuation: the input actions the orchestrator asks for. It performs, never decides."""

import asyncio
import logging
from collections.abc import Collection
from datetime import datetime, timedelta
from typing import Protocol

from autoq.clock import Clock
from autoq.desktop import ScreenPoint, WindowInfo
from autoq.perception import NO_FRAME, Observation, Perception, ScreenState
from autoq.perception.layout import Point
from autoq.session import Mode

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
QUEUE_MODES = frozenset({"queue_turbo", "queue_ranked", "queue_all_pick"})
"""Facts the queue line gives about the queued mode."""


class ActionNotConfirmed(Exception):
    """An action whose effect the next observed screen did not show; `frame` is the evidence."""

    def __init__(self, message: str, frame: str | None = None) -> None:
        super().__init__(message)
        self.frame = frame


class Desktop(Protocol):
    """The Mac as live actuation sees it; `autoq.desktop.MacDesktop` is the real one."""

    def dota_window(self) -> WindowInfo | None: ...

    def launch_dota(self) -> None: ...

    def bring_dota_to_front(self) -> None: ...

    def seconds_since_input(self) -> float: ...

    def move(self, point: ScreenPoint) -> None: ...

    def click(self, point: ScreenPoint) -> None: ...


class Actuation(Protocol):
    async def ensure_client(self) -> None: ...

    async def start_search(self, mode: Mode) -> None: ...

    async def cancel_search(self) -> None: ...

    async def accept_match(self) -> Observation | None:
        """Accept the match on screen; the screen after it, or None if the dialog went before
        any click, answered by the owner or timed out."""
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

    async def start_search(self, mode: Mode) -> None:
        self._record(f"start_search:{mode}")

    async def cancel_search(self) -> None:
        self._record("cancel_search")

    async def accept_match(self) -> Observation | None:
        self._record("accept_match")
        return Observation(ScreenState.UNKNOWN, confidence=0.0, frame="dry-run")

    async def hover(self, at: Point) -> None:
        self._record(f"hover({at.x:.3f},{at.y:.3f})")

    def describe_point(self, at: Point) -> str:
        return f"window ({at.x:.3f}, {at.y:.3f})"

    def _record(self, action: str) -> None:
        self.actions.append(action)
        log.info("dry-run action %s", action)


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

    async def start_search(self, mode: Mode) -> None:
        """Main menu, then the play panel, then the mode, then Find Match; each step verified.

        A queue for another mode than `mode` is cancelled at once and reported.
        """
        seen = await self.open_play_panel()
        seen = await self.select_mode(seen, mode)
        found = {ScreenState.QUEUE_SEARCHING, ScreenState.MATCH_FOUND}
        seen = await self.press(seen, "find_match", found)
        if seen.screen is ScreenState.QUEUE_SEARCHING:
            await self._check_queued_mode(seen, mode)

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
        """Open the mode's page of the play panel; for Turbo, leave Turbo the only ticked mode.

        Ranked roles are never touched (spec: the owner's queue choices stay as set).
        """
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
            seen = await self.press(seen, "turbo", panel, want={"turbo_on"})
        if "all_pick_on" in seen.facts:
            seen = await self.press(seen, "all_pick", panel, want={"all_pick_off"})
        return seen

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
        urgent: bool = False,
    ) -> Observation:
        """Click `target` on the screen `seen` shows, then wait for one of `expect` showing `want`.

        The screen is looked at once more right before the click, after any wait for the owner,
        and the click is dropped if it no longer shows `seen`'s state with that target. An
        `urgent` click waits for the owner's hands only briefly.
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
            raise ActionNotConfirmed(message, now.frame)
        await self._click(at, target)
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
        point = await self._target(at, "hovering")
        await asyncio.to_thread(self._desktop.move, point)
        self._last_input = self._clock.now()

    async def _target(self, at: Point, what: str) -> ScreenPoint:
        """The screen point of `at`, only while Dota is the front window and shows it."""
        window = await asyncio.to_thread(self._desktop.dota_window)
        if window is None or not window.frontmost:
            raise ActionNotConfirmed(f"Dota is not the front window; not {what}")
        point = window.to_screen(at)
        if not window.contains(point):
            raise ActionNotConfirmed(f"{point} is outside the Dota window; not {what}")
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
