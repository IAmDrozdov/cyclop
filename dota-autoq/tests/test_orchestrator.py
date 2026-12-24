import asyncio
import logging
from collections.abc import AsyncIterator, Collection
from datetime import timedelta
from pathlib import Path

import pytest
from fakes import T0, FailingPerception, FakeClock, ScriptedPerception, Seen, drafting, seen

from autoq.actuation import ActionNotConfirmed, DryRunActuation
from autoq.events import EventBus
from autoq.history import HistoryStore
from autoq.orchestrator import CancelRefused, NoActiveSession, Orchestrator, SessionAlreadyRunning
from autoq.perception import Observation, ScreenState
from autoq.perception.draft import Phase
from autoq.perception.layout import Point
from autoq.session import Mode, Outcome, PickTiming, Role, SessionSettings, SessionState, Transition

MENU = ScreenState.MAIN_MENU
QUEUE = ScreenState.QUEUE_SEARCHING
UNKNOWN = ScreenState.UNKNOWN

TURBO = SessionSettings(
    preset="turbo",
    mode=Mode.TURBO,
    hero_list=(),
    pick_timing=PickTiming.EARLY,
    source="script",
)


class Harness:
    def __init__(self, tmp_path: Path) -> None:
        self.clock = FakeClock()
        self.bus = EventBus()
        self.history = HistoryStore(tmp_path / "history.sqlite3")
        self.orchestrator = Orchestrator(
            history=self.history,
            bus=self.bus,
            clock=self.clock,
            look_interval=5.0,
            confirm_interval=0.5,
        )
        self.events = self.bus.subscribe()
        self.actuation: DryRunActuation = DryRunActuation()
        self.perception = ScriptedPerception([])

    async def start(self, *screens: ScreenState | Seen) -> str:
        self.perception = ScriptedPerception(screens, self.clock)
        return await self.orchestrator.start(TURBO, self.perception, self.actuation)

    async def take(self, count: int) -> list[Transition]:
        return [await asyncio.wait_for(self.events.get(), timeout=10) for _ in range(count)]

    async def run_for(self, seconds: float) -> None:
        """Let the session run until the fake clock has advanced by `seconds`."""
        until = self.clock.now() + timedelta(seconds=seconds)
        while self.clock.now() < until:
            await asyncio.sleep(0)


@pytest.fixture
async def h(tmp_path: Path) -> AsyncIterator[Harness]:
    harness = Harness(tmp_path)
    yield harness
    await harness.orchestrator.shutdown()
    harness.history.close()


def steps(transitions: list[Transition]) -> list[tuple[str, str, str, str | None]]:
    return [(t.from_state, t.to_state, t.trigger, t.frame) for t in transitions]


async def test_start_walks_to_queueing_citing_the_confirming_frames(h: Harness) -> None:

    await h.start(MENU, MENU, QUEUE, QUEUE)

    assert steps(await h.take(3)) == [
        ("idle", "ensure_client", "command:start", None),
        ("ensure_client", "start_search", "screen:main_menu", "frame-2"),
        ("start_search", "queueing", "screen:queue_searching", "frame-4"),
    ]


async def test_a_screen_counts_only_after_two_consecutive_frames_agree(h: Harness) -> None:

    await h.start(MENU, UNKNOWN, MENU, MENU, QUEUE, MENU, QUEUE, QUEUE)

    assert [t.frame for t in await h.take(3)] == [None, "frame-4", "frame-8"]


async def test_a_steady_screen_is_looked_at_every_five_seconds(h: Harness) -> None:
    await h.start(MENU, MENU, QUEUE, QUEUE)
    await h.take(3)

    await h.run_for(30)

    last = h.perception.seen_at[-5:]
    assert [(b - a).total_seconds() for a, b in zip(last, last[1:], strict=False)] == [5.0] * 4


async def test_a_changed_screen_is_confirmed_half_a_second_after_it_appears(h: Harness) -> None:
    await h.start(MENU, MENU, MENU, MENU, QUEUE, QUEUE)

    queueing = (await h.take(3))[2]

    assert (queueing.to_state, queueing.frame) == ("queueing", "frame-6")
    assert queueing.at == T0 + timedelta(seconds=6.5)


