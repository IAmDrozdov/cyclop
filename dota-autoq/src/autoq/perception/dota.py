"""The `macbook_builtin_2x` display profile: the English Dota client, read by OCR text anchors.

Regions are written for a 16:9 picture and follow Dota's anchors, so the same set serves the
MacBook (16:10 letterboxed in its window) and a 16:9 monitor. Measurements and screenshots:
docs/research/dota-screens.md, fixtures/macbook_builtin_2x/owner_screenshots.
"""

from dataclasses import dataclass

import numpy as np

from autoq.perception import ScreenState
from autoq.perception.classifier import Detection, Detector, Look
from autoq.perception.draft import read_draft
from autoq.perception.layout import Anchor, AnchoredRegion, Point
from autoq.perception.text import TextBox, find, matches
from autoq.session import Role

PROFILE = "macbook_builtin_2x"

CORNER = AnchoredRegion(Anchor.RIGHT, 0.76, 0.85, 0.24, 0.14)
"""Bottom-right corner: PLAY DOTA, FIND MATCH, or the queue lines with their cancel button."""
PANEL = AnchoredRegion(Anchor.RIGHT, 0.78, 0.10, 0.21, 0.79)
"""The play panel's column above FIND MATCH: RANKED, UNRANKED and its mode tiles."""
DIALOG = AnchoredRegion(Anchor.CENTRE, 0.30, 0.20, 0.40, 0.45)
"""Match-found dialog: title, mode, ACCEPT and, lower, the decline controls ("Decline Match";
with Dota Plus the quality panel and QUEUE AGAIN at y ~0.59)."""

ACCEPT_BELOW_TITLE = 0.113
"""ACCEPT's centre under the title's centre, in picture heights (0.114 with the Dota Plus
panel, 0.110 without); used only when OCR does not read ACCEPT."""
ROLE_LABELS = {
    Role.HARD_SUPPORT: "HARD SUPPORT",  # before SUPPORT, whose word it holds
    Role.SUPPORT: "SUPPORT",
    Role.OFF_LANE: "OFF LANE",
    Role.MID_LANE: "MID LANE",
    Role.SAFE_LANE: "SAFE LANE",
}
ROLE_BOX = 0.012
"""A role's checkbox, its centre right of the page's text column, in picture heights. Its label is
no guide: OCR takes the icon before it for a letter, or does not."""
ROLE_BOX_HALF = 0.003
"""Half the part of a role's checkbox that is looked at, in picture heights; the light is 0.011."""
CHECKBOX_LEFT = 1.15
"""A mode checkbox's centre left of its label, in label heights."""
DECLINE = ("DECLINE", "QUEUE AGAIN")
DECLINE_MARGIN = (0.06, 0.04)
"""Around a decline label, in picture widths and heights: its button, where no click goes."""


@dataclass(frozen=True)
class MainMenu:
    screen: ScreenState = ScreenState.MAIN_MENU

    def detect(self, look: Look) -> Detection | None:
        button = find(look.texts(look.region(CORNER)), "PLAY DOTA")
        if button is None:
            return None
        return Detection(button.confidence, {"play_dota": button.centre})


@dataclass(frozen=True)
class PlayPanel:
    """The panel opened by PLAY DOTA: FIND MATCH takes PLAY DOTA's place in the corner."""

    screen: ScreenState = ScreenState.PLAY_PANEL

    def detect(self, look: Look) -> Detection | None:
        button = find(look.texts(look.region(CORNER)), "FIND MATCH")
        if button is None:
            return None
        panel = look.texts(look.region(PANEL))
        targets = {"find_match": button.centre}
        facts: set[str] = set()
        for name, phrase in (("ranked", "RANKED"), ("unranked", "UNRANKED")):
            header = find(panel, phrase)
            if header is not None:
                targets[name] = header.centre
        roles = find(panel, "SELECT ROLE")
        if roles is not None:
            facts.add("ranked_page")
            for role, box in _role_boxes(look, panel, roles).items():
                targets[role] = box
                state = _checked(look, box, ROLE_BOX_HALF * look.content.h)
                if state is not None:
                    facts.add(f"{role}_{'on' if state else 'off'}")
        tiles = {
            name: find(panel, phrase)
            for name, phrase in (("all_pick", "ALL PICK"), ("turbo", "TURBO"))
        }
        if all(tiles.values()):
            facts.add("unranked_page")
        for name, label in tiles.items():
            if label is None:
                continue
            box = _checkbox(look, label)
            targets[name] = box
            state = _checked(look, box, 0.3 * label.h)
            if state is not None:
                facts.add(f"{name}_{'on' if state else 'off'}")
        return Detection(button.confidence, targets, frozenset(facts))


@dataclass(frozen=True)
class QueueSearching:
    """The queue panel: the mode line, FINDING MATCH and a red cancel.

    CONFIRMING MATCH shows about a second before the match-found dialog, when the match has
    formed: the state stays a queue, but the cancel is not offered (ADR 0003).
    """

    screen: ScreenState = ScreenState.QUEUE_SEARCHING

    def detect(self, look: Look) -> Detection | None:
        corner = look.texts(look.region(CORNER))
        finding = find(corner, "FINDING MATCH")
        status = finding or find(corner, "CONFIRMING MATCH")
        if status is None:
            return None
        facts = set() if finding else {"confirming_match"}
        for box in corner:
            if matches(box.text, "TURBO"):
                facts.add("queue_turbo")
            if matches(box.text, "RANKED MATCH"):
                facts.add("queue_ranked")
            if matches(box.text, "ALL PICK"):
                facts.add("queue_all_pick")
        targets = {}
        cancel = _red_button_right_of(look, status) if finding else None
        if cancel is not None:
            targets["cancel"] = cancel
        return Detection(status.confidence, targets, frozenset(facts))


