"""Frame recorder: every live frame saved as a replayable, labelled fixture candidate."""

import logging
import threading
from collections.abc import Callable
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
from pathlib import Path

import cv2

from autoq.perception.classifier import Classification
from autoq.perception.layout import Image

log = logging.getLogger(__name__)

INDEX = "frames.tsv"
_COLUMNS = ("file", "captured_at", "screen", "confidence", "capture_ms", "classify_ms", "texts")
_BACKLOG = 16
"""Frames waiting to be written (about 11 MB each at 2560x1440); past it, `save` waits."""


class FrameRecorder:
    """Writes `NNNN_<screen>.png` plus a `frames.tsv` index and a `replay.toml` manifest.

    Files are written in the background, so evidence never delays a decision.
    """

    def __init__(self, directory: Path, profile: str) -> None:
        directory.mkdir(parents=True, exist_ok=True)
        self.directory = directory
        (directory / "replay.toml").write_text(f'display_profile = "{profile}"\n')
        (directory / INDEX).write_text("\t".join(_COLUMNS) + "\n")
        self._count = 0
        self._count_lock = threading.Lock()
        self._writer = ThreadPoolExecutor(max_workers=1, thread_name_prefix="frame-recorder")
        self._slots = threading.BoundedSemaphore(_BACKLOG)

    def save(
        self,
        image: Image,
        seen: Classification,
        captured_at: datetime,
        capture_ms: float,
        classify_ms: float,
    ) -> Path:
        """Queue the frame for writing; returns the path it will have."""
        with self._count_lock:
            self._count += 1
            number = self._count
        path = self.directory / f"{number:04d}_{seen.screen.value}.png"
        texts = " | ".join(
            box.text.replace("\t", " ").replace("\n", " ")
            for boxes in seen.texts.values()
            for box in boxes
        )
        row = (
            path.name,
            captured_at.astimezone().isoformat(timespec="milliseconds"),
            seen.screen.value,
            f"{seen.confidence:.2f}",
            f"{capture_ms:.0f}",
            f"{classify_ms:.0f}",
            texts,
        )

        def write() -> None:
            if not cv2.imwrite(str(path), image, [cv2.IMWRITE_PNG_COMPRESSION, 1]):
                raise OSError(f"could not write {path}")
            self._append(row)

        self._submit(write)
        return path

    def skip(self, at: datetime, reason: str) -> None:
        """Log a look that produced no frame."""
        when = at.astimezone().isoformat(timespec="milliseconds")
        self._submit(lambda: self._append(("-", when, "none", "0", "0", "0", reason)))

    def flush(self) -> None:
        """Wait until everything queued so far is written."""
        self._writer.submit(lambda: None).result()

    def _submit(self, write: Callable[[], None]) -> None:
        def run() -> None:
            try:
                write()
            except Exception:
                log.exception("frame evidence lost")
            finally:
                self._slots.release()

        self._slots.acquire()
        self._writer.submit(run)

    def _append(self, row: tuple[str, ...]) -> None:
        with (self.directory / INDEX).open("a") as index:
            index.write("\t".join(row) + "\n")