async def test_start_search_is_not_confirmed_until_the_queue_shows(h: Harness) -> None:

    await h.start(MENU, MENU, MENU)
    await h.run_for(20)

    assert h.orchestrator.state is SessionState.START_SEARCH
    assert h.actuation.actions == ["ensure_client", "start_search:turbo"]


async def test_a_second_start_is_refused_while_a_session_runs(h: Harness) -> None:
    first = await h.start(MENU, MENU, QUEUE, QUEUE)

    with pytest.raises(SessionAlreadyRunning) as refused:
        await h.start(MENU, MENU, QUEUE, QUEUE)

    assert refused.value.session_id == first


async def test_cancel_while_queueing_ends_the_session_as_cancelled_then_idle(h: Harness) -> None:
    session_id = await h.start(MENU, MENU, QUEUE, QUEUE)
    await h.take(3)
    await h.run_for(5)

    await h.orchestrator.cancel()

    assert steps(await h.take(2)) == [
        ("queueing", "cancelled", "command:cancel", h.perception.last_frame),
        ("cancelled", "idle", "session_end", None),
    ]
    assert h.actuation.actions[-1] == "cancel_search"
    assert h.orchestrator.state is SessionState.IDLE
    record = h.history.session(session_id)
    assert record is not None and record.outcome is Outcome.CANCELLED


async def test_a_new_session_can_start_after_a_cancel(h: Harness) -> None:
    first = await h.start(MENU, MENU, QUEUE, QUEUE)
    await h.take(3)
    await h.orchestrator.cancel()

    second = await h.start(MENU, MENU, QUEUE, QUEUE)

    assert second != first
    assert h.orchestrator.state is SessionState.ENSURE_CLIENT


async def test_cancel_before_queueing_is_refused_and_the_session_keeps_running(h: Harness) -> None:
    await h.start(MENU, MENU, UNKNOWN)
    await h.take(2)

    with pytest.raises(CancelRefused) as refused:
        await h.orchestrator.cancel()

    assert refused.value.state is SessionState.START_SEARCH
    await h.run_for(5)
    assert h.orchestrator.state is SessionState.START_SEARCH
    assert "cancel_search" not in h.actuation.actions


async def test_cancel_without_a_session_reports_none_active(h: Harness) -> None:

    with pytest.raises(NoActiveSession):
        await h.orchestrator.cancel()


async def test_each_transition_is_stored_in_history_with_its_time_and_frame(
    h: Harness, tmp_path: Path
) -> None:
    session_id = await h.start(MENU, MENU, QUEUE, QUEUE)
    await h.take(3)

    record = HistoryStore(tmp_path / "history.sqlite3").session(session_id)

    assert record is not None
    assert [(t.seq, t.to_state, t.at, t.frame) for t in record.transitions] == [
        (1, "ensure_client", T0, None),
        (2, "start_search", T0 + timedelta(seconds=0.5), "frame-2"),
        (3, "queueing", T0 + timedelta(seconds=1.0), "frame-4"),
    ]
    assert record.settings == TURBO


async def test_each_transition_is_logged_with_its_time_and_frame(
    h: Harness, caplog: pytest.LogCaptureFixture
) -> None:
    with caplog.at_level(logging.INFO, logger="autoq.orchestrator"):
        session_id = await h.start(MENU, MENU, QUEUE, QUEUE)
        await h.take(3)

    assert (
        f"transition session={session_id} ensure_client -> start_search"
        " at=2026-12-16T12:00:00.500000+00:00 trigger=screen:main_menu frame=frame-2"
    ) in caplog.messages


async def test_a_perception_failure_ends_the_session_as_failed(h: Harness) -> None:
    session_id = await h.orchestrator.start(TURBO, FailingPerception(), h.actuation)

    assert steps(await h.take(2)) == [
        ("idle", "ensure_client", "command:start", None),
        ("ensure_client", "idle", "error:OSError", None),
    ]
    record = h.history.session(session_id)
    assert record is not None and record.outcome is Outcome.FAILED