@dataclass(frozen=True)
class MatchFound:
    """YOUR GAME IS READY, with ACCEPT under it; never a target on a decline control."""

    screen: ScreenState = ScreenState.MATCH_FOUND

    def detect(self, look: Look) -> Detection | None:
        dialog = look.texts(look.region(DIALOG))
        title = find(dialog, "YOUR GAME IS READY")
        if title is None:
            return None
        facts = set()
        accept = find(dialog, "ACCEPT")
        if accept is not None:
            at = accept.centre
        else:
            at = Point(title.centre.x, title.centre.y + ACCEPT_BELOW_TITLE * look.content.h)
            facts.add("accept_guessed")
        for box in dialog:
            if matches(box.text, "TURBO"):
                facts.add("match_turbo")
            if matches(box.text, "ALL PICK"):
                facts.add("match_all_pick")
        declines = [box for box in dialog if any(matches(box.text, d) for d in DECLINE)]
        if any(_on_button(look, at, box) for box in declines):
            return Detection(title.confidence, {}, frozenset(facts | {"accept_on_decline"}))
        return Detection(title.confidence, {"accept": at}, frozenset(facts))


@dataclass(frozen=True)
class WaitingForPlayers:
    """The box that replaces the match-found dialog once it is answered."""

    screen: ScreenState = ScreenState.WAITING_FOR_PLAYERS

    def detect(self, look: Look) -> Detection | None:
        dialog = look.texts(look.region(DIALOG))
        title = find(dialog, "WAITING FOR PLAYERS")
        if title is None:
            return None
        returning = find(dialog, "RETURNING TO MATCHMAKING") is not None
        return Detection(title.confidence, {}, frozenset({"returning"} if returning else ()))


@dataclass(frozen=True)
class InMatch:
    """A match that has started: its draft, or the menu offering to return to it."""

    screen: ScreenState = ScreenState.IN_MATCH

    def detect(self, look: Look) -> Detection | None:
        back = find(look.texts(look.region(CORNER)), "RETURN TO GAME")
        if back is not None:
            return Detection(back.confidence)
        seen = read_draft(look)
        if seen is None:
            return None
        return Detection(seen.confidence, seen.targets, draft=seen.draft)


def _checkbox(look: Look, label: TextBox) -> Point:
    height, width = look.image.shape[:2]
    return Point(label.x - CHECKBOX_LEFT * label.h * height / width, label.centre.y)


def _role_boxes(look: Look, panel: tuple[TextBox, ...], title: TextBox) -> dict[Role, Point]:
    """The checkboxes under SELECT ROLE whose labels were read."""
    height, width = look.image.shape[:2]
    tokens = find(panel, "ROLE QUEUE TOKENS")
    left = min(title.x, tokens.x) if tokens is not None else title.x
    x = left + ROLE_BOX * look.content.h * height / width
    boxes: dict[Role, Point] = {}
    for line in panel:
        role = next((r for r, name in ROLE_LABELS.items() if matches(line.text, name)), None)
        if role is not None and line.y > title.y:
            boxes[role] = Point(x, line.centre.y)
    return boxes


def _checked(look: Look, box: Point, half: float) -> bool | None:
    """Filled light square, or black inside; None when the probe, `half` of the window's height
    each way, sees neither."""
    height, width = look.image.shape[:2]
    pixels = look.pixel_box(box, half * height / width, half)
    if pixels.size == 0:
        return None
    level = float(pixels.mean())
    if level > 110:
        return True
    if level < 50:
        return False
    return None


def _red_button_right_of(look: Look, text: TextBox) -> Point | None:
    """The cancel button: a red square just right of FINDING MATCH."""
    height, width = look.image.shape[:2]
    x0 = round((text.x + text.w) * width)
    x1 = min(width, x0 + round(3 * text.h * height))
    y0 = max(0, round((text.centre.y - text.h) * height))
    y1 = min(height, round((text.centre.y + text.h) * height))
    patch = look.image[y0:y1, x0:x1].astype(np.int32)
    if patch.size == 0:
        return None
    blue, green, red = patch[..., 0], patch[..., 1], patch[..., 2]
    mask = (red > 90) & (red > 1.8 * green) & (red > 1.8 * blue)
    rows, cols = mask.nonzero()
    if rows.size < 0.2 * (text.h * height) ** 2:
        return None
    return Point(
        (x0 + (cols.min() + cols.max()) / 2) / width,
        (y0 + (rows.min() + rows.max()) / 2) / height,
    )


def _on_button(look: Look, point: Point, label: TextBox) -> bool:
    """Whether `point` falls on the button around `label`, its margins included."""
    dx = DECLINE_MARGIN[0] * look.content.w
    dy = DECLINE_MARGIN[1] * look.content.h
    inside_x = label.x - dx <= point.x <= label.x + label.w + dx
    return inside_x and label.y - dy <= point.y <= label.y + label.h + dy


DETECTORS: tuple[Detector, ...] = (
    MatchFound(),
    WaitingForPlayers(),
    QueueSearching(),
    PlayPanel(),
    MainMenu(),
    InMatch(),
)
"""Most urgent first: a match-found dialog covers whatever is behind it."""
