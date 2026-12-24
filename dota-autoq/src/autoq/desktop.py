"""The Mac side of a live session: permissions, the Dota window, launching Dota, synthetic input."""

import random
import subprocess
import time
from dataclasses import dataclass
from typing import Any

import AppKit
import ApplicationServices
import Quartz

from autoq.perception.layout import Point

DOTA_OWNERS = frozenset({"Dota 2", "dota2"})
"""Window owner names: the app's display name, or the process name."""
DOTA_STEAM_URL = "steam://rungameid/570"
MIN_WINDOW = (320, 200)
"""Smaller Dota windows (splash, launcher) are not the game window."""
_LETTER_KEYS = dict(
    zip(
        "abcdefghijklmnopqrstuvwxyz",
        (0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16,
         6),
        strict=True,
    )
)  # fmt: skip
"""Virtual key codes of the letters on a US keyboard."""
_BACKSPACE = 51


@dataclass(frozen=True)
class ScreenPoint:
    """A point in global display points, top-left origin of the main display."""

    x: float
    y: float


@dataclass(frozen=True)
class WindowInfo:
    """A Dota window: CoreGraphics window number and bounds in display points."""

    number: int
    x: float
    y: float
    width: float
    height: float
    frontmost: bool
    """True when it is on screen and no other app's normal window is above it, on any display."""
    visible: bool = True
    """On a Space a display shows now, so it can be captured even while another app is in front."""

    def to_screen(self, at: Point) -> ScreenPoint:
        return ScreenPoint(self.x + at.x * self.width, self.y + at.y * self.height)

    def contains(self, point: ScreenPoint) -> bool:
        return self.x <= point.x < self.x + self.width and self.y <= point.y < self.y + self.height


def init_graphics() -> None:
    """Connect to the window server; ScreenCaptureKit aborts in a process that has not."""
    Quartz.CGMainDisplayID()


def missing_permissions() -> list[str]:
    """Names of the macOS permissions a live session needs and this process lacks."""
    missing = []
    if not Quartz.CGPreflightScreenCaptureAccess():
        missing.append("Screen Recording")
    if not (ApplicationServices.AXIsProcessTrusted() and Quartz.CGPreflightPostEventAccess()):
        missing.append("Accessibility")
    return missing


def request_permissions() -> None:
    """Have macOS ask the owner for what is missing, which also lists this process in Settings."""
    if not Quartz.CGPreflightScreenCaptureAccess():
        Quartz.CGRequestScreenCaptureAccess()
    if not ApplicationServices.AXIsProcessTrusted():
        ApplicationServices.AXIsProcessTrustedWithOptions(
            {ApplicationServices.kAXTrustedCheckOptionPrompt: True}
        )


def dota_window() -> WindowInfo | None:
    """The largest Dota window, also when it sits on another Space (a full-screen Dota)."""
    best: Any = None
    for info in _windows(Quartz.kCGWindowListOptionAll):
        bounds = info["kCGWindowBounds"]
        width, height = float(bounds["Width"]), float(bounds["Height"])
        if (
            info.get("kCGWindowLayer") != 0
            or str(info.get("kCGWindowOwnerName", "")) not in DOTA_OWNERS
            or width < MIN_WINDOW[0]
            or height < MIN_WINDOW[1]
        ):
            continue
        if best is None or width * height > best["Width"] * best["Height"]:
            best = {**bounds, "number": int(info["kCGWindowNumber"])}
    if best is None:
        return None
    visible = _on_screen(best["number"])
    return WindowInfo(
        number=best["number"],
        x=float(best["X"]),
        y=float(best["Y"]),
        width=float(best["Width"]),
        height=float(best["Height"]),
        frontmost=visible and _front_owner() in DOTA_OWNERS,
        visible=visible,
    )


def _front_owner() -> str | None:
    """The app owning the topmost normal window on the visible Space."""
    for info in _windows(Quartz.kCGWindowListOptionOnScreenOnly):
        if info.get("kCGWindowLayer") == 0:
            return str(info.get("kCGWindowOwnerName", ""))
    return None


def _on_screen(number: int) -> bool:
    # Full-screen Dota puts a thin title strip of its own above the game window.
    return any(
        int(info["kCGWindowNumber"]) == number
        for info in _windows(Quartz.kCGWindowListOptionOnScreenOnly)
    )


def _windows(option: int) -> list[Any]:
    infos = Quartz.CGWindowListCopyWindowInfo(
        option | Quartz.kCGWindowListExcludeDesktopElements, Quartz.kCGNullWindowID
    )
    return list(infos or [])


def launch_dota() -> None:
    """Ask Steam to start Dota; Steam starts itself first if needed."""
    subprocess.run(["open", DOTA_STEAM_URL], check=True, timeout=30)