async def test_shutdown_while_queueing_cancels_the_search(h: Harness) -> None:
    session_id = await h.start(MENU, MENU, QUEUE, QUEUE)
    await h.take(3)

    await h.orchestrator.shutdown()

    assert steps(await h.take(2)) == [
        ("queueing", "cancelled", "daemon_shutdown", h.perception.last_frame),
        ("cancelled", "idle", "session_end", None),
    ]
    assert h.actuation.actions[-1] == "cancel_search"
    record = h.history.session(session_id)
    assert record is not None and record.outcome is Outcome.CANCELLED


class NoQueueActuation(DryRunActuation):
    """A cancel that finds no queue on screen, as the live one does before a queue shows."""

    async def cancel_search(self) -> None:
        self.actions.append("cancel_search")
        raise ActionNotConfirmed("expected queue_searching within 10 s; the screen shows unknown")


async def test_shutdown_right_after_find_match_cancels_the_search_it_may_have_started(
    h: Harness,
) -> None:
    session_id = await h.start(MENU, MENU, UNKNOWN)
    await h.take(2)

    await h.orchestrator.shutdown()

    assert steps(await h.take(2))[0][1:3] == ("cancelled", "daemon_shutdown")
    assert h.actuation.actions[-1] == "cancel_search"
    record = h.history.session(session_id)
    assert record is not None and record.outcome is Outcome.CANCELLED


async def test_shutdown_before_a_queue_shows_ends_the_session_as_interrupted(h: Harness) -> None:
    h.actuation = NoQueueActuation()
    session_id = await h.start(MENU, MENU, UNKNOWN)
    await h.take(2)

    await h.orchestrator.shutdown()

    end = (await h.take(1))[0]
    assert (end.from_state, end.to_state, end.trigger) == (
        "start_search",
        "idle",
        "daemon_shutdown",
    )
    assert end.detail is not None and end.detail.startswith("no search cancelled: expected queue")
    record = h.history.session(session_id)
    assert record is not None and record.outcome is Outcome.INTERRUPTED


class QueueThenBlind:
    """The queue shows, then frames stop coming, like a capture failing for good."""

    def __init__(self) -> None:
        self._frames = ScriptedPerception([MENU, MENU, QUEUE, QUEUE])

    async def observe(self) -> Observation:
        if self._frames.last_frame == "frame-4":
            raise OSError("capture failed")
        return await self._frames.observe()


async def test_a_failure_while_queueing_cancels_the_search(h: Harness) -> None:
    session_id = await h.orchestrator.start(TURBO, QueueThenBlind(), h.actuation)

    end = (await h.take(4))[3]

    assert (end.from_state, end.to_state, end.trigger) == ("queueing", "idle", "error:OSError")
    assert end.detail == "capture failed; search cancelled"
    assert h.actuation.actions[-1] == "cancel_search"
    record = h.history.session(session_id)
    assert record is not None and record.outcome is Outcome.FAILED


class CancelFails(DryRunActuation):
    async def cancel_search(self) -> None:
        raise ActionNotConfirmed("before clicking cancel the screen changed")


async def test_a_failed_cancel_leaves_the_session_watching_the_queue(h: Harness) -> None:
    h.actuation = CancelFails()
    await h.start(MENU, MENU, QUEUE, QUEUE, QUEUE, ScreenState.MATCH_FOUND)
    await h.take(3)

    with pytest.raises(ActionNotConfirmed):
        await h.orchestrator.cancel()

    assert h.orchestrator.state is SessionState.QUEUEING
    found = (await h.take(1))[0]
    assert (found.from_state, found.to_state) == ("queueing", "match_found")


FOUND = ScreenState.MATCH_FOUND
WAITING = ScreenState.WAITING_FOR_PLAYERS
IN_MATCH = ScreenState.IN_MATCH
"""The menu over a running game; LOADING and BANS are the match itself."""
LOADING = drafting(Phase.LOADING)
BANS = drafting(Phase.BAN)
HIDDEN = seen(UNKNOWN, "no_frame")
CLOSED = seen(UNKNOWN, "no_frame", "no_window")
REHEARSAL = SessionSettings(
    preset="turbo",
    mode=Mode.TURBO,
    hero_list=(),
    pick_timing=PickTiming.EARLY,
    source="script",
    rehearsal=True,
)


