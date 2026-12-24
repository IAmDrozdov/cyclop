"""A session in the draft: whose turn, which hero, and how it ends for the owner."""

import asyncio
from collections.abc import AsyncIterator, Sequence
from pathlib import Path

import pytest
from fakes import FakeClock, ScriptedPerception, Seen, drafting, seen

from autoq.actuation import ActionNotConfirmed, DryRunActuation, TurnOver
from autoq.events import EventBus
from autoq.heroes import Hero, catalogue
from autoq.history import HistoryStore
from autoq.orchestrator import Orchestrator
from autoq.perception import NO_FRAME, Observation, ScreenState
from autoq.perception.draft import Draft, Phase
from autoq.session import Mode, Outcome, PickTiming, SessionRecord, SessionSettings

MENU = ScreenState.MAIN_MENU
QUEUE = ScreenState.QUEUE_SEARCHING
MATCH = ScreenState.MATCH_FOUND
LOADING = drafting(Phase.LOADING)
BANS = drafting(Phase.BAN)
WAITING = drafting()
TURN = drafting(our_turn=True)
STRATEGY = drafting(Phase.STRATEGY, has_hero=True)
FOUND = (MENU, MENU, QUEUE, QUEUE, MATCH, MATCH, LOADING, LOADING, BANS, BANS)
"""Up to the bans, whose two frames start the draft."""


def has(key: str, *gone: str) -> Seen:
    return drafting(has_hero=True, picked=key, gone=frozenset(gone))


class Picks(DryRunActuation):
    """Dry-run input whose heroes can be unavailable or fail, one answer an attempt."""

    def __init__(self, **answers: list[Exception | None]) -> None:
        super().__init__()
        self._answers = answers
        self.random: Observation | None = self._picked("pudge")

    async def pick_hero(self, hero: Hero) -> Observation | None:
        picked = await super().pick_hero(hero)
        answers = self._answers.get(hero.key)
        if not answers:
            return picked
        answer = answers.pop(0)
        if answer is not None:
            raise answer
        return None

    async def pick_random(self) -> Observation | None:
        await super().pick_random()
        return self.random

    @property
    def tried(self) -> list[str]:
        return [action for action in self.actions if action.startswith("pick_")]


class Bench:
    def __init__(self, folder: Path) -> None:
        self.history = HistoryStore(folder / "history.sqlite3")
        self.orchestrator = Orchestrator(
            history=self.history,
            bus=EventBus(),
            clock=FakeClock(),
            look_interval=5.0,
            confirm_interval=0.5,
            choose=self.choose,
        )
        self.offered: Sequence[Hero] = ()

    def choose(self, heroes: Sequence[Hero]) -> Hero:
        self.offered = heroes
        return heroes[0]

    async def play(
        self,
        picks: Picks,
        *screens: ScreenState | Seen,
        heroes: Sequence[str] = ("axe", "zuus"),
        found: Sequence[ScreenState | Seen] = FOUND,
    ) -> SessionRecord:
        settings = SessionSettings("ranked", Mode.RANKED, tuple(heroes), PickTiming.EARLY, "script")
        perception = ScriptedPerception([*found, *screens], self.orchestrator._clock)  # type: ignore[arg-type]
        session_id = await self.orchestrator.start(settings, perception, picks)
        for _ in range(20_000):
            if self.orchestrator.session_id is None:
                break
            await asyncio.sleep(0)
        record = self.history.session(session_id)
        assert record is not None and record.outcome is not None, "the session never ended"
        return record


@pytest.fixture
async def bench(tmp_path: Path) -> AsyncIterator[Bench]:
    bench = Bench(tmp_path)
    yield bench
    await bench.orchestrator.shutdown()
    bench.history.close()


def told(record: SessionRecord) -> list[tuple[str, str | None]]:
    """The steps from the draft on, with what they told the owner."""
    steps = [(str(t.to_state), t.detail) for t in record.transitions]
    return steps[steps.index(("drafting", None)) :]