def bring_dota_to_front() -> None:
    """Press Dota's Dock icon through Accessibility.

    macOS refuses `open -b`, AppleScript `activate` and `AXFrontmost` from a background process
    while the owner uses another app; a Dock press counts as the owner's own and also switches to
    a full-screen Dota's Space.
    """
    dock = AppKit.NSRunningApplication.runningApplicationsWithBundleIdentifier_("com.apple.dock")
    if not dock:
        raise OSError("the Dock is not running")
    item = _dock_item(ApplicationServices.AXUIElementCreateApplication(dock[0].processIdentifier()))
    if item is None:
        raise OSError("Dota has no Dock icon")
    error = ApplicationServices.AXUIElementPerformAction(item, ApplicationServices.kAXPressAction)
    if error:
        raise OSError(f"pressing Dota's Dock icon failed (AX error {error})")


def _dock_item(dock: Any) -> Any:
    for group in _ax_children(dock):
        for item in _ax_children(group):
            _, title = ApplicationServices.AXUIElementCopyAttributeValue(
                item, ApplicationServices.kAXTitleAttribute, None
            )
            if title in DOTA_OWNERS:
                return item
    return None


def _ax_children(element: Any) -> list[Any]:
    _, children = ApplicationServices.AXUIElementCopyAttributeValue(
        element, ApplicationServices.kAXChildrenAttribute, None
    )
    return list(children or [])


def seconds_since_input() -> float:
    """Seconds since the last keyboard or mouse event, ours included."""
    return float(
        Quartz.CGEventSourceSecondsSinceLastEventType(
            Quartz.kCGEventSourceStateHIDSystemState, Quartz.kCGAnyInputEventType
        )
    )


def move(point: ScreenPoint) -> None:
    """Move the cursor to `point`; no button is pressed."""
    source = Quartz.CGEventSourceCreate(Quartz.kCGEventSourceStateHIDSystemState)
    _post(source, Quartz.kCGEventMouseMoved, (point.x, point.y))


def click(point: ScreenPoint) -> None:
    """Move to `point`, pause like a person, then press and release the left button."""
    source = Quartz.CGEventSourceCreate(Quartz.kCGEventSourceStateHIDSystemState)
    position = (point.x, point.y)
    _post(source, Quartz.kCGEventMouseMoved, position)
    time.sleep(random.uniform(0.08, 0.2))
    _post(source, Quartz.kCGEventLeftMouseDown, position)
    time.sleep(random.uniform(0.05, 0.09))
    _post(source, Quartz.kCGEventLeftMouseUp, position)


def type_letters(text: str) -> None:
    """Type Latin letters like a person, whichever keyboard layout is on."""
    source = Quartz.CGEventSourceCreate(Quartz.kCGEventSourceStateHIDSystemState)
    for letter in text.lower():
        _press(source, _LETTER_KEYS[letter], letter)


def erase(count: int) -> None:
    """Press Backspace `count` times."""
    source = Quartz.CGEventSourceCreate(Quartz.kCGEventSourceStateHIDSystemState)
    for _ in range(count):
        _press(source, _BACKSPACE)


def _press(source: Any, key: int, letter: str | None = None) -> None:
    for down in (True, False):
        event = Quartz.CGEventCreateKeyboardEvent(source, key, down)
        if letter is not None:
            Quartz.CGEventKeyboardSetUnicodeString(event, 1, letter)
        Quartz.CGEventSetFlags(event, 0)  # a modifier held down would make it a shortcut
        Quartz.CGEventPost(Quartz.kCGHIDEventTap, event)
        time.sleep(random.uniform(0.02, 0.05))


def _post(source: Any, kind: int, position: tuple[float, float]) -> None:
    event = Quartz.CGEventCreateMouseEvent(source, kind, position, Quartz.kCGMouseButtonLeft)
    if kind != Quartz.kCGEventMouseMoved:
        Quartz.CGEventSetIntegerValueField(event, Quartz.kCGMouseEventClickState, 1)
    Quartz.CGEventPost(Quartz.kCGHIDEventTap, event)


class MacDesktop:
    """The real Mac, for `LiveActuation`."""

    def dota_window(self) -> WindowInfo | None:
        return dota_window()

    def launch_dota(self) -> None:
        launch_dota()

    def bring_dota_to_front(self) -> None:
        bring_dota_to_front()

    def seconds_since_input(self) -> float:
        return seconds_since_input()

    def move(self, point: ScreenPoint) -> None:
        move(point)

    def click(self, point: ScreenPoint) -> None:
        click(point)

    def type_letters(self, text: str) -> None:
        type_letters(text)

    def erase(self, count: int) -> None:
        erase(count)