async def rehearse(h: Harness, *screens: ScreenState | Seen, accept: Point | None = None) -> str:
    targets = {FOUND: {"accept": accept}} if accept else {}
    h.perception = ScriptedPerception(screens, h.clock, targets)
    return await h.orchestrator.start(REHEARSAL, h.perception, h.actuation)


async def test_a_rehearsal_announces_the_accept_point_at_match_found_and_clicks_nothing(
    h: Harness,
) -> None:
    session_id = await rehearse(
        h, MENU, MENU, QUEUE, QUEUE, FOUND, FOUND, FOUND, MENU, MENU, accept=Point(0.5, 0.47)
    )

    transitions = await h.take(5)

    assert steps(transitions)[3][:3] == ("queueing", "match_found", "screen:match_found")
    assert transitions[3].frame == "frame-6"
    assert transitions[3].detail == (
        "rehearsal: about to accept, clicking ACCEPT at window (0.500, 0.470)"
        " (located by OCR); not clicking"
    )
    assert steps(transitions)[4][:3] == ("match_found", "idle", "screen:main_menu")
    assert h.actuation.actions == ["ensure_client", "start_search:turbo", "hover(0.500,0.470)"]
    record = h.history.session(session_id)
    assert record is not None and record.outcome is Outcome.REHEARSED


async def test_a_rehearsal_without_a_read_accept_names_the_default_spot(h: Harness) -> None:
    await rehearse(h, MENU, MENU, QUEUE, QUEUE, FOUND, FOUND, MENU, MENU)

    found = (await h.take(4))[3]

    assert found.detail is not None and "window (0.500, 0.474) (ACCEPT not read" in found.detail


async def test_an_accept_placed_under_the_title_says_it_was_not_read(h: Harness) -> None:
    guessed = seen(FOUND, "accept_guessed")
    await rehearse(
        h, MENU, MENU, QUEUE, QUEUE, guessed, guessed, MENU, MENU, accept=Point(0.5, 0.37)
    )

    found = (await h.take(4))[3]

    assert found.detail is not None
    assert "window (0.500, 0.370) (ACCEPT not read; placed under the title)" in found.detail


async def test_an_accept_spot_on_a_decline_control_is_announced_as_no_click(h: Harness) -> None:
    blocked = seen(FOUND, "accept_on_decline")
    await rehearse(h, MENU, MENU, QUEUE, QUEUE, blocked, blocked, MENU, MENU)

    found = (await h.take(4))[3]

    assert found.detail == (
        "rehearsal: ACCEPT not read and its usual spot is a decline control; no click"
    )


async def test_cancel_after_match_found_is_refused(h: Harness) -> None:
    await rehearse(h, MENU, MENU, QUEUE, QUEUE, FOUND, FOUND)
    await h.take(4)

    with pytest.raises(CancelRefused) as refused:
        await h.orchestrator.cancel()

    assert refused.value.state is SessionState.MATCH_FOUND
    assert "cancel_search" not in h.actuation.actions


async def test_a_rehearsal_watches_a_dialog_that_never_closes_for_five_minutes(h: Harness) -> None:
    await rehearse(h, MENU, MENU, QUEUE, QUEUE, FOUND, FOUND)
    found = (await h.take(4))[3]

    end = (await h.take(1))[0]

    assert (end.to_state, end.trigger) == ("idle", "match_watch_timeout")
    assert (end.at - found.at).total_seconds() == pytest.approx(300, abs=5)


class HoverFails(DryRunActuation):
    async def hover(self, at: Point) -> None:
        raise ActionNotConfirmed("Dota is not the front window; not hovering")


async def test_a_rehearsal_whose_cursor_cannot_move_still_announces_and_watches_on(
    h: Harness,
) -> None:
    h.actuation = HoverFails()
    await rehearse(
        h, MENU, MENU, QUEUE, QUEUE, FOUND, FOUND, WAITING, QUEUE, QUEUE, accept=Point(0.5, 0.47)
    )

    assert [t.to_state for t in (await h.take(5))[3:]] == ["match_found", "queueing"]


