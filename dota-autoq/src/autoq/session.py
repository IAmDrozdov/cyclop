"""Session domain types: settings, states, transitions and the stored record."""

from dataclasses import dataclass
from datetime import datetime
from enum import StrEnum


class Mode(StrEnum):
    RANKED = "ranked"
    TURBO = "turbo"


class PickTiming(StrEnum):
    EARLY = "early"
    LATE = "late"


class OnExhausted(StrEnum):
    RANDOM = "random"
    NONE = "none"


class SessionState(StrEnum):
    IDLE = "idle"
    ENSURE_CLIENT = "ensure_client"
    START_SEARCH = "start_search"
    QUEUEING = "queueing"
    MATCH_FOUND = "match_found"
    ACCEPTED = "accepted"
    DRAFTING = "drafting"
    """The match has started and the session watches its draft for the owner's turn."""
    PICKING = "picking"
    """Clicking in the draft; `detail` names the hero, none for a random one."""
    PICKED = "picked"
    """The screen shows the owner's hero, named in `detail`."""
    CANCELLED = "cancelled"


class Outcome(StrEnum):
    ACCEPTED = "accepted"
    """A match was accepted and left the queue for good; the end of a session without heroes."""
    PICKED = "picked"
    """The draft ended with a hero for the owner."""
    UNPICKED = "unpicked"
    """The match was accepted, but the session gave up on picking a hero: the owner must."""
    CANCELLED = "cancelled"
    FAILED = "failed"
    INTERRUPTED = "interrupted"
    MISSED = "missed"
    """A match was found and answered while the program could not see Dota."""
    REHEARSED = "rehearsed"
    """A rehearsal reached match found and left the dialog to the owner."""


@dataclass(frozen=True)
class SessionSettings:
    """A preset with the session's overrides applied."""

    preset: str
    mode: Mode
    hero_list: tuple[str, ...]
    """Catalogue keys in order of preference; empty leaves the draft to the owner."""
    pick_timing: PickTiming
    source: str
    rehearsal: bool = False
    """Never answer a match-found dialog: announce the Accept click and leave it to the owner."""


@dataclass(frozen=True)
class Transition:
    """One state change; `frame` is the evidence frame, None when a command triggered it."""

    session_id: str
    seq: int
    from_state: SessionState
    to_state: SessionState
    at: datetime
    trigger: str
    frame: str | None
    detail: str | None = None
    """What the owner should know about this step: an announced action, or why it failed."""


@dataclass(frozen=True)
class SessionRecord:
    id: str
    settings: SessionSettings
    started_at: datetime
    ended_at: datetime | None
    outcome: Outcome | None
    transitions: tuple[Transition, ...]

    @property
    def state(self) -> SessionState:
        return self.transitions[-1].to_state if self.transitions else SessionState.IDLE
