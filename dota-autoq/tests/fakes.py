"""Test doubles for the system boundaries: time and the screen."""

import asyncio
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta

from autoq.desktop import ScreenPoint, WindowInfo
from autoq.perception import Observation, ScreenState
from autoq.perception.layout import Point

T0 = datetime(2026, 12, 16, 12, 0, 0, tzinfo=UTC)


class FakeClock:
    """Clock whose sleep advances time instantly and yields to other tasks."""

    def __init__(self, start: datetime = T0) -> None:
        self._now = start

    def now(self) -> datetime:
        return self._now

    async def sleep(self, seconds: float) -> None:
        self._now += timedelta(seconds=seconds)
        await asyncio.sleep(0)


@dataclass(frozen=True)
class Seen:
    """A scripted frame that shows facts besides its screen state."""

    screen: ScreenState
    facts: frozenset[str] = frozenset()


def seen(screen: ScreenState, *facts: str) -> Seen:
    return Seen(screen, frozenset(facts))


class ScriptedPerception:
    """Serves scripted screen states as frames `frame-1`, `frame-2`, ...; holds the last.

    `targets` gives the click targets every frame of a screen state carries.
    """

    def __init__(
        self,
        screens: Sequence[ScreenState | Seen],
        clock: FakeClock | None = None,
        targets: Mapping[ScreenState, Mapping[str, Point]] | None = None,
        look_takes: float = 0.0,
    ) -> None:
        self._screens = list(screens)
        self._count = 0
        self._clock = clock
        self._targets = targets or {}
        self._look_takes = look_takes
        self.seen_at: list[datetime] = []

    @property
    def last_frame(self) -> str:
        return f"frame-{self._count}"

    async def observe(self) -> Observation:
        index = min(self._count, len(self._screens) - 1)
        self._count += 1
        if self._clock is not None:
            self.seen_at.append(self._clock.now())
            if self._look_takes:
                await self._clock.sleep(self._look_takes)
        item = self._screens[index]
        shown = item if isinstance(item, Seen) else Seen(item)
        return Observation(
            screen=shown.screen,
            confidence=1.0,
            frame=self.last_frame,
            targets=self._targets.get(shown.screen, {}),
            facts=shown.facts,
        )

    def extend(self, screens: Sequence[ScreenState | Seen]) -> None:
        """Script what the screen shows next, e.g. the effect of a click."""
        while len(self._screens) < self._count:
            self._screens.append(self._screens[-1])
        self._screens[self._count :] = list(screens)


class FailingPerception:
    """Perception whose every observation fails, like an unreadable frame."""

    async def observe(self) -> Observation:
        raise OSError("frame unreadable")


WINDOW = WindowInfo(number=7, x=0.0, y=33.0, width=1512.0, height=949.0, frontmost=True)


class FakeDesktop:
    """A Mac with a scripted Dota window; records launches, activations and clicks."""

    def __init__(self, window: WindowInfo | None = WINDOW, idle: float = 60.0) -> None:
        self.window = window
        self.idle = [idle]
        self.actions: list[str] = []
        self.clicks: list[ScreenPoint] = []
        self.on_click: list[Sequence[ScreenState | Seen]] = []
        self.perception: ScriptedPerception | None = None
        self.window_after_launch: WindowInfo | None = WINDOW
        self.deaf_presses = 0
        """How many presses of the Dock icon a loading Dota ignores."""
        self.no_dock_icon = 0
        """How many presses find no Dock icon yet."""

    def dota_window(self) -> WindowInfo | None:
        return self.window

    def launch_dota(self) -> None:
        self.actions.append("launch_dota")
        self.window = self.window_after_launch

    def bring_dota_to_front(self) -> None:
        self.actions.append("bring_dota_to_front")
        if self.no_dock_icon:
            self.no_dock_icon -= 1
            raise OSError("Dota has no Dock icon")
        if self.deaf_presses:
            self.deaf_presses -= 1
            return
        if self.window is not None:
            self.window = WindowInfo(**{**self.window.__dict__, "frontmost": True})

    def seconds_since_input(self) -> float:
        return self.idle.pop(0) if len(self.idle) > 1 else self.idle[0]

    def move(self, point: ScreenPoint) -> None:
        self.actions.append(f"move({point.x:.0f},{point.y:.0f})")

    def click(self, point: ScreenPoint) -> None:
        self.clicks.append(point)
        self.actions.append(f"click({point.x:.0f},{point.y:.0f})")
        if self.on_click and self.perception is not None:
            self.perception.extend(self.on_click.pop(0))