async def test_a_rehearsal_announces_the_next_match_after_a_requeue(h: Harness) -> None:
    await rehearse(
        h, MENU, MENU, QUEUE, QUEUE, FOUND, FOUND, WAITING, QUEUE, QUEUE, FOUND, FOUND, FOUND
    )

    transitions = await h.take(6)

    assert [t.to_state for t in transitions[3:]] == ["match_found", "queueing", "match_found"]
    assert transitions[4].trigger == "requeue"
    assert "accept_match" not in h.actuation.actions


async def test_a_found_match_is_accepted_and_the_session_ends_once_it_starts(h: Harness) -> None:
    loading = [UNKNOWN] * 20 + [LOADING] * 40  # a slow one: well over a minute
    session_id = await h.start(
        MENU, MENU, QUEUE, QUEUE, FOUND, FOUND, WAITING, WAITING, *loading, BANS
    )

    transitions = await h.take(6)

    assert [(t.to_state, t.trigger) for t in transitions[3:]] == [
        ("match_found", "screen:match_found"),
        ("accepted", "action:accept"),
        ("idle", "screen:in_match"),
    ]
    assert transitions[5].frame == f"frame-{8 + len(loading) + 2}"
    assert h.actuation.actions[-1] == "accept_match"
    record = h.history.session(session_id)
    assert record is not None and record.outcome is Outcome.ACCEPTED


@pytest.mark.parametrize("before", [[], [UNKNOWN] * 12, [LOADING] * 40, [IN_MATCH] * 12])
async def test_a_match_somebody_missed_is_searched_for_again_however_late_it_falls_through(
    h: Harness, before: list[ScreenState | Seen]
) -> None:
    returning = seen(WAITING, "returning")
    await h.start(
        MENU, MENU, QUEUE, QUEUE, FOUND, FOUND, WAITING, *before, returning, MENU, QUEUE, QUEUE,
        FOUND, FOUND, WAITING, LOADING, LOADING, BANS,
    )  # fmt: skip

    transitions = await h.take(9)

    assert [t.to_state for t in transitions[3:]] == [
        "match_found", "accepted", "queueing", "match_found", "accepted", "idle",
    ]  # fmt: skip
    assert transitions[5].trigger == "requeue"
    assert h.actuation.actions.count("accept_match") == 2


async def test_a_draft_that_is_never_seen_ends_the_watch_without_a_started_match(
    h: Harness,
) -> None:
    session_id = await h.start(MENU, MENU, QUEUE, QUEUE, FOUND, FOUND, WAITING, UNKNOWN)

    accepted, end = (await h.take(6))[4:]

    assert end.trigger == "match_watch_timeout"
    assert (end.at - accepted.at).total_seconds() == pytest.approx(300, abs=10)
    assert end.detail == "the draft was not seen; whether the match started is unknown"
    record = h.history.session(session_id)
    assert record is not None and record.outcome is Outcome.ACCEPTED


async def test_a_match_is_confirmed_within_six_seconds_of_its_dialog(h: Harness) -> None:
    """The dialog opens right after a look, and every look takes 0.2 s."""
    screens = [MENU, MENU, QUEUE, QUEUE, QUEUE, QUEUE, FOUND, FOUND]
    h.perception = ScriptedPerception(screens, h.clock, look_takes=0.2)
    await h.orchestrator.start(TURBO, h.perception, h.actuation)

    found = (await h.take(4))[3]

    last_look_without_it = h.perception.seen_at[5]
    assert (found.at - last_look_without_it).total_seconds() == pytest.approx(5.7)


async def test_slow_looks_do_not_stretch_the_intervals(h: Harness) -> None:
    h.perception = ScriptedPerception([MENU, MENU, QUEUE], h.clock, look_takes=2.0)
    await h.orchestrator.start(TURBO, h.perception, h.actuation)
    await h.take(3)
    await h.run_for(30)

    last = h.perception.seen_at[-4:]
    assert [(b - a).total_seconds() for a, b in zip(last, last[1:], strict=False)] == [5.0] * 3
    first, second = h.perception.seen_at[2:4]
    assert (second - first).total_seconds() == 2.0  # a confirm look follows at once


async def test_a_requeue_goes_back_to_queueing_and_accepts_the_next_match(h: Harness) -> None:
    await h.start(
        MENU, MENU, QUEUE, QUEUE, FOUND, FOUND, WAITING, QUEUE, QUEUE, FOUND, FOUND, UNKNOWN
    )

    transitions = await h.take(8)

    assert [t.to_state for t in transitions[3:]] == [
        "match_found",
        "accepted",
        "queueing",
        "match_found",
        "accepted",
    ]
    assert h.actuation.actions.count("accept_match") == 2


