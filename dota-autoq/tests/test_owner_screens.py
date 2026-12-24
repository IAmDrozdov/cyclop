"""The owner's own Dota screens, read by Apple Vision: MacBook (16:10 letterboxed) and monitor.

Screenshots: fixtures/macbook_builtin_2x/owner_screenshots (first four from the MacBook, the
match-found dialog from a 2560 x 1440 monitor), owner_draft, owner_2026_12_24 and live_draft.
They show other players, so they stay on the owner's Mac (.gitignore) and the tests are skipped
without them.
"""

from pathlib import Path

import cv2
import numpy as np
import pytest

from autoq.perception import ScreenState
from autoq.perception.classifier import Classification, Classifier, Look
from autoq.perception.dota import DETECTORS
from autoq.perception.draft import Phase
from autoq.perception.layout import Image, Point
from autoq.perception.vision import VisionTextReader
from autoq.session import Role

FIXTURES = Path(__file__).parent.parent / "fixtures" / "macbook_builtin_2x"
pytestmark = pytest.mark.skipif(not FIXTURES.exists(), reason="the owner's screenshots are local")
CLASSIFIER = Classifier(DETECTORS, VisionTextReader())
NEAR = 0.01
"""A click lands within 1% of the window of the button's centre, measured by hand."""


ALL_ROLES = {f"{role}_on" for role in Role}


def screenshot(name: str, folder: str | None = None) -> Image:
    folder = folder or ("owner_draft" if name.startswith("draft") else "owner_screenshots")
    image = cv2.imread(str(FIXTURES / folder / name))
    assert image is not None, name
    return np.asarray(image, dtype=np.uint8)


def classify(name: str, folder: str | None = None) -> Classification:
    return CLASSIFIER.classify(screenshot(name, folder))


def near(found: Point, x: float, y: float) -> bool:
    return abs(found.x - x) < NEAR and abs(found.y - y) < NEAR


def test_the_main_menu_offers_play_dota() -> None:
    seen = classify("0001_main_menu.png")

    assert seen.screen is ScreenState.MAIN_MENU
    assert near(seen.targets["play_dota"], 0.870, 0.942)


def test_the_play_panel_opens_on_ranked_by_default() -> None:
    seen = classify("0002_play_panel.png")

    assert seen.screen is ScreenState.PLAY_PANEL
    assert seen.facts == {"ranked_page"} | ALL_ROLES
    assert near(seen.targets["find_match"], 0.870, 0.941)
    assert near(seen.targets["unranked"], 0.820, 0.804)
    assert "turbo" not in seen.targets


def test_the_unranked_page_shows_which_modes_are_ticked() -> None:
    seen = classify("0003_play_panel.png")

    assert seen.screen is ScreenState.PLAY_PANEL
    assert seen.facts == {"unranked_page", "turbo_on", "all_pick_off"}
    assert near(seen.targets["turbo"], 0.788, 0.754)
    assert near(seen.targets["all_pick"], 0.788, 0.676)
    assert near(seen.targets["ranked"], 0.811, 0.564)


def test_the_queue_names_its_mode_and_offers_the_red_cancel() -> None:
    seen = classify("0004_queue_searching.png")

    assert seen.screen is ScreenState.QUEUE_SEARCHING
    assert seen.facts == {"queue_ranked", "queue_all_pick"}
    assert near(seen.targets["cancel"], 0.956, 0.940)


def test_match_found_on_the_monitor_locates_accept_above_the_dota_plus_panel() -> None:
    seen = classify("0005_match_found.png")

    assert seen.screen is ScreenState.MATCH_FOUND
    assert seen.facts == {"match_all_pick"}
    assert set(seen.targets) == {"accept"}
    assert near(seen.targets["accept"], 0.498, 0.367)


def test_a_live_ranked_match_found_locates_accept() -> None:
    seen = classify("match_found.png", "live_ranked")

    assert seen.screen is ScreenState.MATCH_FOUND
    assert near(seen.targets["accept"], 0.499, 0.358)


def test_the_box_after_an_answered_dialog_is_waiting_for_players() -> None:
    seen = classify("waiting_for_players.png", "live_ranked")

    assert seen.screen is ScreenState.WAITING_FOR_PLAYERS
    assert seen.facts == {"returning"}
    assert seen.targets == {}


def test_the_panel_the_owner_searches_from_is_read_on_both_pages() -> None:
    ranked = classify("ranked_roles.png", "owner_2026_12_24")
    unranked = classify("unranked_turbo.png", "owner_2026_12_24")

    assert ranked.screen is unranked.screen is ScreenState.PLAY_PANEL
    assert ranked.facts == {"ranked_page"} | ALL_ROLES
    assert near(ranked.targets["unranked"], 0.842, 0.818)
    assert unranked.facts == {"unranked_page", "turbo_on", "all_pick_off"}
    assert near(unranked.targets["turbo"], 0.809, 0.765)
    assert near(unranked.targets["find_match"], 0.884, 0.958)


