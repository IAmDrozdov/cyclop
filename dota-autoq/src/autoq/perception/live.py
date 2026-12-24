"""Live frames: the Dota window captured with ScreenCaptureKit, at the display's pixel density."""

import threading
from collections.abc import Callable, Sequence
from typing import Any

import numpy as np
import objc
import Quartz
from ScreenCaptureKit import (
    SCContentFilter,
    SCScreenshotManager,
    SCShareableContent,
    SCStreamConfiguration,
)

from autoq import desktop
from autoq.perception.layout import Image
from autoq.perception.replay import Frame, FrameUnavailable, NoWindow

_TIMEOUT_S = 5.0
_BGRA_ALPHA = {
    Quartz.kCGImageAlphaPremultipliedFirst,
    Quartz.kCGImageAlphaFirst,
    Quartz.kCGImageAlphaNoneSkipFirst,
}


class LiveFrameSource:
    """Captures only the Dota window; a frame that cannot be taken now is FrameUnavailable."""

    def __init__(self) -> None:
        desktop.init_graphics()

    def next_frame(self) -> Frame:
        window = desktop.dota_window()
        if window is None:
            raise NoWindow("Dota has no window")
        if not window.visible:
            # ScreenCaptureKit cannot capture a window on another Space.
            raise FrameUnavailable("the Dota window is on another Space or minimised")
        return Frame(image=capture_window(window.number), ref=f"live:window-{window.number}")


def capture_window(number: int) -> Image:
    """One frame of the window with CoreGraphics number `number`, without the cursor."""
    with objc.autorelease_pool():
        listing = SCShareableContent.getShareableContentExcludingDesktopWindows_onScreenWindowsOnly_completionHandler_  # noqa: E501
        content = _wait(lambda done: listing(True, True, done), "list shareable windows")
        window = next((w for w in content.windows() if w.windowID() == number), None)
        if window is None:
            raise FrameUnavailable(f"window {number} is not shareable")
        frame = window.frame()
        displays = list(content.displays())
        display = displays[display_index(frame, [d.frame() for d in displays])]
        # A desktop-independent window filter shrinks the picture into a corner of the frame when
        # the window is not on the main display (macOS 27), so crop the display instead.
        content_filter = SCContentFilter.alloc().initWithDisplay_includingWindows_(
            display, [window]
        )
        scale = float(content_filter.pointPixelScale())
        config = SCStreamConfiguration.alloc().init()
        config.setSourceRect_(source_rect(frame, display.frame()))
        config.setWidth_(round(frame.size.width * scale))
        config.setHeight_(round(frame.size.height * scale))
        config.setShowsCursor_(False)
        capture = SCScreenshotManager.captureImageWithFilter_configuration_completionHandler_
        image = _wait(lambda done: capture(content_filter, config, done), "capture the Dota window")
        return _to_bgr(image)


def display_index(window: Any, displays: Sequence[Any]) -> int:
    """Which of `displays` holds the centre of `window`; all are rects in global points."""
    x = window.origin.x + window.size.width / 2
    y = window.origin.y + window.size.height / 2
    for index, display in enumerate(displays):
        left, top = display.origin.x, display.origin.y
        if left <= x < left + display.size.width and top <= y < top + display.size.height:
            return index
    raise FrameUnavailable("the Dota window is on no display")


def source_rect(window: Any, display: Any) -> Any:
    """`window` in the points of its `display`, which is what a display capture is cropped by."""
    return Quartz.CGRectMake(
        window.origin.x - display.origin.x,
        window.origin.y - display.origin.y,
        window.size.width,
        window.size.height,
    )


def _wait(start: Callable[[Callable[[Any, Any], None]], None], what: str) -> Any:
    """Wait for a ScreenCaptureKit completion handler; its failures are taken as transient."""
    finished = threading.Event()
    outcome: dict[str, Any] = {}

    def done(result: Any, error: Any) -> None:
        outcome["result"], outcome["error"] = result, error
        finished.set()

    start(done)
    if not finished.wait(_TIMEOUT_S):
        raise FrameUnavailable(f"timed out trying to {what}")
    if outcome["error"] is not None or outcome["result"] is None:
        raise FrameUnavailable(f"could not {what}: {outcome['error']}")
    return outcome["result"]


def _to_bgr(image: Any) -> Image:
    width, height = Quartz.CGImageGetWidth(image), Quartz.CGImageGetHeight(image)
    order = Quartz.CGImageGetBitmapInfo(image) & Quartz.kCGBitmapByteOrderMask
    if (
        Quartz.CGImageGetBitsPerPixel(image) != 32
        or order != Quartz.kCGBitmapByteOrder32Little
        or Quartz.CGImageGetAlphaInfo(image) not in _BGRA_ALPHA
    ):
        image = _redraw_bgra(image, width, height)
    row = Quartz.CGImageGetBytesPerRow(image)
    data = Quartz.CGDataProviderCopyData(Quartz.CGImageGetDataProvider(image))
    pixels = np.frombuffer(data, dtype=np.uint8)[: height * row].reshape(height, row)
    return np.ascontiguousarray(pixels[:, : width * 4].reshape(height, width, 4)[:, :, :3])


def _redraw_bgra(image: Any, width: int, height: int) -> Any:
    context = Quartz.CGBitmapContextCreate(
        None,
        width,
        height,
        8,
        width * 4,
        Quartz.CGColorSpaceCreateDeviceRGB(),
        Quartz.kCGImageAlphaPremultipliedFirst | Quartz.kCGBitmapByteOrder32Little,
    )
    Quartz.CGContextDrawImage(context, Quartz.CGRectMake(0, 0, width, height), image)
    return Quartz.CGBitmapContextCreateImage(context)