async def test_the_first_hero_is_picked_when_the_turn_comes_and_bans_are_left_alone(
    bench: Bench,
) -> None:
    picks = Picks()

    record = await bench.play(
        picks, BANS, BANS, WAITING, WAITING, TURN, TURN, has("axe"), STRATEGY,
        STRATEGY,
    )  # fmt: skip

    assert told(record) == [("drafting", None), ("picking", "Axe"), ("picked", "Axe"),
                            ("idle", None)]  # fmt: skip
    assert picks.tried == ["pick_hero:axe"]
    assert record.outcome is Outcome.PICKED


async def test_a_turn_seen_once_is_not_acted_on(bench: Bench) -> None:
    picks = Picks()

    await bench.play(picks, TURN, WAITING, WAITING, STRATEGY, STRATEGY)

    assert picks.tried == []


async def test_the_next_hero_follows_an_unavailable_one(bench: Bench) -> None:
    picks = Picks(axe=[None])

    record = await bench.play(picks, TURN, TURN, has("zuus"), STRATEGY, STRATEGY)

    assert picks.tried == ["pick_hero:axe", "pick_hero:zuus"]
    assert told(record)[1:4] == [("picking", "Axe"), ("picking", "Zeus"), ("picked", "Zeus")]


async def test_a_hero_the_chat_reports_as_banned_is_not_even_tried(bench: Bench) -> None:
    picks = Picks()
    banned = drafting(our_turn=True, gone=frozenset({"axe"}))

    await bench.play(picks, BANS, BANS, banned, banned, STRATEGY, STRATEGY)

    assert picks.tried == ["pick_hero:zuus"]


async def test_random_is_pressed_once_every_hero_of_the_list_is_gone(bench: Bench) -> None:
    picks = Picks(axe=[None], zuus=[None])

    record = await bench.play(picks, BANS, BANS, TURN, TURN, STRATEGY, STRATEGY)

    assert picks.tried == ["pick_hero:axe", "pick_hero:zuus", "pick_random"]
    assert told(record)[-3:] == [("picking", None), ("picked", "Pudge"), ("idle", None)]
    assert record.outcome is Outcome.PICKED


async def test_without_dotas_random_a_free_hero_is_drawn(bench: Bench) -> None:
    picks = Picks(axe=[None], zuus=[None])
    picks.random = None
    banned = drafting(our_turn=True, gone=frozenset({"abaddon"}))

    await bench.play(picks, BANS, BANS, banned, banned, STRATEGY, STRATEGY)

    assert picks.tried[-2:] == ["pick_random", "pick_hero:alchemist"]
    assert len(bench.offered) == len(catalogue()) - 3


async def test_a_turn_that_ends_first_is_waited_for_again(bench: Bench) -> None:
    picks = Picks(axe=[TurnOver("no turn to pick Axe")])

    record = await bench.play(picks, TURN, TURN, WAITING, TURN, TURN, STRATEGY, STRATEGY)

    assert picks.tried == ["pick_hero:axe", "pick_hero:axe"]
    assert record.outcome is Outcome.PICKED


async def test_a_hero_both_teams_chose_is_followed_by_the_next(bench: Bench) -> None:
    picks = Picks()
    again = drafting(our_turn=True, gone=frozenset({"axe"}))

    record = await bench.play(
        picks, TURN, TURN, has("axe"), has("axe"), again, again, has("zuus"), STRATEGY, STRATEGY
    )

    assert picks.tried == ["pick_hero:axe", "pick_hero:zuus"]
    heroes = [detail for state, detail in told(record) if state == "picked"]
    assert heroes == ["Axe", "Zeus"]


async def test_an_owner_looking_at_the_grid_after_the_pick_is_left_alone(bench: Bench) -> None:
    picks = Picks()

    await bench.play(picks, TURN, TURN, has("axe"), *[TURN] * 5, STRATEGY, STRATEGY)

    assert picks.tried == ["pick_hero:axe"]


