"""Orchestrator: owns the session state machine and is the only place decisions are made."""

import asyncio
import logging
import uuid
from collections.abc import Awaitable, Callable, Collection
from dataclasses import dataclass, field
from datetime import datetime, timedelta

from autoq.actuation import ActionNotConfirmed, Actuation
from autoq.clock import Clock
from autoq.events import EventBus
from autoq.history import HistoryStore
from autoq.perception import NO_FRAME, NO_WINDOW, Observation, Perception, ScreenState
from autoq.perception.layout import Point
from autoq.session import Outcome, SessionSettings, SessionState, Transition

log = logging.getLogger(__name__)

ACCEPT_FALLBACK = Point(0.5, 0.474)
"""ACCEPT's centre in the research frames, at every aspect; used when OCR did not locate it."""
SEARCHING = frozenset({SessionState.START_SEARCH, SessionState.QUEUEING})
"""States in which FIND MATCH may have been pressed, so a queue may be running."""
STARTED_AFTER_S = 45.0
"""A match counts as started once neither its dialog nor the queue has shown for this long, which
is longer than Dota gives the other players to accept."""
MATCH_WATCH_S = 300.0
"""The watch after a match is found ends here at the latest; while Dota is hidden, a requeue may
be running, so then it goes on until the max queue time."""
CANCEL_RETRY_S = 60.0
"""Between tries to cancel a queue that has reached the max queue time."""
MENU_SHOWN_S = 300.0
"""From a Dota window to its main menu; longer means a game is on, so nothing is started."""
QUEUE_SHOWN_S = 30.0
"""From a confirmed Find Match to the queue as the session sees it."""
QUEUE_GONE_S = 10.0
"""The menu without a queue for this long means the owner cancelled the search in Dota."""
CLOSED_S = 30.0
"""Dota without a window for this long is closed, and its queue is gone with it."""
BLIND_WARN_S = 10.0
"""Not seeing Dota for this long is logged: a match found now would be missed."""
MENU = frozenset({ScreenState.MAIN_MENU, ScreenState.PLAY_PANEL})
DIALOG = frozenset({ScreenState.MATCH_FOUND, ScreenState.WAITING_FOR_PLAYERS})


class SessionAlreadyRunning(Exception):
    def __init__(self, session_id: str) -> None:
        super().__init__(f"session {session_id} is already running")
        self.session_id = session_id


class NoActiveSession(Exception):
    def __init__(self) -> None:
        super().__init__("no session is running")


class CancelRefused(Exception):
    """A cancel outside Queueing: before it nothing is queued, after it a match may be found."""

    def __init__(self, state: SessionState) -> None:
        super().__init__(f"a session can be cancelled only while queueing; it is in {state}")
        self.state = state


@dataclass
class _Run:
    session_id: str
    settings: SessionSettings
    perception: Perception
    actuation: Actuation
    seq: int = 0
    last_frame: str | None = None
    looked_at: datetime | None = None
    """When the last look began."""
    shown: ScreenState | None = None
    shown_since: datetime | None = None
    """When the screen now `shown` was first seen."""
    cancel_at: datetime | None = None
    """When the max queue time runs out; set at the first queue of the session."""
    blind_since: datetime | None = None
    blind_logged: bool = False
    closed_since: datetime | None = None
    task: asyncio.Task[None] | None = field(default=None, repr=False)


