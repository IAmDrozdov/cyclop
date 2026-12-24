"""Window geometry: points, and regions defined on a 16:9 window that follow Dota's UI anchors."""

from dataclasses import dataclass
from enum import StrEnum

import numpy as np
from numpy.typing import NDArray

Image = NDArray[np.uint8]
"""A BGR frame of the Dota window, height x width x 3."""

REFERENCE_ASPECT = 16 / 9
"""Aspect of the window that anchored regions are written for (docs/research/dota-screens.md)."""


@dataclass(frozen=True)
class Region:
    """A rectangle of the window in proportions of its size (ROI)."""

    x: float
    y: float
    w: float
    h: float

    def bounds(self, width: int, height: int) -> tuple[int, int, int, int]:
        """Pixel bounds `(x0, y0, x1, y1)` on an image of `width` x `height`."""
        x0, y0 = round(self.x * width), round(self.y * height)
        x1 = max(x0 + 1, round((self.x + self.w) * width))
        y1 = max(y0 + 1, round((self.y + self.h) * height))
        return x0, y0, x1, y1

    def crop(self, image: Image) -> Image:
        height, width = image.shape[:2]
        x0, y0, x1, y1 = self.bounds(width, height)
        return image[y0:y1, x0:x1]

    def within(self, box: Region) -> Region:
        """This region of `box`, in proportions of the window `box` belongs to."""
        return Region(
            box.x + self.x * box.w, box.y + self.y * box.h, self.w * box.w, self.h * box.h
        )


WHOLE = Region(0.0, 0.0, 1.0, 1.0)
_BAR_MAX = 2
"""A letterbox row or column is black to within this level; dark game art is brighter."""
_BAR_MIN = 0.005
_BAR_SKEW = 0.01


def content_box(image: Image) -> Region:
    """Where Dota draws inside its window: it letterboxes 16:10 inside a taller MacBook window.

    Only symmetric pure-black bars count, so a dark screen is never mistaken for a letterbox.
    """
    height, width = image.shape[:2]
    top, bottom = _bars(image.max(axis=(1, 2)))
    left, right = _bars(image.max(axis=(0, 2)))
    if not _is_letterbox(top, bottom, height):
        top = bottom = 0
    if not _is_letterbox(left, right, width):
        left = right = 0
    return Region(
        left / width,
        top / height,
        (width - left - right) / width,
        (height - top - bottom) / height,
    )


def _bars(line_max: Image) -> tuple[int, int]:
    lit = (line_max > _BAR_MAX).nonzero()[0]
    if lit.size == 0:
        return 0, 0
    return int(lit[0]), int(line_max.size - 1 - lit[-1])


def _is_letterbox(first: int, last: int, size: int) -> bool:
    return min(first, last) >= _BAR_MIN * size and abs(first - last) <= _BAR_SKEW * size


@dataclass(frozen=True)
class Point:
    """A point in proportions of the window, top-left origin."""

    x: float
    y: float


class Anchor(StrEnum):
    """The window edge an element keeps its distance to; Dota scales the UI with window height."""

    CENTRE = "C"
    LEFT = "L"
    RIGHT = "R"


@dataclass(frozen=True)
class AnchoredRegion:
    """A region measured on a 16:9 window; `at(aspect)` places it on a window of another aspect."""

    anchor: Anchor
    x: float
    y: float
    w: float
    h: float

    def at(self, aspect: float) -> Region:
        factor = REFERENCE_ASPECT / aspect
        if self.anchor is Anchor.CENTRE:
            x = 0.5 + (self.x - 0.5) * factor
        elif self.anchor is Anchor.LEFT:
            x = self.x * factor
        else:
            x = 1 - (1 - self.x) * factor
        w = self.w * factor
        x0, x1 = max(0.0, x), min(1.0, x + w)
        return Region(x0, self.y, x1 - x0, self.h)

    def point_at(self, aspect: float, content: Region = WHOLE) -> Point:
        """The region's centre on a picture of `aspect` drawn at `content` of the window."""
        region = self.at(aspect).within(content)
        return Point(region.x + region.w / 2, region.y + region.h / 2)
