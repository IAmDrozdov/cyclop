from pathlib import Path

import pytest

from autoq.perception import ScreenState
from autoq.perception.replay import FrameSourceError, open_replay
from autoq.perception.synthetic import write_frames

MENU = ScreenState.MAIN_MENU
QUEUE = ScreenState.QUEUE_SEARCHING
UNKNOWN = ScreenState.UNKNOWN

COMMITTED = Path(__file__).parent.parent / "fixtures" / "synthetic" / "turbo_queue"


async def observed(directory: Path, count: int) -> list[tuple[ScreenState, str]]:
    perception = open_replay(directory, default_profile="macbook_builtin_2x")
    result = []
    for _ in range(count):
        seen = await perception.observe()
        result.append((seen.screen, Path(seen.frame).name))
    return result


@pytest.mark.parametrize(("width", "height"), [(320, 180), (1440, 900)])
async def test_synthetic_frames_are_classified_as_the_screen_they_show(
    tmp_path: Path, width: int, height: int
) -> None:
    write_frames(tmp_path, [MENU, QUEUE, UNKNOWN], width=width, height=height)

    assert [screen for screen, _ in await observed(tmp_path, 3)] == [MENU, QUEUE, UNKNOWN]


async def test_replay_serves_frames_in_name_order_then_holds_the_last(tmp_path: Path) -> None:
    write_frames(tmp_path, [MENU, QUEUE])

    assert await observed(tmp_path, 3) == [
        (MENU, "0001_main_menu.png"),
        (QUEUE, "0002_queue_searching.png"),
        (QUEUE, "0002_queue_searching.png"),
    ]


async def test_committed_synthetic_fixtures_are_classified_as_their_labels() -> None:
    frames = sorted(COMMITTED.glob("*.png"))

    results = await observed(COMMITTED, len(frames))

    assert len(frames) >= 4
    assert [screen.value for screen, _ in results] == [
        Path(name).stem.split("_", 1)[1] for _, name in results
    ]


def test_replay_of_a_directory_without_frames_is_refused(tmp_path: Path) -> None:
    with pytest.raises(FrameSourceError, match="no .png frames"):
        open_replay(tmp_path, default_profile="synthetic")


def test_replay_of_a_missing_directory_is_refused(tmp_path: Path) -> None:
    with pytest.raises(FrameSourceError, match="not a directory"):
        open_replay(tmp_path / "missing", default_profile="synthetic")


async def test_replay_without_a_manifest_uses_the_default_profile(tmp_path: Path) -> None:
    write_frames(tmp_path, [MENU])
    (tmp_path / "replay.toml").unlink()

    seen = await open_replay(tmp_path, default_profile="synthetic").observe()

    assert seen.screen is MENU


def test_replay_with_an_unknown_profile_is_refused(tmp_path: Path) -> None:
    write_frames(tmp_path, [MENU])
    (tmp_path / "replay.toml").unlink()

    with pytest.raises(FrameSourceError, match="no detectors for display profile 'nope'"):
        open_replay(tmp_path, default_profile="nope")