class Orchestrator:
    def __init__(
        self,
        *,
        history: HistoryStore,
        bus: EventBus,
        clock: Clock,
        look_interval: float,
        confirm_interval: float,
        max_queue: float = 45 * 60.0,
    ) -> None:
        self._history = history
        self._bus = bus
        self._clock = clock
        self._look_interval = look_interval
        self._confirm_interval = confirm_interval
        self._max_queue = max_queue
        self._state = SessionState.IDLE
        self._run: _Run | None = None
        self._command_lock = asyncio.Lock()

    @property
    def state(self) -> SessionState:
        return self._state

    @property
    def session_id(self) -> str | None:
        """The running session, if any."""
        return self._run.session_id if self._run else None

    async def start(
        self, settings: SessionSettings, perception: Perception, actuation: Actuation
    ) -> str:
        """Create a session and drive it in the background; returns the session id."""
        if self._run is not None:
            raise SessionAlreadyRunning(self._run.session_id)
        run = _Run(uuid.uuid4().hex, settings, perception, actuation)
        self._run = run
        self._history.create_session(run.session_id, settings, self._clock.now())
        self._transition(run, SessionState.ENSURE_CLIENT, "command:start", None)
        run.task = asyncio.create_task(self._drive(run), name=f"session-{run.session_id}")
        return run.session_id

    async def cancel(self) -> None:
        """Stop the search while queueing (ADR 0003: never after a match is found).

        If the cancel click fails, the session goes on watching the queue and the error is raised.
        """
        async with self._command_lock:
            run = self._run
            if run is None:
                raise NoActiveSession()
            if self._state is not SessionState.QUEUEING:
                raise CancelRefused(self._state)
            await self._stop_driving(run)
            try:
                await run.actuation.cancel_search()
            except BaseException:
                run.task = asyncio.create_task(
                    self._drive(run, self._watch_queue), name=f"session-{run.session_id}"
                )
                raise
            self._cancelled(run, "command:cancel")

    async def shutdown(self) -> None:
        """End a running session when the daemon stops, cancelling the search if one may run."""
        async with self._command_lock:
            run = self._run
            if run is None:
                return
            await self._stop_driving(run)
            if self._state not in SEARCHING:
                self._end(run, Outcome.INTERRUPTED, "daemon_shutdown")
                return
            failure = await self._leave_no_queue(run)
            if failure is None:
                self._cancelled(run, "daemon_shutdown")
            else:
                self._end(run, Outcome.INTERRUPTED, "daemon_shutdown", run.last_frame, failure)

    def _cancelled(self, run: _Run, trigger: str) -> None:
        self._transition(run, SessionState.CANCELLED, trigger, run.last_frame)
        self._end(run, Outcome.CANCELLED, "session_end")

    async def _leave_no_queue(self, run: _Run) -> str | None:
        """Cancel the search if the screen shows one (ADR 0003: a queue left behind finds a
        match nobody accepts); None when cancelled, else why not."""
        try:
            await run.actuation.cancel_search()
        except Exception as exc:
            log.warning("session %s: no search cancelled: %s", run.session_id, exc)
            return f"no search cancelled: {exc}"
        return None

    async def _stop_driving(self, run: _Run) -> None:
        if run.task is not None and not run.task.done():
            run.task.cancel()
            await asyncio.wait({run.task})

    def _end(
        self,
        run: _Run,
        outcome: Outcome,
        trigger: str,
        frame: str | None = None,
        detail: str | None = None,
    ) -> None:
        self._transition(run, SessionState.IDLE, trigger, frame, detail)
        self._history.end_session(run.session_id, outcome, self._clock.now())
        self._run = None

    async def _drive(
        self, run: _Run, steps: Callable[[_Run], Awaitable[None]] | None = None
    ) -> None:
        try:
            await (steps or self._walk)(run)
        except Exception as exc:
            # Until Recover exists (ticket 11) a failed session ends instead of wedging the daemon.
            log.exception("session %s failed", run.session_id)
            frame = exc.frame if isinstance(exc, ActionNotConfirmed) else None
            trigger = f"error:{type(exc).__name__}"
            detail = str(exc)
            if self._state in SEARCHING:
                failure = await self._leave_no_queue(run)
                detail += "; search cancelled" if failure is None else f"; {failure}"
            self._end(run, Outcome.FAILED, trigger, frame or run.last_frame, detail or None)

    async def _walk(self, run: _Run) -> None:
        await run.actuation.ensure_client()
        seen = await self._await_screen(run, MENU, MENU_SHOWN_S)
        self._transition(run, SessionState.START_SEARCH, f"screen:{seen.screen}", seen.frame)
        await run.actuation.start_search(run.settings.mode)
        found = {ScreenState.QUEUE_SEARCHING, ScreenState.MATCH_FOUND}
        seen = await self._await_screen(run, found, QUEUE_SHOWN_S)
        run.cancel_at = self._clock.now() + timedelta(seconds=self._max_queue)
        if seen.screen is ScreenState.QUEUE_SEARCHING:
            self._transition(run, SessionState.QUEUEING, f"screen:{seen.screen}", seen.frame)
            await self._watch_queue(run)
        else:
            await self._watch_queue(run, seen)

    async def _watch_queue(self, run: _Run, found: Observation | None = None) -> None:
        """Wait for a match and answer it, again after every requeue, until a match starts."""
        while True:
            found = found or await self._await_match(run)
            if found is None:
                return
            after = await self._answer_match(run, found)
            if after is None:
                return
            if after.screen is ScreenState.QUEUE_SEARCHING:
                self._transition(run, SessionState.QUEUEING, "requeue", after.frame)
                found = None
            else:
                found = after

    async def _await_match(self, run: _Run) -> Observation | None:
        """The match-found screen, or None when the search was cancelled: here at the max queue
        time, or by the owner in Dota. A match that started without the program ends the session."""
        previous: ScreenState | None = None
        dialog_possible = False
        menu_since: datetime | None = None
        while True:
            seen = await self._observe(run)
            now = self._clock.now()
            if self._closed(run):
                self._cancelled(run, "dota_closed")
                return None
            overdue = run.cancel_at is not None and now >= run.cancel_at
            if seen.screen is ScreenState.MATCH_FOUND:
                if previous is seen.screen:
                    return seen
            elif overdue and await self._cancel_overdue(run):
                return None
            # Without a gap since the last sight of the queue, a draft is one the owner watches.
            if seen.screen is ScreenState.QUEUE_SEARCHING:
                dialog_possible = False
            elif NO_FRAME in seen.facts or seen.screen in DIALOG:
                dialog_possible = True
            if seen.screen is ScreenState.IN_MATCH and previous is seen.screen and dialog_possible:
                detail = "a match started without the program: it did not see the dialog in time"
                self._end(run, Outcome.MISSED, f"screen:{seen.screen}", seen.frame, detail)
                return None
            if seen.screen in MENU:
                menu_since = menu_since or now
                if (now - menu_since).total_seconds() >= QUEUE_GONE_S:
                    self._cancelled(run, f"screen:{seen.screen}")
                    return None
            else:
                menu_since = None
            await self._pause(run, previous, seen.screen)
            previous = seen.screen

    async def _cancel_overdue(self, run: _Run) -> bool:
        """Cancel at the max queue time. A failure is tried again later and never ends the
        session: a queue nobody watches finds a match nobody accepts (ADR 0003)."""
        async with self._command_lock:
            try:
                await run.actuation.cancel_search()
            except Exception as exc:
                log.warning("max queue time: the cancel failed, watching on: %s", exc)
                run.cancel_at = self._clock.now() + timedelta(seconds=CANCEL_RETRY_S)
                return False
            self._cancelled(run, "max_queue_time")
            return True

    async def _answer_match(self, run: _Run, seen: Observation) -> Observation | None:
        """Accept (a rehearsal only announces the click), then watch what follows.

        Returns the queue after a requeue, or the next match's dialog; None once the session ended.
        """
        first_seen = run.shown_since or self._clock.now()
        rehearsal = run.settings.rehearsal
        detail = self._announcement(run, seen) if rehearsal else None
        if detail is not None:
            log.warning("%s, frame %s", detail, seen.frame)
        self._transition(run, SessionState.MATCH_FOUND, f"screen:{seen.screen}", seen.frame, detail)
        if rehearsal:
            await self._hover_accept(run, seen)
            return await self._watch_match(run, Outcome.REHEARSED)
        after = await run.actuation.accept_match()
        if after is None:
            log.warning("session %s: the dialog closed before the accept click", run.session_id)
        else:
            run.last_frame = after.frame
            took = (self._clock.now() - first_seen).total_seconds()
            detail = f"accepted; the dialog was closed {took:.1f} s after it was first seen"
            self._transition(run, SessionState.ACCEPTED, "action:accept", after.frame, detail)
        return await self._watch_match(run, Outcome.ACCEPTED)

    async def _hover_accept(self, run: _Run, seen: Observation) -> None:
        """Show the owner where the click would go; a cursor that cannot get there is no failure."""
        accept = seen.targets.get("accept")
        if accept is None:
            return
        try:
            await run.actuation.hover(accept)
        except (ActionNotConfirmed, OSError) as exc:
            log.warning("rehearsal: the cursor is not on ACCEPT: %s", exc)
        else:
            log.warning("rehearsal: the cursor is on ACCEPT, ready to click; not clicking")

    def _announcement(self, run: _Run, seen: Observation) -> str:
        if "accept_on_decline" in seen.facts:
            return "rehearsal: ACCEPT not read and its usual spot is a decline control; no click"
        accept = seen.targets.get("accept")
        where = run.actuation.describe_point(accept or ACCEPT_FALLBACK)
        if accept is None:
            located = "ACCEPT not read; default spot"
        elif "accept_guessed" in seen.facts:
            located = "ACCEPT not read; placed under the title"
        else:
            located = "located by OCR"
        return f"rehearsal: about to accept, clicking ACCEPT at {where} ({located}); not clicking"

    async def _watch_match(self, run: _Run, started: Outcome) -> Observation | None:
        """After a match was found: the queue again, or the next dialog, confirmed by two frames;
        None once neither came back and the session ended with `started`."""
        give_up_at = self._clock.now() + timedelta(seconds=MATCH_WATCH_S)
        dialog_gone = False
        previous: ScreenState | None = None
        away_since: datetime | None = None
        await self._clock.sleep(self._confirm_interval)
        while True:
            seen = await self._observe(run)
            confirmed = seen.screen is previous
            if confirmed and seen.screen is ScreenState.QUEUE_SEARCHING:
                return seen
            if confirmed and seen.screen is ScreenState.MATCH_FOUND and dialog_gone:
                return seen
            now = self._clock.now()
            if self._closed(run):
                self._end(run, started, "dota_closed", seen.frame)
                return None
            hidden = NO_FRAME in seen.facts
            if hidden or seen.screen in DIALOG or seen.screen is ScreenState.QUEUE_SEARCHING:
                away_since = None
            else:
                away_since = away_since or now
                if (now - away_since).total_seconds() >= STARTED_AFTER_S:
                    self._match_left(run, seen, started)
                    return None
            if confirmed and seen.screen is ScreenState.IN_MATCH:
                self._match_left(run, seen, started)
                return None
            if confirmed and not hidden and seen.screen is not ScreenState.MATCH_FOUND:
                dialog_gone = True
            if now >= give_up_at and (not hidden or now >= (run.cancel_at or now)):
                detail = "Dota was out of sight; whether the match started is unknown"
                self._end(
                    run, started, "match_watch_timeout", seen.frame, detail if hidden else None
                )
                return None
            await self._pause(run, previous, seen.screen)
            previous = seen.screen

    def _match_left(self, run: _Run, seen: Observation, started: Outcome) -> None:
        trigger = f"screen:{seen.screen}"
        if seen.screen in MENU and started is Outcome.ACCEPTED:
            detail = "no match started: Dota is back in the menu without a queue"
            self._end(run, Outcome.FAILED, trigger, seen.frame, detail)
        else:
            self._end(run, started, trigger, seen.frame)

    async def _await_screen(
        self, run: _Run, targets: Collection[ScreenState], timeout: float
    ) -> Observation:
        """Wait until two consecutive frames show the same state from `targets` (the debounce)."""
        deadline = self._clock.now() + timedelta(seconds=timeout)
        previous: ScreenState | None = None
        while True:
            seen = await self._observe(run)
            if seen.screen in targets and previous is seen.screen:
                return seen
            if self._clock.now() > deadline:
                wanted = " or ".join(sorted(targets))
                message = f"no {wanted} within {timeout:.0f} s; the screen shows {seen.screen}"
                raise ActionNotConfirmed(message, seen.frame)
            await self._pause(run, previous, seen.screen)
            previous = seen.screen

    async def _pause(self, run: _Run, previous: ScreenState | None, current: ScreenState) -> None:
        """Look again soon after the screen changed, to confirm it; otherwise at the steady rate.

        The interval runs from the start of the last look, so a slow look does not stretch it.
        """
        interval = self._look_interval if current is previous else self._confirm_interval
        now = self._clock.now()
        spent = (now - (run.looked_at or now)).total_seconds()
        await self._clock.sleep(max(0.0, interval - spent))

    async def _observe(self, run: _Run) -> Observation:
        run.looked_at = self._clock.now()
        seen = await run.perception.observe()
        run.last_frame = seen.frame
        if seen.screen is not run.shown:
            run.shown, run.shown_since = seen.screen, run.looked_at
        self._note_sight(run, seen)
        run.closed_since = run.closed_since or run.looked_at if NO_WINDOW in seen.facts else None
        return seen

    def _closed(self, run: _Run) -> bool:
        since = run.closed_since
        return since is not None and (self._clock.now() - since).total_seconds() >= CLOSED_S

    def _note_sight(self, run: _Run, seen: Observation) -> None:
        """Log once when Dota has been out of sight for a while, and once when it is back."""
        if NO_FRAME not in seen.facts:
            if run.blind_logged:
                log.warning("session %s: Dota is visible again", run.session_id)
            run.blind_since, run.blind_logged = None, False
            return
        now = self._clock.now()
        run.blind_since = run.blind_since or now
        if not run.blind_logged and (now - run.blind_since).total_seconds() >= BLIND_WARN_S:
            log.warning("session %s: cannot see Dota (%s)", run.session_id, seen.frame)
            run.blind_logged = True

    def _transition(
        self,
        run: _Run,
        to_state: SessionState,
        trigger: str,
        frame: str | None,
        detail: str | None = None,
    ) -> None:
        run.seq += 1
        transition = Transition(
            session_id=run.session_id,
            seq=run.seq,
            from_state=self._state,
            to_state=to_state,
            at=self._clock.now(),
            trigger=trigger,
            frame=frame,
            detail=detail,
        )
        self._state = to_state
        self._history.record_transition(transition)
        log.info(
            "transition session=%s %s -> %s at=%s trigger=%s frame=%s%s",
            run.session_id,
            transition.from_state,
            to_state,
            transition.at.isoformat(),
            trigger,
            frame or "-",
            f" detail={detail}" if detail else "",
        )
        self._bus.publish(transition)
