"""Live-frame plumbing without Dota: recorded frames replay as fixtures; screen geometry."""

import asyncio
import threading
from datetime import UTC, datetime
from pathlib import Path
from typing import cast

import cv2
import numpy as np
import pytest

from autoq import desktop
from autoq.desktop import ScreenPoint, WindowInfo
from autoq.perception import NO_FRAME, ScreenState
from autoq.perception import live as live_module
from autoq.perception.classifier import Classification, Classifier
from autoq.perception.draft import Draft, Phase
from autoq.perception.layout import Point
from autoq.perception.recorder import INDEX, FrameRecorder
from autoq.perception.replay import (
    Frame,
    FramePerception,
    FrameUnavailable,
    classifier_for,
    open_replay,
)
from autoq.perception.synthetic import render


class Frames:
    def __init__(self, *items: ScreenState | str) -> None:
        self._items = list(items)

    def next_frame(self) -> Frame:
        item = self._items.pop(0)
        if not isinstance(item, ScreenState):
            raise FrameUnavailable(item)
        return Frame(image=render(item), ref="live")


async def test_recorded_frames_are_labelled_indexed_and_replay_as_the_same_states(
    tmp_path: Path,
) -> None:
    recorder = FrameRecorder(tmp_path, "synthetic")
    hidden = "the Dota window is not in front"
    source = Frames(ScreenState.MAIN_MENU, hidden, ScreenState.MATCH_FOUND)
    perception = FramePerception(source, classifier_for("synthetic"), recorder)

    seen = [await perception.observe() for _ in range(3)]
    recorder.flush()

    assert [s.screen for s in seen] == ["main_menu", "unknown", "match_found"]
    assert [Path(s.frame).name for s in (seen[0], seen[2])] == [
        "0001_main_menu.png",
        "0002_match_found.png",
    ]
    assert seen[1].frame == "none: the Dota window is not in front"
    assert [NO_FRAME in s.facts for s in seen] == [False, True, False]
    rows = (tmp_path / INDEX).read_text().splitlines()
    assert [row.split("\t")[2] for row in rows] == ["screen", "main_menu", "none", "match_found"]
    replayed = open_replay(tmp_path, default_profile="macbook_builtin_2x")
    assert [(await replayed.observe()).screen for _ in range(2)] == ["main_menu", "match_found"]


async def test_a_draft_that_stands_still_is_saved_once(tmp_path: Path) -> None:
    waiting, ours = Draft(Phase.PICK), Draft(Phase.PICK, our_turn=True)
    drafts = [waiting, waiting, ours, None, ours]

    class Script:
        def classify(self, _: object) -> Classification:
            return Classification(ScreenState.IN_MATCH, 0.9, {}, {}, draft=drafts.pop(0))

    recorder = FrameRecorder(tmp_path, "synthetic")
    source = Frames(*[ScreenState.IN_MATCH] * 5)
    perception = FramePerception(source, cast(Classifier, Script()), recorder)

    seen = [await perception.observe() for _ in range(5)]
    recorder.flush()

    files = [Path(s.frame).name[:4] for s in seen]
    assert files == ["0001", "0001", "0002", "0003", "0004"]
    assert len(list(tmp_path.glob("*.png"))) == 4


def test_the_recorder_writes_the_classified_state_into_the_file_name(tmp_path: Path) -> None:
    recorder = FrameRecorder(tmp_path, "synthetic")
    seen = Classification(ScreenState.QUEUE_SEARCHING, 0.9, {}, {})

    path = recorder.save(np.zeros((4, 4, 3), np.uint8), seen, datetime.now(UTC), 50, 120)
    recorder.flush()

    assert path.name == "0001_queue_searching.png" and path.is_file()


async def test_a_slow_disk_does_not_delay_the_look(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    disk_ready = threading.Event()

    def slow_write(*_: object) -> bool:
        return disk_ready.wait(10)

    monkeypatch.setattr(cv2, "imwrite", slow_write)
    recorder = FrameRecorder(tmp_path, "synthetic")
    source = Frames(ScreenState.QUEUE_SEARCHING, ScreenState.MATCH_FOUND)
    perception = FramePerception(source, classifier_for("synthetic"), recorder)

    seen = [await asyncio.wait_for(perception.observe(), timeout=5) for _ in range(2)]

    assert [s.screen for s in seen] == ["queue_searching", "match_found"]
    disk_ready.set()
    recorder.flush()
    assert len((tmp_path / INDEX).read_text().splitlines()) == 3


def test_a_frame_that_cannot_be_written_is_logged(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, caplog: pytest.LogCaptureFixture
) -> None:
    monkeypatch.setattr(cv2, "imwrite", lambda *_: False)
    recorder = FrameRecorder(tmp_path, "synthetic")
    seen = Classification(ScreenState.QUEUE_SEARCHING, 0.9, {}, {})

    recorder.save(np.zeros((4, 4, 3), np.uint8), seen, datetime.now(UTC), 50, 120)
    recorder.flush()

    assert "frame evidence lost" in caplog.text


def test_dota_is_captured_while_the_owner_uses_another_display(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    beside = WindowInfo(7, 0, 0, 2560, 1440, frontmost=False, visible=True)
    image = render(ScreenState.QUEUE_SEARCHING)
    monkeypatch.setattr(desktop, "dota_window", lambda: beside)
    monkeypatch.setattr(live_module, "capture_window", lambda number: image)

    assert live_module.LiveFrameSource().next_frame().image is image


async def test_a_closed_dota_is_told_apart_from_a_hidden_one(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(desktop, "dota_window", lambda: None)
    perception = FramePerception(live_module.LiveFrameSource(), classifier_for("synthetic"))

    assert (await perception.observe()).facts == {"no_frame", "no_window"}


def test_dota_on_another_space_is_an_unavailable_frame(monkeypatch: pytest.MonkeyPatch) -> None:
    hidden = WindowInfo(7, 0, 0, 2560, 1440, frontmost=False, visible=False)
    monkeypatch.setattr(desktop, "dota_window", lambda: hidden)

    with pytest.raises(FrameUnavailable, match="another Space"):
        live_module.LiveFrameSource().next_frame()


@pytest.mark.parametrize("scale", [1, 2])
def test_a_frame_pixel_lands_on_the_same_screen_point_at_scale_1_and_2(scale: int) -> None:
    window = WindowInfo(number=1, x=0, y=33, width=1512, height=949, frontmost=True)
    frame_w, frame_h = 1512 * scale, 949 * scale
    pixel = (756 * scale, 450 * scale)  # the same spot of the window at either density

    point = window.to_screen(Point(pixel[0] / frame_w, pixel[1] / frame_h))

    assert point == ScreenPoint(756, 483)
    assert window.contains(point) and not window.contains(ScreenPoint(756, 20))
