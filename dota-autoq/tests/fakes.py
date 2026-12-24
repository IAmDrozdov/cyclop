"""Test doubles for the system boundaries: time and the screen."""

import asyncio
from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta

from autoq.desktop import ScreenPoint, WindowInfo
from autoq.heroes import catalogue, search_letters
from autoq.perception import Observation, ScreenState
from autoq.perception.draft import Draft, Phase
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
    draft: Draft | None = None


def drafting(phase: Phase = Phase.PICK, **shown: object) -> Seen:
    """A frame of the draft; `shown` are fields of `Draft`."""
    return Seen(ScreenState.IN_MATCH, draft=Draft(phase, **shown))  # type: ignore[arg-type]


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
            draft=shown.draft,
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

    def type_letters(self, text: str) -> None:
        self.actions.append(f"type({text})")

    def erase(self, count: int) -> None:
        self.actions.append(f"erase({count})")


LOCK_IN = Point(0.77, 0.765)
RANDOM = Point(0.871, 0.765)


class FakeDraft(FakeDesktop):
    """The hero grid of a draft, both seen and clicked: letters light portraits, a click on one
    selects its hero, LOCK IN and RANDOM give the owner a hero."""

    def __init__(self) -> None:
        super().__init__()
        self.our_turn = True
        self.banned: set[str] = set()
        self.taken: set[str] = set()
        self.hidden: set[str] = set()
        """Heroes the owner's custom grid leaves out."""
        self.offers_random = True
        self.random_gives = "axe"
        self.hears_letters = True
        self.lock_in_works = True
        self.typed = ""
        self.deaf_clicks = 0
        """How many clicks on a portrait select nothing."""
        self.owner_after: tuple[str, Callable[[], None]] | None = None
        """What the owner does right after our action that starts with this text."""
        self.shown: str | None = None
        self.picked: str | None = None
        self.frames = 0

    async def observe(self) -> Observation:
        self.frames += 1
        targets = {}
        if self.picked is None and self.our_turn:
            if self.shown is not None and self.shown not in self.banned | self.taken:
                targets["lock_in"] = LOCK_IN
            if self.offers_random:
                targets["random"] = RANDOM
        draft = Draft(
            Phase.PICK,
            our_turn=self.our_turn and self.picked is None,
            shown=self.shown,
            shown_banned=self.shown in self.banned,
            has_hero=self.picked is not None,
            picked=self.picked,
            found=tuple(at for at, _ in self._lit()),
            grid_level=80.0 if self.typed else 140.0,
        )
        frame = f"frame-{self.frames}"
        return Observation(ScreenState.IN_MATCH, 1.0, frame, targets=targets, draft=draft)

    def _lit(self) -> list[tuple[Point, str]]:
        """The portraits the typed letters found, in the catalogue's order."""
        lit = []
        for index, (key, hero) in enumerate(catalogue().items()):
            squeezed = "".join(char for char in hero.name.upper() if char.isalnum())
            if self.typed and self.typed in squeezed and key not in self.hidden:
                lit.append((Point(0.1 + 0.04 * (index % 13), 0.2 + 0.04 * (index // 13)), key))
        return lit

    def click(self, point: ScreenPoint) -> None:
        def under(at: Point) -> bool:
            there = WINDOW.to_screen(at)
            return abs(there.x - point.x) < 1 and abs(there.y - point.y) < 1

        if under(LOCK_IN):
            self.actions.append("LOCK IN")
            if self.lock_in_works and self.shown not in {None, *self.banned, *self.taken}:
                self.picked = self.shown
        elif under(RANDOM):
            self.actions.append("RANDOM")
            if self.offers_random:
                self.picked = self.random_gives
        elif self.deaf_clicks:
            self.deaf_clicks -= 1
            self.actions.append("click a portrait")
        else:
            self.shown = next(key for at, key in self._lit() if under(at))
            self.actions.append(f"select {self.shown}")

    def seconds_since_input(self) -> float:
        """Asked before every input of ours, so the owner acts between two of them."""
        if self.owner_after and self.actions and self.actions[-1].startswith(self.owner_after[0]):
            _, act = self.owner_after
            self.owner_after = None
            act()
        return super().seconds_since_input()

    def type_letters(self, text: str) -> None:
        super().type_letters(text)
        if self.hears_letters:
            self.typed += text

    def erase(self, count: int) -> None:
        super().erase(count)
        self.typed = self.typed[: max(0, len(self.typed) - count)]


def letters(key: str) -> str:
    """The action that types what finds this hero."""
    return f"type({search_letters(catalogue()[key])})"
