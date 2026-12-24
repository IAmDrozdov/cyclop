"""Screen classifier: ordered detectors over a frame; the first that matches names the state."""

from collections.abc import Mapping, Sequence
from dataclasses import dataclass, field
from typing import TYPE_CHECKING, Protocol

import numpy as np

from autoq.perception import ScreenState
from autoq.perception.layout import AnchoredRegion, Image, Point, Region, content_box
from autoq.perception.text import TextBox, TextReader, find

if TYPE_CHECKING:
    from autoq.perception.draft import Draft

__all__ = ["Image", "Region"]


class Look:
    """One frame being classified: the image plus OCR of its regions, each read at most once."""

    def __init__(self, image: Image, reader: TextReader | None = None) -> None:
        self.image = image
        height, width = image.shape[:2]
        self.content = content_box(image)
        """Where Dota draws, without letterbox bars; regions are placed inside it."""
        self.aspect = (self.content.w * width) / (self.content.h * height)
        self._reader = reader
        self._texts: dict[Region, tuple[TextBox, ...]] = {}

    def region(self, anchored: AnchoredRegion) -> Region:
        """`anchored` on this frame, in proportions of the whole window."""
        return anchored.at(self.aspect).within(self.content)

    def pixel_box(self, centre: Point, half_w: float, half_h: float) -> Image:
        """Pixels around a window point; half sizes are in window proportions."""
        return Region(centre.x - half_w, centre.y - half_h, 2 * half_w, 2 * half_h).crop(self.image)

    def texts(self, region: Region) -> tuple[TextBox, ...]:
        """Lines of text in `region`, boxes in proportions of the whole window."""
        if region not in self._texts:
            self._texts[region] = self._read(region)
        return self._texts[region]

    @property
    def read(self) -> Mapping[Region, tuple[TextBox, ...]]:
        """Every region read so far, for the frame log."""
        return self._texts

    def _read(self, region: Region) -> tuple[TextBox, ...]:
        if self._reader is None:
            return ()
        height, width = self.image.shape[:2]
        x0, y0, x1, y1 = region.bounds(width, height)
        crop_w, crop_h = x1 - x0, y1 - y0
        return tuple(
            TextBox(
                text=box.text,
                confidence=box.confidence,
                x=(x0 + box.x * crop_w) / width,
                y=(y0 + box.y * crop_h) / height,
                w=box.w * crop_w / width,
                h=box.h * crop_h / height,
            )
            for box in self._reader.read(self.image[y0:y1, x0:x1])
        )


@dataclass(frozen=True)
class Detection:
    """A detector's match: its confidence, the click targets it located (window proportions)
    and facts about the screen, such as which play-panel page is open."""

    confidence: float
    targets: Mapping[str, Point] = field(default_factory=dict)
    facts: frozenset[str] = frozenset()
    draft: Draft | None = None


class Detector(Protocol):
    @property
    def screen(self) -> ScreenState: ...

    def detect(self, look: Look) -> Detection | None:
        """The match, or None when the frame does not show `screen`."""
        ...


@dataclass(frozen=True)
class PixelProbe:
    """Matches when the mean colour of a region is within `tolerance` of `color` (BGR)."""

    screen: ScreenState
    region: Region
    color: tuple[int, int, int]
    tolerance: float = 24.0

    def detect(self, look: Look) -> Detection | None:
        mean = self.region.crop(look.image).reshape(-1, 3).mean(axis=0)
        distance = float(np.abs(mean - np.array(self.color)).max())
        confidence = 1.0 - distance / self.tolerance
        return Detection(confidence) if confidence > 0 else None


@dataclass(frozen=True)
class TextTarget:
    """A click target found by the text on it, searched for in `region`."""

    name: str
    phrase: str
    region: AnchoredRegion


@dataclass(frozen=True)
class TextDetector:
    """Matches when `phrase` (or one of `alternatives`) is read in `region`; locates `targets`."""

    screen: ScreenState
    region: AnchoredRegion
    phrase: str
    alternatives: tuple[str, ...] = ()
    targets: tuple[TextTarget, ...] = ()

    def detect(self, look: Look) -> Detection | None:
        boxes = look.texts(look.region(self.region))
        for phrase in (self.phrase, *self.alternatives):
            box = find(boxes, phrase)
            if box is not None:
                return Detection(box.confidence, self._locate(look, box, phrase))
        return None

    def _locate(self, look: Look, anchor_box: TextBox, phrase: str) -> dict[str, Point]:
        located = {}
        for target in self.targets:
            if target.phrase == phrase:
                located[target.name] = anchor_box.centre
                continue
            box = find(look.texts(look.region(target.region)), target.phrase)
            if box is not None:
                located[target.name] = box.centre
        return located


@dataclass(frozen=True)
class Classification:
    screen: ScreenState
    confidence: float
    targets: Mapping[str, Point]
    texts: Mapping[Region, tuple[TextBox, ...]]
    facts: frozenset[str] = frozenset()
    draft: Draft | None = None


class Classifier:
    def __init__(self, detectors: Sequence[Detector], reader: TextReader | None = None) -> None:
        self._detectors = tuple(detectors)
        self._reader = reader

    def classify(self, image: Image) -> Classification:
        look = Look(image, self._reader)
        for detector in self._detectors:
            detection = detector.detect(look)
            if detection is not None:
                return Classification(
                    detector.screen,
                    detection.confidence,
                    detection.targets,
                    look.read,
                    detection.facts,
                    detection.draft,
                )
        return Classification(ScreenState.UNKNOWN, 0.0, {}, look.read)
