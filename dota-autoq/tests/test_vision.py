"""Apple Vision OCR on rendered frames, and the macbook profile's detectors over it."""

import cv2
import numpy as np
import pytest

from autoq.perception import ScreenState
from autoq.perception.classifier import Classifier, Look
from autoq.perception.dota import DETECTORS
from autoq.perception.layout import Image, Region
from autoq.perception.vision import VisionTextReader

READER = VisionTextReader()
WIDTH, HEIGHT = 1512, 982  # the owner's Dota window, in points


def frame(*texts: tuple[str, float, float]) -> Image:
    """A dark window with white text lines, each centred at (x, y) in window proportions."""
    image = np.full((HEIGHT, WIDTH, 3), 25, dtype=np.uint8)
    for text, x, y in texts:
        (w, h), _ = cv2.getTextSize(text, cv2.FONT_HERSHEY_DUPLEX, 0.9, 2)
        origin = (round(x * WIDTH - w / 2), round(y * HEIGHT + h / 2))
        cv2.putText(image, text, origin, cv2.FONT_HERSHEY_DUPLEX, 0.9, (235, 235, 235), 2)
    return image


def test_text_boxes_are_placed_in_proportions_of_the_whole_window() -> None:
    look = Look(frame(("PLAY DOTA", 0.89, 0.95)), READER)

    boxes = look.texts(Region(0.7, 0.85, 0.3, 0.15))

    assert [box.text for box in boxes] == ["PLAY DOTA"]
    assert (boxes[0].centre.x, boxes[0].centre.y) == pytest.approx((0.89, 0.95), abs=0.01)


@pytest.mark.parametrize(
    ("texts", "screen"),
    [
        ([("PLAY DOTA", 0.89, 0.95)], ScreenState.MAIN_MENU),
        ([("FINDING MATCH", 0.87, 0.95)], ScreenState.QUEUE_SEARCHING),
        ([("CONFIRMING MATCH", 0.86, 0.95)], ScreenState.QUEUE_SEARCHING),
        (
            [("YOUR GAME IS READY", 0.5, 0.36), ("ACCEPT", 0.5, 0.474), ("PLAY DOTA", 0.89, 0.95)],
            ScreenState.MATCH_FOUND,
        ),
        ([("HEROES", 0.2, 0.02)], ScreenState.UNKNOWN),
    ],
)
def test_the_macbook_profile_reads_each_state_off_its_text(
    texts: list[tuple[str, float, float]], screen: ScreenState
) -> None:
    assert Classifier(DETECTORS, READER).classify(frame(*texts)).screen is screen


def test_match_found_locates_accept_and_never_the_decline_link() -> None:
    image = frame(
        ("YOUR GAME IS READY", 0.5, 0.36),
        ("ACCEPT", 0.5, 0.474),
        ("Decline Match", 0.64, 0.562),
    )

    seen = Classifier(DETECTORS, READER).classify(image)

    accept = seen.targets["accept"]
    assert (accept.x, accept.y) == pytest.approx((0.5, 0.474), abs=0.01)
    assert set(seen.targets) == {"accept"}


def test_an_unread_accept_whose_spot_is_a_decline_control_gets_no_target() -> None:
    image = frame(("YOUR GAME IS READY", 0.5, 0.25), ("QUEUE AGAIN", 0.5, 0.363))

    seen = Classifier(DETECTORS, READER).classify(image)

    assert seen.screen is ScreenState.MATCH_FOUND
    assert seen.targets == {}
    assert "accept_on_decline" in seen.facts


def queue_frame(status: str) -> Image:
    """The queue corner: a status line with the red cancel square to its right."""
    image = frame((status, 0.86, 0.95))
    cv2.rectangle(image, (1450, 918), (1480, 948), (40, 50, 160), -1)
    return image


def test_finding_match_offers_the_red_cancel() -> None:
    seen = Classifier(DETECTORS, READER).classify(queue_frame("FINDING MATCH"))

    assert seen.screen is ScreenState.QUEUE_SEARCHING
    assert "cancel" in seen.targets


def test_confirming_match_offers_no_cancel_because_the_match_has_formed() -> None:
    seen = Classifier(DETECTORS, READER).classify(queue_frame("CONFIRMING MATCH"))

    assert seen.screen is ScreenState.QUEUE_SEARCHING
    assert seen.targets == {} and "confirming_match" in seen.facts
