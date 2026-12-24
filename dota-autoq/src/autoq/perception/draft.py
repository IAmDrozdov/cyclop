"""The draft screen: its phase, whose turn it is, the hero shown, the buttons and the grid.

Regions and texts: docs/research/dota-screens.md, "Draft".
"""

from collections.abc import Iterable, Mapping
from dataclasses import dataclass, field
from enum import StrEnum
from typing import TYPE_CHECKING, Any

import cv2
import numpy as np
from numpy.typing import NDArray

from autoq.heroes import read_gone, read_hero
from autoq.perception.layout import Anchor, AnchoredRegion, Point
from autoq.perception.text import TextBox, find, normalize

if TYPE_CHECKING:
    from autoq.perception.classifier import Look

PHASE = AnchoredRegion(Anchor.CENTRE, 0.42, 0.005, 0.16, 0.11)
"""Top centre: the mode and the phase under the timer, or the loading line."""
TITLE = AnchoredRegion(Anchor.CENTRE, 0.22, 0.125, 0.56, 0.05)
"""Under it: who may pick now."""
SHOWN = AnchoredRegion(Anchor.CENTRE, 0.70, 0.165, 0.20, 0.055)
"""The right panel's header: the selected hero, or CHOOSE YOUR HERO."""
VERDICT = AnchoredRegion(Anchor.CENTRE, 0.70, 0.43, 0.20, 0.09)
"""Across the right panel: "Hero Banned"."""
CHAT = AnchoredRegion(Anchor.CENTRE, 0.435, 0.80, 0.21, 0.155)
ENTERING = AnchoredRegion(Anchor.CENTRE, 0.06, 0.11, 0.32, 0.085)
"""Top left once a hero is picked: ENTERING BATTLE AS, the hero under it."""
GRID = AnchoredRegion(Anchor.CENTRE, 0.05, 0.17, 0.64, 0.53)
LOCK_IN = AnchoredRegion(Anchor.CENTRE, 0.80, 0.742, 0.035, 0.012)
"""A corner of the LOCK IN button without text on it."""
LOCK_IN_BUTTON = AnchoredRegion(Anchor.CENTRE, 0.700, 0.735, 0.140, 0.060)
RANDOM = AnchoredRegion(Anchor.CENTRE, 0.850, 0.741, 0.008, 0.05)
RANDOM_BUTTON = AnchoredRegion(Anchor.CENTRE, 0.847, 0.735, 0.048, 0.060)

LIT_LEVEL = 55.0
LIT_BLUE = 18.0
"""A button that can be pressed is slate blue, about (54, 65, 84) or brighter; a dead one is a
neutral grey of 40."""
RING_HSV = ((82, 90, 90), (98, 255, 255))
"""The border around a portrait that the typed letters found."""
RING_HEIGHT = (0.055, 0.14)
RING_ASPECT = (0.52, 0.76)
RING_COVER = 0.6


class Phase(StrEnum):
    LOADING = "loading"
    BAN = "ban"
    PICK = "pick"
    STRATEGY = "strategy"
    """Every hero is picked."""


@dataclass(frozen=True)
class Draft:
    """What one frame of the draft shows; heroes are catalogue keys."""

    phase: Phase
    our_turn: bool = False
    """The team, or in Turbo the owner, may pick now and the owner has no hero yet."""
    shown: str | None = None
    """The hero selected in the right panel, which LOCK IN would pick."""
    shown_banned: bool = False
    has_hero: bool = False
    picked: str | None = None
    """The owner's hero; None with `has_hero` when its name could not be read."""
    gone: frozenset[str] = frozenset()
    """Heroes the chat reports as banned, or as chosen by both teams."""
    found: tuple[Point, ...] = ()
    """Portraits the typed letters found; a custom grid can show one hero several times."""
    grid_level: float = field(default=0.0, compare=False)
    """How bright the hero grid is; typed letters dim every portrait they do not find."""


@dataclass(frozen=True)
class DraftRead:
    draft: Draft
    confidence: float
    targets: Mapping[str, Point] = field(default_factory=dict)
    """`lock_in` and `random`, each only while its button can be pressed."""


