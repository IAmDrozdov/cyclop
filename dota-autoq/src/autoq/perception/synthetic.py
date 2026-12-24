"""The `synthetic` display profile: generated frames and their detectors, for tests without Dota."""

import sys
from collections.abc import Sequence
from dataclasses import dataclass, replace
from pathlib import Path

import cv2
import numpy as np

from autoq.perception import ScreenState
from autoq.perception.classifier import Detection, Detector, Image, Look, PixelProbe, Region
from autoq.perception.draft import Draft, Phase

PROFILE = "synthetic"
MARKER = Region(0.05, 0.05, 0.20, 0.10)
BACKGROUND = (24, 24, 24)
COLORS: dict[ScreenState, tuple[int, int, int]] = {
    ScreenState.MAIN_MENU: (60, 170, 60),
    ScreenState.PLAY_PANEL: (60, 60, 170),
    ScreenState.QUEUE_SEARCHING: (200, 130, 40),
    ScreenState.MATCH_FOUND: (40, 200, 200),
    ScreenState.WAITING_FOR_PLAYERS: (170, 60, 170),
    ScreenState.IN_MATCH: (100, 100, 100),
}


@dataclass(frozen=True)
class _Probe(PixelProbe):
    """In a match, the draft is open: everyone has loaded."""

    def detect(self, look: Look) -> Detection | None:
        seen = super().detect(look)
        if seen is None or self.screen is not ScreenState.IN_MATCH:
            return seen
        return replace(seen, draft=Draft(Phase.PICK))


DETECTORS: tuple[Detector, ...] = tuple(
    _Probe(screen, MARKER, color) for screen, color in COLORS.items()
)

TURBO_QUEUE_FLOW = (ScreenState.MAIN_MENU,) * 3 + (ScreenState.QUEUE_SEARCHING,) * 3


def render(screen: ScreenState, width: int = 320, height: int = 180) -> Image:
    """A frame showing `screen`; UNKNOWN has no marker."""
    image = np.full((height, width, 3), BACKGROUND, dtype=np.uint8)
    if screen in COLORS:
        MARKER.crop(image)[...] = COLORS[screen]
    return image


def write_frames(
    directory: Path, screens: Sequence[ScreenState], width: int = 320, height: int = 180
) -> list[Path]:
    """Write a replay directory: `NNNN_<label>.png` frames plus a `replay.toml` manifest."""
    directory.mkdir(parents=True, exist_ok=True)
    (directory / "replay.toml").write_text(f'display_profile = "{PROFILE}"\n')
    paths = []
    for index, screen in enumerate(screens, start=1):
        path = directory / f"{index:04d}_{screen.value}.png"
        if not cv2.imwrite(str(path), render(screen, width, height)):
            raise OSError(f"could not write {path}")
        paths.append(path)
    return paths


if __name__ == "__main__":  # regenerates fixtures/synthetic/turbo_queue
    write_frames(Path(sys.argv[1]), TURBO_QUEUE_FLOW)