async def test_a_second_dialog_is_accepted_even_if_the_queue_was_never_seen(h: Harness) -> None:
    await h.start(MENU, MENU, QUEUE, QUEUE, FOUND, FOUND, WAITING, WAITING, FOUND, FOUND, UNKNOWN)

    transitions = await h.take(7)

    assert [t.to_state for t in transitions[4:]] == ["accepted", "match_found", "accepted"]


class DialogGone(DryRunActuation):
    """The owner answered the dialog before the click."""

    async def accept_match(self) -> Observation | None:
        self.actions.append("accept_match")
        return None


async def test_a_dialog_the_owner_answered_is_watched_without_claiming_an_accept(
    h: Harness,
) -> None:
    h.actuation = DialogGone()
    await h.start(MENU, MENU, QUEUE, QUEUE, FOUND, FOUND, seen(WAITING, "returning"), QUEUE, QUEUE)

    transitions = await h.take(5)

    assert [t.to_state for t in transitions[3:]] == ["match_found", "queueing"]


async def test_the_waiting_box_shows_that_the_owner_accepted_by_hand(h: Harness) -> None:
    h.actuation = DialogGone()
    await h.start(MENU, MENU, QUEUE, QUEUE, FOUND, FOUND, WAITING, WAITING, LOADING, BANS)

    accepted, end = (await h.take(6))[4:]

    assert (accepted.to_state, accepted.trigger) == ("accepted", "screen:waiting_for_players")
    assert (end.to_state, end.trigger) == ("idle", "screen:in_match")


async def test_ending_in_the_menu_after_an_accept_is_a_failure(h: Harness) -> None:
    session_id = await h.start(MENU, MENU, QUEUE, QUEUE, FOUND, FOUND, WAITING, MENU)

    end = (await h.take(6))[5]

    assert (end.to_state, end.trigger) == ("idle", "screen:main_menu")
    assert end.detail is not None and end.detail.startswith("no match started")
    record = h.history.session(session_id)
    assert record is not None and record.outcome is Outcome.FAILED


async def test_a_hidden_dota_is_not_taken_for_a_started_match(h: Harness) -> None:
    await h.start(MENU, MENU, QUEUE, QUEUE, FOUND, FOUND, WAITING, WAITING, HIDDEN)
    accepted = (await h.take(5))[4]

    end = (await h.take(1))[0]

    assert end.trigger == "match_watch_timeout"
    assert (end.at - accepted.at).total_seconds() == pytest.approx(45 * 60, abs=15)
    assert end.detail is not None and "out of sight" in end.detail


async def test_cancel_after_the_accept_is_refused(h: Harness) -> None:
    await h.start(MENU, MENU, QUEUE, QUEUE, FOUND, FOUND, WAITING)
    await h.take(5)

    with pytest.raises(CancelRefused) as refused:
        await h.orchestrator.cancel()

    assert refused.value.state is SessionState.ACCEPTED


async def test_a_queue_without_a_match_is_cancelled_after_the_max_queue_time(h: Harness) -> None:
    session_id = await h.start(MENU, MENU, QUEUE, QUEUE)
    queueing = (await h.take(3))[2]

    cancelled, end = await h.take(2)

    assert (cancelled.to_state, cancelled.trigger) == ("cancelled", "max_queue_time")
    assert (cancelled.at - queueing.at).total_seconds() == pytest.approx(45 * 60, abs=5)
    assert end.to_state == "idle" and h.actuation.actions[-1] == "cancel_search"
    record = h.history.session(session_id)
    assert record is not None and record.outcome is Outcome.CANCELLED


class CancelWorksTheThirdTime(DryRunActuation):
    async def cancel_search(self) -> None:
        await super().cancel_search()
        if self.actions.count("cancel_search") < 3:
            raise OSError("the Dock is not running")