@pytest.mark.parametrize(
    ("name", "folder", "x", "rows", "half"),
    [
        ("ranked_roles.png", "owner_2026_12_24", 2073, (805, 837, 869, 901, 933), 9),
        ("0002_play_panel.png", "owner_screenshots", 2388, (1092, 1134, 1176, 1219, 1260), 11),
    ],
)
def test_every_role_is_read_from_its_own_checkbox(
    name: str, folder: str, x: int, rows: tuple[int, ...], half: int
) -> None:
    """On both displays: a checkbox is emptied by painting its light square black."""
    image = screenshot(name, folder)
    height, width = image.shape[:2]
    for role, y in zip(Role, rows, strict=True):
        emptied = image.copy()
        emptied[y - half : y + half, x - half : x + half] = 0

        seen = CLASSIFIER.classify(emptied)

        assert seen.facts == {"ranked_page", f"{role}_off"} | ALL_ROLES - {f"{role}_on"}
        assert abs(seen.targets[role].x * width - x) < half
        assert abs(seen.targets[role].y * height - y) < half


def test_a_match_somebody_did_not_accept_goes_back_to_the_queue() -> None:
    seen = classify("returning.png", "owner_2026_12_24")

    assert seen.screen is ScreenState.WAITING_FOR_PLAYERS
    assert seen.facts == {"returning"}


def test_the_owners_turn_and_the_hero_they_picked() -> None:
    turn = classify("our_turn.png", "owner_2026_12_24")
    after = classify("picked_rubick.png", "owner_2026_12_24")

    assert turn.draft is not None and turn.draft.our_turn and not turn.draft.has_hero
    assert {"slark", "lion", "queenofpain", "doom_bringer"} <= turn.draft.gone
    assert turn.targets == {}  # nothing is chosen yet, and RANDOM is grey
    assert after.draft is not None and not after.draft.our_turn
    assert after.draft.picked == "rubick"


@pytest.mark.parametrize("name", ["pick_phase.png", "return_to_game.png"])
def test_a_started_match_is_recognised_in_its_draft_and_from_the_menu(name: str) -> None:
    assert classify(name, "live_ranked").screen is ScreenState.IN_MATCH


def test_an_unread_accept_is_placed_under_the_title_on_the_button() -> None:
    image = screenshot("0005_match_found.png")
    image[500:555, 1170:1380] = image[520, 1100]  # paint the word over with the button's green

    seen = CLASSIFIER.classify(image)

    assert "accept_guessed" in seen.facts
    assert near(seen.targets["accept"], 0.498, 0.367)


def test_letters_typed_into_the_owners_grid_light_the_portraits_they_find() -> None:
    seen = classify("draft_typed_ru_2560x1440.png")

    assert seen.screen is ScreenState.IN_MATCH
    draft = seen.draft
    assert draft is not None and draft.phase is Phase.PICK
    assert not draft.our_turn  # "WAITING ON RADIANT"
    assert len(draft.found) == 6
    assert near(draft.found[0], 0.419, 0.233)  # Rubick, first of MID TRYHARD
    assert {"axe", "antimage", "sniper"} <= draft.gone
    assert seen.targets == {}  # LOCK IN and RANDOM are grey


def test_a_live_draft_is_followed_from_loading_to_the_picked_hero() -> None:
    """Frames of the owner's games on 2026-12-24, in the order they come."""
    dark, connecting, sliding, picked = (
        classify(f"{name}_2560x1440.png", "live_draft")
        for name in ("loading_dark", "players_connecting", "pick_slides_away", "picked_jakiro")
    )

    assert dark.screen is ScreenState.UNKNOWN
    assert connecting.draft is not None and connecting.draft.phase is Phase.LOADING
    # The grid leaves the screen for a moment after a pick: nothing there may be pressed.
    assert sliding.draft is not None and not sliding.draft.our_turn
    assert sliding.targets == {} and sliding.draft.found == ()
    assert "void_spirit" in sliding.draft.gone
    assert picked.draft is not None and picked.draft.picked == "jakiro"


@pytest.mark.parametrize(
    ("name", "top", "aspect"),
    [
        ("0001_main_menu.png", 32 / 1960, 1.6),
        ("0002_play_panel.png", 36 / 1964, 1.6),
        ("0005_match_found.png", 0.0, 16 / 9),
    ],
)
def test_the_macbook_letterbox_is_cut_and_the_monitor_is_drawn_whole(
    name: str, top: float, aspect: float
) -> None:
    look = Look(screenshot(name))

    assert look.content.y == pytest.approx(top, abs=0.002)
    assert look.aspect == pytest.approx(aspect, abs=0.01)
