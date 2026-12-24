"""In-process fan-out of session transitions to stream subscribers."""

import asyncio

from autoq.session import Transition


class EventBus:
    def __init__(self) -> None:
        self._subscribers: set[asyncio.Queue[Transition]] = set()

    def subscribe(self) -> asyncio.Queue[Transition]:
        queue: asyncio.Queue[Transition] = asyncio.Queue()
        self._subscribers.add(queue)
        return queue

    def unsubscribe(self, queue: asyncio.Queue[Transition]) -> None:
        self._subscribers.discard(queue)

    def publish(self, transition: Transition) -> None:
        for queue in self._subscribers:
            queue.put_nowait(transition)