async def test_a_failed_cancel_at_the_max_queue_time_is_repeated_until_it_works(
    h: Harness,
) -> None:
    h.actuation = CancelWorksTheThirdTime()
    await h.start(MENU, MENU, QUEUE, QUEUE)
    queueing = (await h.take(3))[2]

    cancelled = (await h.take(1))[0]

    assert (cancelled.to_state, cancelled.trigger) == ("cancelled", "max_queue_time")
    assert (cancelled.at - queueing.at).total_seconds() == pytest.approx(47 * 60, abs=15)


async def test_a_match_found_while_the_overdue_cancel_failed_is_accepted(h: Harness) -> None:
    h.actuation = CancelFails()
    await h.start(MENU, MENU, *[QUEUE] * 545, FOUND, FOUND, WAITING)

    transitions = await h.take(5)

    assert [t.to_state for t in transitions[3:]] == ["match_found", "accepted"]
    assert (transitions[3].at - transitions[2].at).total_seconds() > 45 * 60


async def test_a_search_the_owner_cancelled_in_dota_ends_the_session(h: Harness) -> None:
    session_id = await h.start(MENU, MENU, QUEUE, QUEUE, QUEUE, MENU)

    cancelled = (await h.take(4))[3]

    assert (cancelled.to_state, cancelled.trigger) == ("cancelled", "screen:main_menu")
    assert "cancel_search" not in h.actuation.actions
    record = h.history.session(session_id)
    assert record is not None and record.outcome is Outcome.CANCELLED


async def test_a_match_that_started_while_dota_was_hidden_ends_the_session_as_missed(
    h: Harness,
) -> None:
    session_id = await h.start(MENU, MENU, QUEUE, QUEUE, HIDDEN, HIDDEN, UNKNOWN, LOADING, BANS)

    end = (await h.take(4))[3]

    assert (end.from_state, end.to_state, end.trigger) == ("queueing", "idle", "screen:in_match")
    assert h.actuation.actions == ["ensure_client", "start_search:turbo"]
    record = h.history.session(session_id)
    assert record is not None and record.outcome is Outcome.MISSED


async def test_a_match_the_owner_accepted_out_of_sight_may_fall_through_while_it_loads(
    h: Harness,
) -> None:
    await h.start(
        MENU, MENU, QUEUE, QUEUE, HIDDEN, HIDDEN, *[LOADING] * 4, QUEUE, FOUND, FOUND, WAITING
    )

    assert [t.to_state for t in (await h.take(5))[3:]] == ["match_found", "accepted"]


async def test_a_game_seen_only_from_the_menu_ends_the_queue_as_missed_after_a_while(
    h: Harness,
) -> None:
    session_id = await h.start(MENU, MENU, QUEUE, QUEUE, HIDDEN, HIDDEN, IN_MATCH)

    queueing, end = (await h.take(4))[2:]

    assert (end.at - queueing.at).total_seconds() == pytest.approx(300, abs=20)
    record = h.history.session(session_id)
    assert record is not None and record.outcome is Outcome.MISSED


async def test_a_draft_the_owner_watches_while_queueing_does_not_end_the_session(
    h: Harness,
) -> None:
    await h.start(MENU, MENU, QUEUE, QUEUE, QUEUE, *[BANS] * 5, FOUND, FOUND, WAITING)

    assert [t.to_state for t in (await h.take(5))[3:]] == ["match_found", "accepted"]


async def test_an_accepted_match_ends_the_session_as_soon_as_its_draft_shows(h: Harness) -> None:
    await h.start(MENU, MENU, QUEUE, QUEUE, FOUND, FOUND, WAITING, BANS)

    accepted, end = (await h.take(6))[4:]

    assert (end.to_state, end.trigger) == ("idle", "screen:in_match")
    assert (end.at - accepted.at).total_seconds() < 10


async def test_closing_dota_while_queueing_ends_the_session_without_input(h: Harness) -> None:
    session_id = await h.start(MENU, MENU, QUEUE, QUEUE, QUEUE, CLOSED)

    cancelled = (await h.take(4))[3]

    assert (cancelled.to_state, cancelled.trigger) == ("cancelled", "dota_closed")
    assert h.actuation.actions == ["ensure_client", "start_search:turbo"]
    record = h.history.session(session_id)
    assert record is not None and record.outcome is Outcome.CANCELLED


