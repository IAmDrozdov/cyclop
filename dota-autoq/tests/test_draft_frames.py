"""The draft read from the research frames (docs/research/dota-screens.md) by Apple Vision.

They are frames of other people's videos, so they stay on the owner's Mac (.scratch/web-frames)
and the tests are skipped without them.
"""

from functools import cache
from pathlib import Path

import cv2
import numpy as np
import pytest

from autoq.perception import ScreenState
from autoq.perception.classifier import Classification, Classifier
from autoq.perception.dota import DETECTORS
from autoq.perception.draft import Draft, Phase
from autoq.perception.vision import VisionTextReader

FRAMES = Path(__file__).parent.parent / ".scratch" / "web-frames"
pytestmark = pytest.mark.skipif(not FRAMES.exists(), reason="the research frames are local")
CLASSIFIER = Classifier(DETECTORS, VisionTextReader())


@cache
def classify(name: str) -> Classification:
    image = cv2.imread(str(FRAMES / f"{name}__1.png"))
    assert image is not None, name
    return CLASSIFIER.classify(np.asarray(image, dtype=np.uint8))


def draft(name: str) -> Draft:
    seen = classify(name)
    assert seen.screen is ScreenState.IN_MATCH and seen.draft is not None
    return seen.draft


@pytest.mark.parametrize(
    ("name", "phase"),
    [
        ("loading", Phase.LOADING),
        ("ban_nomination", Phase.BAN),
        ("draft_my_turn", Phase.PICK),
        ("strategy_time", Phase.STRATEGY),
    ],
)
def test_the_phase_is_read(name: str, phase: Phase) -> None:
    assert draft(name).phase is phase


@pytest.mark.parametrize(
    ("name", "ours"),
    [
        ("draft_my_turn", True),  # Ranked: SELECT TWO HEROES FOR YOUR TEAM
        ("turbo_draft_start", True),  # Turbo: CHOOSE YOUR HERO
        ("draft_not_my_turn", False),  # WAITING ON DIRE
        ("ban_nomination", False),
        ("draft_hero_picked", False),
        ("strategy_time", False),
    ],
)
def test_the_owner_may_pick_only_while_the_title_says_so(name: str, ours: bool) -> None:
    assert draft(name).our_turn is ours


@pytest.mark.parametrize(
    ("name", "shown", "targets"),
    [
        ("draft_my_turn", None, set()),
        ("draft_hero_selected", "monkey_king", {"lock_in"}),
        ("turbo_draft_start", "viper", {"lock_in", "random"}),
        ("draft_hero_unavailable", "sniper", {"random"}),
    ],
)
def test_the_selected_hero_and_the_buttons_that_can_be_pressed(
    name: str, shown: str | None, targets: set[str]
) -> None:
    assert draft(name).shown == shown
    assert set(classify(name).targets) == targets


def test_a_banned_hero_says_so_in_the_right_panel() -> None:
    assert draft("draft_hero_unavailable").shown_banned
    assert not draft("draft_hero_selected").shown_banned


@pytest.mark.parametrize(
    ("name", "hero"), [("draft_hero_picked", "viper"), ("strategy_time", "bounty_hunter")]
)
def test_the_picked_hero_is_named(name: str, hero: str) -> None:
    seen = draft(name)

    assert (seen.has_hero, seen.picked) == (True, hero)


def test_the_chat_names_the_heroes_that_are_gone() -> None:
    assert {"queenofpain", "sven", "rubick", "pudge", "mirana"} <= draft("draft_my_turn").gone


def test_a_grid_nobody_typed_into_has_no_found_portraits() -> None:
    for name in ("draft_my_turn", "draft_hero_selected", "turbo_draft_start"):
        assert draft(name).found == ()
