"""On-device OCR with Apple Vision, pinned to English (docs/research/dota-screens.md)."""

import threading
from typing import Any

import cv2
import numpy as np
import objc
import Quartz
import Vision
from Foundation import NSData

from autoq.perception.layout import Image
from autoq.perception.text import TextBox


class VisionTextReader:
    """Reads lines of English text; the first call loads Vision's model and can take seconds."""

    def __init__(self) -> None:
        self._lock = threading.Lock()

    def read(self, image: Image) -> list[TextBox]:
        height, width = image.shape[:2]
        if width < 2 or height < 2:
            return []
        with self._lock, objc.autorelease_pool():
            request = Vision.VNRecognizeTextRequest.alloc().init()
            request.setRecognitionLevel_(Vision.VNRequestTextRecognitionLevelAccurate)
            request.setRecognitionLanguages_(["en-US"])
            request.setAutomaticallyDetectsLanguage_(False)
            request.setUsesLanguageCorrection_(False)
            handler = Vision.VNImageRequestHandler.alloc().initWithCGImage_options_(
                _cg_image(image), None
            )
            ok, error = handler.performRequests_error_([request], None)
            if not ok:
                raise OSError(f"Vision text recognition failed: {error}")
            return [_box(observation) for observation in request.results() or []]

    def warm_up(self) -> None:
        """Load the model now, so the first real frame is read at full speed."""
        image = np.zeros((64, 220, 3), dtype=np.uint8)
        cv2.putText(image, "PLAY DOTA", (8, 40), cv2.FONT_HERSHEY_SIMPLEX, 1, (255, 255, 255), 2)
        self.read(image)


def _box(observation: Any) -> TextBox:
    """The line's box, trimmed to its letters: Vision reads checkboxes and bullets as "•"."""
    candidate = observation.topCandidates_(1)[0]
    text = str(candidate.string())
    box = observation.boundingBox()  # normalised, bottom-left origin
    letters = [i for i, char in enumerate(text) if char.isalnum()]
    if letters and (letters[0] > 0 or letters[-1] < len(text) - 1):
        span = (letters[0], letters[-1] - letters[0] + 1)
        trimmed, _ = candidate.boundingBoxForRange_error_(span, None)
        if trimmed is not None:
            box = trimmed.boundingBox()
            text = text[letters[0] : letters[-1] + 1]
    x, y = float(box.origin.x), float(box.origin.y)
    w, h = float(box.size.width), float(box.size.height)
    return TextBox(
        text=text, confidence=float(candidate.confidence()), x=x, y=1.0 - y - h, w=w, h=h
    )


def _cg_image(image: Image) -> Any:
    height, width = image.shape[:2]
    rgba = cv2.cvtColor(image, cv2.COLOR_BGR2RGBA)
    data = NSData.dataWithBytes_length_(rgba.tobytes(), rgba.nbytes)
    provider = Quartz.CGDataProviderCreateWithCFData(data)
    return Quartz.CGImageCreate(
        width,
        height,
        8,
        32,
        width * 4,
        Quartz.CGColorSpaceCreateDeviceRGB(),
        Quartz.kCGImageAlphaNoneSkipLast,
        provider,
        None,
        False,
        Quartz.kCGRenderingIntentDefault,
    )