async def test_closing_dota_at_a_found_match_ends_the_rehearsal(h: Harness) -> None:
    await rehearse(h, MENU, MENU, QUEUE, QUEUE, FOUND, FOUND, HIDDEN, UNKNOWN, CLOSED)

    found, end = (await h.take(5))[3:]

    assert (end.to_state, end.trigger) == ("idle", "dota_closed")
    assert (end.at - found.at).total_seconds() < 60


async def test_a_dota_that_restarts_keeps_the_session(h: Harness) -> None:
    await h.start(MENU, MENU, QUEUE, QUEUE, *[CLOSED] * 4, QUEUE, FOUND, FOUND, WAITING)

    assert [t.to_state for t in (await h.take(5))[3:]] == ["match_found", "accepted"]


async def test_a_menu_that_flashes_by_does_not_end_the_queue(h: Harness) -> None:
    await h.start(MENU, MENU, QUEUE, QUEUE, QUEUE, MENU, MENU, QUEUE, QUEUE, FOUND, FOUND, WAITING)

    assert [t.to_state for t in (await h.take(5))[3:]] == ["match_found", "accepted"]


async def test_a_start_during_a_game_gives_up_instead_of_queueing_after_it(h: Harness) -> None:
    session_id = await h.start(UNKNOWN)

    start, end = await h.take(2)

    assert (end.to_state, end.trigger) == ("idle", "error:ActionNotConfirmed")
    assert (end.at - start.at).total_seconds() == pytest.approx(300, abs=10)
    assert h.actuation.actions == ["ensure_client"]
    record = h.history.session(session_id)
    assert record is not None and record.outcome is Outcome.FAILED


async def test_losing_sight_after_find_match_cancels_the_search(h: Harness) -> None:
    await h.start(MENU, MENU, HIDDEN)

    end = (await h.take(3))[2]

    assert end.trigger == "error:ActionNotConfirmed"
    assert h.actuation.actions[-1] == "cancel_search"


async def test_losing_sight_of_dota_while_queueing_is_logged_once(
    h: Harness, caplog: pytest.LogCaptureFixture
) -> None:
    await h.start(MENU, MENU, QUEUE, QUEUE, *[HIDDEN] * 6, QUEUE)
    with caplog.at_level(logging.WARNING):
        await h.take(3)
        await h.run_for(60)

    messages = [r.getMessage().split(": ", 1)[1] for r in caplog.records]
    assert [m.split(" (")[0] for m in messages] == ["cannot see Dota", "Dota is visible again"]


async def test_a_ranked_search_asks_for_its_roles(h: Harness) -> None:
    ranked = SessionSettings(
        preset="ranked",
        mode=Mode.RANKED,
        hero_list=(),
        pick_timing=PickTiming.EARLY,
        source="script",
        roles=(Role.MID_LANE, Role.SAFE_LANE),
    )
    await h.orchestrator.start(ranked, ScriptedPerception([MENU, MENU], h.clock), h.actuation)
    await h.take(2)
    await h.run_for(1)

    assert h.actuation.actions[-1] == "start_search:ranked:mid_lane:safe_lane"


async def test_an_open_play_panel_is_a_valid_start_screen(h: Harness) -> None:
    await h.start(ScreenState.PLAY_PANEL, ScreenState.PLAY_PANEL, QUEUE, QUEUE)

    assert steps(await h.take(2))[1][:3] == ("ensure_client", "start_search", "screen:play_panel")


class UnconfirmedActuation(NoQueueActuation):
    async def start_search(self, mode: Mode, roles: Collection[Role] = ()) -> None:
        raise ActionNotConfirmed("after clicking play_dota: expected play_panel", "frame-x.png")


async def test_an_unconfirmed_click_ends_the_session_with_its_frame_and_reason(
    h: Harness,
) -> None:
    h.actuation = UnconfirmedActuation()
    await h.start(MENU, MENU)

    end = (await h.take(3))[2]

    assert (end.to_state, end.trigger, end.frame) == (
        "idle",
        "error:ActionNotConfirmed",
        "frame-x.png",
    )
    assert end.detail == (
        "after clicking play_dota: expected play_panel; no search cancelled:"
        " expected queue_searching within 10 s; the screen shows unknown"
    )