async def test_a_hero_the_owner_picks_instead_of_a_lost_one_is_left_alone(bench: Bench) -> None:
    picks = Picks()
    again = drafting(our_turn=True, gone=frozenset({"axe"}))
    lina = has("lina", "axe")

    record = await bench.play(
        picks, TURN, TURN, has("axe"), WAITING, lina, lina, again, again, again, STRATEGY, STRATEGY
    )

    assert picks.tried == ["pick_hero:axe"]
    assert [detail for state, detail in told(record) if state == "picked"] == ["Axe", "Lina"]


async def test_a_hero_the_owner_picks_is_the_sessions_hero(bench: Bench) -> None:
    picks = Picks()

    record = await bench.play(picks, BANS, BANS, has("lina"), has("lina"), STRATEGY, STRATEGY)

    assert picks.tried == []
    assert ("picked", "Lina") in told(record)
    assert record.outcome is Outcome.PICKED


async def test_a_hero_that_twice_went_wrong_gives_way_to_the_next(bench: Bench) -> None:
    picks = Picks(axe=[ActionNotConfirmed("selected nothing"), OSError("busy")])

    record = await bench.play(picks, TURN, TURN, TURN, TURN, TURN, TURN, STRATEGY, STRATEGY)

    assert picks.tried == ["pick_hero:axe", "pick_hero:axe", "pick_hero:zuus"]
    assert record.outcome is Outcome.PICKED


async def test_what_went_wrong_in_one_turn_is_tried_again_in_the_next(bench: Bench) -> None:
    trouble = ActionNotConfirmed("selected nothing")
    picks = Picks(axe=[trouble, TurnOver("no turn to pick Axe"), trouble])

    await bench.play(picks, *[TURN] * 4, WAITING, WAITING, *[TURN] * 6, STRATEGY, STRATEGY)

    assert picks.tried == ["pick_hero:axe"] * 4


async def test_after_three_failures_the_owner_is_called(bench: Bench) -> None:
    trouble = "typing did not reach the hero grid"
    failure = ActionNotConfirmed(trouble)
    picks = Picks(axe=[failure, OSError("busy")], zuus=[failure])

    record = await bench.play(picks, TURN, TURN)

    assert picks.tried == ["pick_hero:axe", "pick_hero:axe", "pick_hero:zuus"]
    assert told(record)[-1] == ("idle", trouble)
    assert record.outcome is Outcome.UNPICKED


async def test_a_draft_that_cannot_be_read_calls_the_owner_in_time(bench: Bench) -> None:
    record = await bench.play(Picks(), ScreenState.UNKNOWN)

    lasted = record.transitions[-1].at - record.transitions[-2].at
    assert 90 <= lasted.total_seconds() < 100
    assert told(record)[-1] == ("idle", "the draft is not on the screen")
    assert record.outcome is Outcome.UNPICKED


async def test_a_game_under_way_ends_a_session_with_a_hero(bench: Bench) -> None:
    record = await bench.play(Picks(), TURN, TURN, has("axe"), ScreenState.UNKNOWN)

    assert record.outcome is Outcome.PICKED


async def test_a_match_that_falls_apart_in_its_draft_goes_back_to_the_queue(bench: Bench) -> None:
    picks = Picks()

    record = await bench.play(
        picks, BANS, BANS, QUEUE, QUEUE, QUEUE, MATCH, MATCH, LOADING, LOADING, BANS, BANS,
        TURN, TURN, STRATEGY, STRATEGY,
    )  # fmt: skip

    states = [str(t.to_state) for t in record.transitions]
    assert states[states.index("drafting") :] == [
        "drafting", "queueing", "match_found", "accepted", "drafting", "picking", "picked", "idle",
    ]  # fmt: skip


async def test_a_match_that_falls_apart_without_a_queue_is_a_failure(bench: Bench) -> None:
    record = await bench.play(Picks(), BANS, BANS, MENU)

    assert record.outcome is Outcome.FAILED


