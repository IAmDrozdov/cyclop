"""Picking in the draft against an imitation of its screen (`fakes.FakeDraft`)."""

import pytest
from fakes import WINDOW, FakeClock, FakeDraft, letters

from autoq.actuation import ActionNotConfirmed, LiveActuation, TurnOver
from autoq.desktop import WindowInfo
from autoq.heroes import find_hero

AXE = find_hero("Axe")
VOID = find_hero("Void Spirit")


def pick(screen: FakeDraft) -> LiveActuation:
    return LiveActuation(screen, FakeClock(), screen)


async def test_a_free_hero_is_found_by_typing_checked_and_locked_in() -> None:
    screen = FakeDraft()

    after = await pick(screen).pick_hero(AXE)

    assert after is not None and after.draft is not None and after.draft.picked == "axe"
    assert screen.actions == [letters("axe"), "select axe", "LOCK IN"]


async def test_another_hero_under_the_same_letters_is_never_locked_in() -> None:
    screen = FakeDraft()

    await pick(screen).pick_hero(VOID)

    assert screen.actions == [letters("void_spirit"), "select faceless_void", "select void_spirit",
                              "LOCK IN"]  # fmt: skip
    assert screen.picked == "void_spirit"


async def test_a_hero_already_selected_is_locked_in_without_typing() -> None:
    screen = FakeDraft()
    screen.shown = "axe"

    await pick(screen).pick_hero(AXE)

    assert screen.actions == ["LOCK IN"]


@pytest.mark.parametrize("why", ["banned", "taken", "hidden"])
async def test_a_hero_that_cannot_be_picked_is_reported_and_nothing_is_locked_in(why: str) -> None:
    screen = FakeDraft()
    getattr(screen, why).add("axe")

    assert await pick(screen).pick_hero(AXE) is None

    assert "LOCK IN" not in screen.actions


async def test_the_letters_of_the_last_search_are_erased_before_the_next() -> None:
    screen = FakeDraft()
    screen.banned.add("axe")
    actuation = pick(screen)

    await actuation.pick_hero(AXE)
    await actuation.pick_hero(find_hero("Zeus"))

    assert screen.actions[-4:] == ["erase(16)", letters("zuus"), "select zuus", "LOCK IN"]


async def test_letters_the_owner_left_in_the_grid_are_erased_first() -> None:
    screen = FakeDraft()
    screen.typed = "RU"

    await pick(screen).pick_hero(AXE)

    assert screen.actions[0].startswith("erase(")
    assert screen.picked == "axe"


async def test_letters_the_owner_left_that_find_nobody_are_erased_too() -> None:
    screen = FakeDraft()
    screen.typed = "QQ"

    await pick(screen).pick_hero(AXE)

    assert screen.actions == [letters("axe"), "erase(16)", letters("axe"), "select axe", "LOCK IN"]


async def test_a_hero_the_owner_picks_after_the_typing_is_not_clicked_over() -> None:
    screen = FakeDraft()
    screen.owner_after = ("type(", lambda: setattr(screen, "picked", "lina"))

    after = await pick(screen).pick_hero(AXE)

    assert after is not None and after.draft is not None and after.draft.picked == "lina"
    assert screen.actions == [letters("axe")]


async def test_a_turn_that_ends_after_the_typing_is_not_clicked_into() -> None:
    screen = FakeDraft()
    screen.owner_after = ("type(", lambda: setattr(screen, "our_turn", False))

    with pytest.raises(TurnOver):
        await pick(screen).pick_hero(AXE)

    assert screen.actions == [letters("axe")]


async def test_another_hero_selected_by_the_owner_is_no_proof_that_ours_is_taken() -> None:
    screen = FakeDraft()
    screen.banned.add("lina")
    screen.owner_after = ("select axe", lambda: setattr(screen, "shown", "lina"))

    with pytest.raises(ActionNotConfirmed):
        await pick(screen).pick_hero(AXE)

    assert "LOCK IN" not in screen.actions


async def test_a_click_that_selects_nothing_is_no_proof_that_the_hero_is_gone() -> None:
    screen = FakeDraft()
    screen.deaf_clicks = 1
    actuation = pick(screen)

    with pytest.raises(ActionNotConfirmed, match="selected nothing"):
        await actuation.pick_hero(AXE)
    await actuation.pick_hero(AXE)

    assert screen.picked == "axe"


async def test_letters_that_never_reach_the_grid_are_a_failure_and_not_a_ban() -> None:
    screen = FakeDraft()
    screen.hears_letters = False

    with pytest.raises(ActionNotConfirmed, match="typing AXE did not reach the hero grid"):
        await pick(screen).pick_hero(AXE)

    assert screen.actions == [letters("axe"), "erase(16)"]  # they may stand in the chat


async def test_nothing_is_typed_outside_the_owners_turn() -> None:
    screen = FakeDraft()
    screen.our_turn = False

    with pytest.raises(TurnOver):
        await pick(screen).pick_hero(AXE)

    assert screen.actions == []


async def test_a_hero_the_owner_picked_meanwhile_is_left_alone() -> None:
    screen = FakeDraft()
    screen.picked = "zuus"

    after = await pick(screen).pick_hero(AXE)

    assert after is not None and after.draft is not None and after.draft.picked == "zuus"
    assert screen.actions == []


async def test_input_waits_while_the_owner_uses_the_mac() -> None:
    screen = FakeDraft()
    screen.idle = [0.2, 0.2, 60.0]
    clock = FakeClock()
    started = clock.now()

    await LiveActuation(screen, clock, screen).pick_hero(AXE)

    assert (clock.now() - started).total_seconds() >= 1.0
    assert screen.picked == "axe"


async def test_a_lock_in_that_does_nothing_is_reported() -> None:
    screen = FakeDraft()
    screen.lock_in_works = False

    with pytest.raises(ActionNotConfirmed, match="pressing lock_in picked no hero"):
        await pick(screen).pick_hero(AXE)

    assert screen.actions.count("LOCK IN") == 2


async def test_random_is_pressed_while_dota_offers_it() -> None:
    screen = FakeDraft()

    after = await pick(screen).pick_random()

    assert after is not None and after.draft is not None and after.draft.picked == "axe"
    assert screen.actions == ["RANDOM"]


async def test_a_grey_random_is_not_pressed() -> None:
    screen = FakeDraft()
    screen.offers_random = False

    assert await pick(screen).pick_random() is None

    assert screen.actions == []


async def test_dota_is_brought_to_the_front_before_anything_is_typed() -> None:
    screen = FakeDraft()
    screen.window = WindowInfo(**{**WINDOW.__dict__, "frontmost": False})

    await pick(screen).pick_hero(AXE)

    assert screen.actions[0] == "bring_dota_to_front"
    assert screen.picked == "axe"
