"""Phrase matching over OCR lines, and anchored regions on windows of other aspects."""

import pytest

from autoq.perception.layout import Anchor, AnchoredRegion
from autoq.perception.text import TextBox, find, matches, normalize


def test_cyrillic_look_alikes_read_as_latin() -> None:
    assert normalize("АССЕРТ") == "ACCEPT"


@pytest.mark.parametrize(
    ("line", "phrase", "expected"),
    [
        ("PLAY DOTA", "PLAY DOTA", True),
        ("Your game is ready!", "YOUR GAME IS READY", True),
        ("FINDING MATCH 0:40", "FINDING MATCH", True),
        ("YOUR GAME IS REAOY", "YOUR GAME IS READY", True),
        ("FINDING MATCH", "FIND MATCH", False),
        ("FIND MATCH", "FINDING MATCH", False),
        ("Decline Match", "ACCEPT", False),
        ("CONFIRMING MATCH", "FINDING MATCH", False),
        ("", "ACCEPT", False),
    ],
)
def test_a_line_matches_a_phrase_as_whole_words_with_one_misread(
    line: str, phrase: str, expected: bool
) -> None:
    assert matches(line, phrase) is expected


def test_find_returns_the_most_confident_match() -> None:
    boxes = [
        TextBox("ACCEPT", 0.5, 0.1, 0.1, 0.1, 0.1),
        TextBox("Decline Match", 1.0, 0.6, 0.5, 0.1, 0.02),
        TextBox("ACCEPT", 0.9, 0.4, 0.45, 0.2, 0.05),
    ]

    found = find(boxes, "ACCEPT")

    assert found is not None and (found.centre.x, found.centre.y) == pytest.approx((0.5, 0.475))


def test_a_region_keeps_its_place_on_a_16_9_window() -> None:
    region = AnchoredRegion(Anchor.RIGHT, 0.76, 0.86, 0.22, 0.13)

    placed = region.at(16 / 9)

    assert (placed.x, placed.y, placed.w, placed.h) == pytest.approx((0.76, 0.86, 0.22, 0.13))


# 16:9 positions and their measured 21:9 positions (docs/research/dota-screens.md)
@pytest.mark.parametrize(
    ("region", "x", "right"),
    [
        (AnchoredRegion(Anchor.CENTRE, 0.229, 0.133, 0.542, 0.037), 0.298, 0.702),
        (AnchoredRegion(Anchor.LEFT, 0.221, 0.02, 0.05, 0.02), 0.164, 0.201),
        (AnchoredRegion(Anchor.RIGHT, 0.814, 0.948, 0.128, 0.023), 0.862, 0.957),
    ],
)
def test_a_region_follows_its_anchor_on_a_wider_window(
    region: AnchoredRegion, x: float, right: float
) -> None:
    placed = region.at(2.39)

    assert (placed.x, placed.x + placed.w) == pytest.approx((x, right), abs=0.002)


def test_a_centred_point_stays_centred_on_the_macbook_window() -> None:
    accept = AnchoredRegion(Anchor.CENTRE, 0.417, 0.446, 0.166, 0.057).point_at(1512 / 982)

    assert (accept.x, accept.y) == pytest.approx((0.5, 0.4745))