async def test_a_match_that_falls_apart_after_the_pick_is_searched_for_again(bench: Bench) -> None:
    picks = Picks()
    again = (QUEUE, QUEUE, MATCH, MATCH, BANS, BANS, TURN, TURN, STRATEGY, STRATEGY)

    record = await bench.play(picks, TURN, TURN, has("axe"), *[MENU] * 20, *again)

    states = [str(t.to_state) for t in record.transitions]
    assert states[states.index("picked") :] == [
        "picked", "queueing", "match_found", "accepted", "drafting", "picking", "picked", "idle",
    ]  # fmt: skip


async def test_a_match_that_falls_apart_after_the_pick_without_a_queue_is_a_failure(
    bench: Bench,
) -> None:
    record = await bench.play(Picks(), TURN, TURN, has("axe"), MENU)

    assert record.outcome is Outcome.FAILED


async def test_a_hidden_draft_is_brought_back_to_the_front(bench: Bench) -> None:
    picks = Picks()
    hidden = seen(ScreenState.UNKNOWN, NO_FRAME)

    await bench.play(picks, *[hidden] * 8, TURN, TURN, STRATEGY, STRATEGY)

    assert picks.actions.count("show_client") == 1
    assert picks.tried == ["pick_hero:axe"]


async def test_dota_hidden_right_after_the_accept_is_brought_back_too(bench: Bench) -> None:
    picks = Picks()
    hidden = seen(ScreenState.UNKNOWN, NO_FRAME)
    back = (LOADING, LOADING, BANS, BANS, TURN, TURN, STRATEGY, STRATEGY)

    record = await bench.play(picks, *[hidden] * 12, *back, found=FOUND[:6])

    assert "show_client" in picks.actions
    assert record.outcome is Outcome.PICKED


async def test_a_match_never_seen_is_a_pick_that_did_not_happen(bench: Bench) -> None:
    hidden = seen(ScreenState.UNKNOWN, NO_FRAME)

    record = await bench.play(Picks(), hidden, found=FOUND[:6])

    assert record.outcome is Outcome.UNPICKED


async def test_a_match_that_falls_through_while_loading_never_reaches_the_draft(
    bench: Bench,
) -> None:
    picks = Picks()
    again = (QUEUE, QUEUE, MATCH, MATCH, LOADING, LOADING, BANS, BANS, TURN, TURN)

    record = await bench.play(
        picks, *[LOADING] * 40, MENU, *again, STRATEGY, STRATEGY, found=FOUND[:6]
    )

    assert [str(t.to_state) for t in record.transitions][3:] == [
        "match_found", "accepted", "queueing", "match_found", "accepted", "drafting", "picking",
        "picked", "idle",
    ]  # fmt: skip
    assert picks.tried == ["pick_hero:axe"]


async def test_a_screen_that_cannot_be_read_after_the_accept_calls_the_owner(bench: Bench) -> None:
    record = await bench.play(Picks(), ScreenState.UNKNOWN, found=FOUND[:6])

    accepted, end = record.transitions[-2:]
    assert 90 <= (end.at - accepted.at).total_seconds() < 100
    assert end.detail == "the draft is not on the screen"
    assert record.outcome is Outcome.UNPICKED


async def test_dota_is_not_brought_back_once_the_hero_is_picked(bench: Bench) -> None:
    picks = Picks()
    hidden = seen(ScreenState.UNKNOWN, NO_FRAME)

    record = await bench.play(picks, TURN, TURN, has("axe"), has("axe"), hidden)

    assert "show_client" not in picks.actions
    assert record.outcome is Outcome.PICKED


async def test_without_heroes_the_draft_is_the_owners(bench: Bench) -> None:
    picks = Picks()

    record = await bench.play(picks, TURN, TURN, heroes=())

    assert picks.tried == []
    assert record.outcome is Outcome.ACCEPTED


def test_a_dimmer_grid_is_not_another_draft() -> None:
    assert Draft(Phase.PICK, grid_level=80) == Draft(Phase.PICK, grid_level=140)