def read_draft(look: Look) -> DraftRead | None:
    """The draft on this frame, or None when it shows none."""
    strip = look.texts(look.region(PHASE))
    for phrase, phase in (
        ("STRATEGY TIME", Phase.STRATEGY),
        ("PLAYERS CONNECTING", Phase.LOADING),
        ("BAN PHASE", Phase.BAN),
    ):
        label = find(strip, phrase)
        if label is not None:
            hero = _entering(look) if phase is Phase.STRATEGY else (False, None)
            draft = Draft(phase, has_hero=hero[0], picked=hero[1])
            return DraftRead(draft, label.confidence)
    title = look.texts(look.region(TITLE))
    turn = _turn(title)
    label = find(strip, "PICK PHASE")
    if label is None and turn is None:
        return None
    has_hero, picked = (False, None) if turn is not None else _entering(look)
    confidence = label.confidence if label else 1.0
    if has_hero:
        draft = Draft(Phase.PICK, has_hero=True, picked=picked, gone=_gone(look))
        return DraftRead(draft, confidence)
    return _pick_phase(look, turn is True, confidence)


def _pick_phase(look: Look, our_turn: bool, confidence: float) -> DraftRead:
    names = (read_hero(box.text) for box in look.texts(look.region(SHOWN)))
    shown = next((hero.key for hero in names if hero is not None), None)
    verdict = look.texts(look.region(VERDICT)) if shown else ()
    targets = {}
    if _lit(look, LOCK_IN):
        targets["lock_in"] = LOCK_IN_BUTTON.point_at(look.aspect, look.content)
    if _lit(look, RANDOM):
        targets["random"] = RANDOM_BUTTON.point_at(look.aspect, look.content)
    draft = Draft(
        Phase.PICK,
        our_turn=our_turn,
        shown=shown,
        shown_banned=find(verdict, "HERO BANNED") is not None,
        gone=_gone(look),
        found=_found(look),
        grid_level=_grid_level(look),
    )
    return DraftRead(draft, confidence, targets)


def _turn(title: Iterable[TextBox]) -> bool | None:
    """True for "SELECT TWO HEROES FOR YOUR TEAM" (Ranked) and "CHOOSE YOUR HERO" (Turbo),
    False for "WAITING ON DIRE", None for anything else."""
    for box in title:
        line = normalize(box.text)
        if line.startswith("SELECT ") and "TEAM" in line or line == "CHOOSE YOUR HERO":
            return True
        if line.startswith("WAITING ON"):
            return False
    return None


def _entering(look: Look) -> tuple[bool, str | None]:
    boxes = look.texts(look.region(ENTERING))
    if find(boxes, "ENTERING BATTLE AS") is None:
        return False, None
    names = (read_hero(box.text) for box in boxes)
    return True, next((hero.key for hero in names if hero is not None), None)


def _gone(look: Look) -> frozenset[str]:
    told = (read_gone(box.text) for box in look.texts(look.region(CHAT)))
    return frozenset(hero.key for hero in told if hero is not None)


def _lit(look: Look, corner: AnchoredRegion) -> bool:
    pixels = look.region(corner).crop(look.image).reshape(-1, 3)
    blue, green, red = (float(level) for level in np.median(pixels, axis=0))
    return (blue + green + red) / 3 > LIT_LEVEL and blue - red > LIT_BLUE


def _grid_level(look: Look) -> float:
    """The brightest tenth of the grid starts here: about 140 as it is, 80 during a search."""
    return float(np.percentile(look.region(GRID).crop(look.image).mean(axis=2), 90))


def _found(look: Look) -> tuple[Point, ...]:
    """Centres of the portraits with the search's border, top to bottom."""
    height, width = look.image.shape[:2]
    region = look.region(GRID)
    x0, y0, _, _ = region.bounds(width, height)
    hsv = cv2.cvtColor(region.crop(look.image), cv2.COLOR_BGR2HSV)
    mask = cv2.inRange(hsv, np.array(RING_HSV[0]), np.array(RING_HSV[1]))
    contours, _ = cv2.findContours(mask, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    found = []
    for contour in contours:
        x, y, w, h = cv2.boundingRect(contour)
        tall = RING_HEIGHT[0] <= h / (look.content.h * height) <= RING_HEIGHT[1]
        if not tall or not RING_ASPECT[0] <= w / h <= RING_ASPECT[1]:
            continue
        if _ring_cover(mask[y : y + h, x : x + w]) < RING_COVER:
            continue
        found.append(Point((x0 + x + w / 2) / width, (y0 + y + h / 2) / height))
    return tuple(sorted(found, key=lambda point: (point.y, point.x)))


def _ring_cover(box: NDArray[Any]) -> float:
    """How much of the box's outline is border: a picture that merely has the colour is not."""
    edge = max(2, box.shape[1] // 8)
    rows = [box[:edge].max(axis=0), box[-edge:].max(axis=0)]
    columns = [box[:, :edge].max(axis=1), box[:, -edge:].max(axis=1)]
    return min(float((side > 0).mean()) for side in rows + columns)
