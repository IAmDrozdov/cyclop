"""Perception: turns frames of the Dota window into observed screen states."""

from collections.abc import Mapping
from dataclasses import dataclass, field
from enum import StrEnum
from typing import TYPE_CHECKING, Protocol

if TYPE_CHECKING:
    from autoq.perception.draft import Draft
    from autoq.perception.layout import Point


class ScreenState(StrEnum):
    UNKNOWN = "unknown"
    MAIN_MENU = "main_menu"
    PLAY_PANEL = "play_panel"
    QUEUE_SEARCHING = "queue_searching"
    MATCH_FOUND = "match_found"
    WAITING_FOR_PLAYERS = "waiting_for_players"
    """After Accept, until everyone has accepted or the queue resumes."""
    IN_MATCH = "in_match"
    """Loading, the draft, or the menu over a running game."""


NO_FRAME = "no_frame"
"""The fact of a look that could not see Dota; its UNKNOWN says nothing about the game."""
NO_WINDOW = "no_window"
"""Beside NO_FRAME: Dota has no window at all, so it is closed or restarting."""


@dataclass(frozen=True)
class Observation:
    """One classified frame; `frame` references the evidence frame (a file path for replay)."""

    screen: ScreenState
    confidence: float
    frame: str
    targets: Mapping[str, Point] = field(default_factory=dict)
    """Click targets the detector located, in proportions of the window."""
    facts: frozenset[str] = frozenset()
    """What else the frame shows, e.g. `unranked_page`, `turbo_on`, `queue_turbo`."""
    draft: Draft | None = None
    """With IN_MATCH: the draft, from the loading screen to strategy time."""


class Perception(Protocol):
    async def observe(self) -> Observation: ...
