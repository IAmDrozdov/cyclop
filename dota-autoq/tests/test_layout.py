"""Where Dota draws inside its window, and anchored regions on other aspects."""

import numpy as np
import pytest

from autoq.perception.layout import WHOLE, Anchor, AnchoredRegion, Region, content_box


def picture(height: int, width: int, top: int = 0, bottom: int = 0, level: int = 40) -> np.ndarray:
    image = np.zeros((height, width, 3), dtype=np.uint8)
    image[top : height - bottom] = level
    return image


def test_symmetric_black_bars_are_a_letterbox() -> None:
    # The MacBook: a 16:10 picture in a 1512 x 982 pt window, 36 px bars top and bottom.
    box = content_box(picture(1964, 3024, top=36, bottom=38))

    assert (box.y, box.h) == pytest.approx((36 / 1964, 1890 / 1964))
    assert (box.x, box.w) == (0.0, 1.0)


def test_a_picture_without_bars_is_the_whole_window() -> None:
    assert content_box(picture(1440, 2560)) == WHOLE


def test_a_dark_edge_is_not_a_letterbox() -> None:
    # The monitor's bottom rows are dark but not black (up to level 6).
    image = picture(1440, 2560)
    image[-30:] = 6

    assert content_box(image) == WHOLE


def test_black_on_one_side_only_is_not_a_letterbox() -> None:
    assert content_box(picture(1440, 2560, bottom=60)) == WHOLE


NARROWER = (16 / 9) / (16 / 10)
"""How much wider, in window proportions, a height-scaled element is on 16:10 than on 16:9."""


def test_a_left_anchored_region_keeps_its_distance_to_the_left_edge() -> None:
    region = AnchoredRegion(Anchor.LEFT, 0.1, 0.2, 0.2, 0.1).at(16 / 10)

    assert (region.x, region.w) == pytest.approx((0.1 * NARROWER, 0.2 * NARROWER))


def test_a_right_anchored_region_keeps_its_distance_to_the_right_edge() -> None:
    region = AnchoredRegion(Anchor.RIGHT, 0.7, 0.2, 0.2, 0.1).at(16 / 10)

    assert 1 - (region.x + region.w) == pytest.approx(0.1 * NARROWER)
    assert region.w == pytest.approx(0.2 * NARROWER)


def test_a_centred_region_stays_centred() -> None:
    region = AnchoredRegion(Anchor.CENTRE, 0.3, 0.2, 0.4, 0.1).at(16 / 10)

    assert region.x + region.w / 2 == pytest.approx(0.5)
    assert region.w == pytest.approx(0.4 * NARROWER)


def test_a_region_inside_the_content_box_is_given_in_window_proportions() -> None:
    content = Region(0.0, 0.02, 1.0, 0.96)

    region = Region(0.5, 0.5, 0.1, 0.1).within(content)

    assert (region.y, region.h) == pytest.approx((0.02 + 0.48, 0.096))
