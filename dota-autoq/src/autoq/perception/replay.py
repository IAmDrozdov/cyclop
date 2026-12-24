"""Frame perception over a frame source: replay of saved frames, or the live Dota window."""

import asyncio
import time
import tomllib
from collections.abc import Mapping
from dataclasses import dataclass
from datetime import UTC, datetime
from pathlib import Path
from typing import TYPE_CHECKING, Protocol

import cv2
import numpy as np

from autoq.perception import NO_FRAME, NO_WINDOW, Observation, ScreenState, dota, synthetic
from autoq.perception.classifier import Classifier, Detector, Image
from autoq.perception.draft import Draft
from autoq.perception.layout import Point
from autoq.perception.text import TextReader

if TYPE_CHECKING:
    from autoq.perception.recorder import FrameRecorder

PROFILES: dict[str, tuple[Detector, ...]] = {
    synthetic.PROFILE: synthetic.DETECTORS,
    dota.PROFILE: dota.DETECTORS,
}
"""Detectors per display profile."""
_TEXT_PROFILES = {dota.PROFILE}


class FrameSourceError(Exception):
    """A frame source that cannot be opened or read."""


class FrameUnavailable(FrameSourceError):
    """No frame right now, e.g. the window is behind another one; the next look may succeed."""


class NoWindow(FrameUnavailable):
    """Dota has no window."""


@dataclass(frozen=True)
class Frame:
    image: Image
    ref: str


class FrameSource(Protocol):
    def next_frame(self) -> Frame: ...


class ReplayFrameSource:
    """Serves `*.png` frames in name order, then keeps serving the last one."""

    def __init__(self, directory: Path) -> None:
        if not directory.is_dir():
            raise FrameSourceError(f"replay source {directory} is not a directory")
        self._paths = sorted(directory.glob("*.png"))
        if not self._paths:
            raise FrameSourceError(f"replay source {directory} has no .png frames")
        self._index = 0

    def next_frame(self) -> Frame:
        path = self._paths[min(self._index, len(self._paths) - 1)]
        self._index += 1
        image = cv2.imread(str(path), cv2.IMREAD_COLOR)
        if image is None:
            raise FrameSourceError(f"cannot read frame {path}")
        return Frame(image=np.asarray(image, dtype=np.uint8), ref=str(path))


class FramePerception:
    """Classifies each frame off the event loop; a recorder, if given, saves it meanwhile."""

    def __init__(
        self,
        source: FrameSource,
        classifier: Classifier,
        recorder: FrameRecorder | None = None,
    ) -> None:
        self._source = source
        self._classifier = classifier
        self._recorder = recorder
        self._saved: tuple[Draft, Mapping[str, Point], str] | None = None
        """The last draft written to a file, and that file."""

    async def observe(self) -> Observation:
        return await asyncio.to_thread(self._observe)

    def _observe(self) -> Observation:
        captured_at = datetime.now(UTC)
        started = time.perf_counter()
        try:
            frame = self._source.next_frame()
        except FrameUnavailable as exc:
            if self._recorder is not None:
                self._recorder.skip(captured_at, str(exc))
            return Observation(
                screen=ScreenState.UNKNOWN,
                confidence=0.0,
                frame=f"none: {exc}",
                facts=frozenset({NO_FRAME, NO_WINDOW} if isinstance(exc, NoWindow) else {NO_FRAME}),
            )
        captured = time.perf_counter()
        seen = self._classifier.classify(frame.image)
        classified = time.perf_counter()
        ref = frame.ref
        if self._recorder is not None:
            # A draft is looked at every second or faster: only a change is worth a file.
            if self._saved is not None and self._saved[:2] == (seen.draft, seen.targets):
                ref = self._saved[2]
            else:
                capture_ms = (captured - started) * 1000
                classify_ms = (classified - captured) * 1000
                ref = str(
                    self._recorder.save(frame.image, seen, captured_at, capture_ms, classify_ms)
                )
            self._saved = (seen.draft, seen.targets, ref) if seen.draft is not None else None
        return Observation(
            screen=seen.screen,
            confidence=seen.confidence,
            frame=ref,
            targets=seen.targets,
            facts=seen.facts,
            draft=seen.draft,
        )


def classifier_for(profile: str, reader: TextReader | None = None) -> Classifier:
    """The profile's classifier; an OCR profile gets Apple Vision unless `reader` is given."""
    if profile not in PROFILES:
        raise FrameSourceError(f"no detectors for display profile {profile!r}")
    if reader is None and profile in _TEXT_PROFILES:
        from autoq.perception.vision import VisionTextReader

        reader = VisionTextReader()
    return Classifier(PROFILES[profile], reader)


def open_replay(directory: Path, default_profile: str) -> FramePerception:
    """Replay a directory; its optional `replay.toml` names the display profile."""
    source = ReplayFrameSource(directory)
    profile = default_profile
    manifest = directory / "replay.toml"
    if manifest.is_file():
        profile = str(tomllib.loads(manifest.read_text()).get("display_profile", default_profile))
    return FramePerception(source, classifier_for(profile))
