"""Where a live capture looks: the Dota window's own display, in that display's points."""

import pytest
import Quartz

from autoq.perception.live import display_index, source_rect
from autoq.perception.replay import FrameUnavailable

MONITOR = Quartz.CGRectMake(0, 0, 2560, 1440)
MACBOOK_BELOW = Quartz.CGRectMake(512, 1440, 1512, 982)


def test_the_window_is_cropped_from_the_display_below_the_monitor() -> None:
    window = Quartz.CGRectMake(512, 1440, 1512, 982)

    index = display_index(window, [MONITOR, MACBOOK_BELOW])

    assert index == 1
    assert source_rect(window, MACBOOK_BELOW) == Quartz.CGRectMake(0, 0, 1512, 982)


def test_a_windowed_dota_keeps_its_offset_on_the_monitor() -> None:
    window = Quartz.CGRectMake(253, 268, 1006, 653)

    assert display_index(window, [MONITOR, MACBOOK_BELOW]) == 0
    assert source_rect(window, MONITOR) == window


def test_a_window_on_no_display_is_an_unavailable_frame() -> None:
    # A Space switch slides the window far to the side for a moment.
    with pytest.raises(FrameUnavailable, match="on no display"):
        display_index(Quartz.CGRectMake(11039, 0, 1512, 982), [MONITOR, MACBOOK_BELOW])
