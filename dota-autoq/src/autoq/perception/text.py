"""Text read off a frame: boxes, the reader seam, and tolerant phrase matching."""

import re
from collections.abc import Iterable
from dataclasses import dataclass
from typing import Protocol

from autoq.perception.layout import Image, Point

# Vision sometimes returns Cyrillic look-alikes for Latin capitals ("АССЕРТ" for "ACCEPT").
_HOMOGLYPHS = str.maketrans("АВСЕНІЈКМОРЅТХУ", "ABCEHIJKMOPSTXY")
_NON_WORD = re.compile(r"[^A-Z0-9]+")


@dataclass(frozen=True)
class TextBox:
    """One line of text and its box, in proportions of the image it was read from."""

    text: str
    confidence: float
    x: float
    y: float
    w: float
    h: float

    @property
    def centre(self) -> Point:
        return Point(self.x + self.w / 2, self.y + self.h / 2)


class TextReader(Protocol):
    def read(self, image: Image) -> list[TextBox]:
        """Every line of text in `image`, boxes in proportions of `image`."""
        ...


def normalize(text: str) -> str:
    """Upper-case Latin words separated by single spaces; punctuation and look-alikes folded."""
    return _NON_WORD.sub(" ", text.upper().translate(_HOMOGLYPHS)).strip()


def matches(line: str, phrase: str) -> bool:
    """True when `line` contains `phrase` as whole words, allowing one misread per 8 letters."""
    words, wanted = normalize(line).split(), normalize(phrase).split()
    if not wanted:
        return False
    for start in range(len(words) - len(wanted) + 1):
        if words[start : start + len(wanted)] == wanted:
            return True
    squeezed, target = "".join(words), "".join(wanted)
    return _distance(squeezed, target) <= len(target) // 8


def find(boxes: Iterable[TextBox], phrase: str) -> TextBox | None:
    """The most confident box whose text matches `phrase`."""
    found = [box for box in boxes if matches(box.text, phrase)]
    return max(found, key=lambda box: box.confidence, default=None)


def _distance(a: str, b: str) -> int:
    """Levenshtein distance."""
    previous = list(range(len(b) + 1))
    for i, ca in enumerate(a, start=1):
        current = [i]
        for j, cb in enumerate(b, start=1):
            current.append(min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (ca != cb)))
        previous = current
    return previous[-1]
