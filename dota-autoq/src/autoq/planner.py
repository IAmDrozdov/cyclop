"""Draft planner: which hero to try next. Pure logic; the orchestrator acts on it."""

import random
from collections import Counter
from collections.abc import Callable, Sequence

from autoq.heroes import Hero, catalogue

Choose = Callable[[Sequence[Hero]], Hero]

STUMBLES = 2
"""Tries at one hero that went wrong without telling whether he is free; then the next one."""


class HeroPlan:
    """The session's hero list, less what the draft has taken away."""

    def __init__(self, wanted: Sequence[str], choose: Choose = random.choice) -> None:
        self._wanted = tuple(wanted)
        self._choose = choose
        self.gone: set[str] = set()
        """Keys the chat reports as banned, or as chosen by both teams."""
        self._refused: set[str] = set()
        self._stumbles: Counter[str] = Counter()

    def next(self) -> Hero | None:
        """The first wanted hero still free; None once the list is exhausted."""
        return next((catalogue()[key] for key in self._wanted if self._free(key)), None)

    def any_hero(self) -> Hero:
        """A random free hero, for when Dota does not offer its own Random."""
        return self._choose([hero for key, hero in catalogue().items() if self._free(key)])

    def refused(self, hero: Hero) -> None:
        """Dota showed that it does not give this hero, or its grid does not have him."""
        self._refused.add(hero.key)

    def stumbled(self, hero: Hero) -> None:
        self._stumbles[hero.key] += 1

    def new_turn(self) -> None:
        self._stumbles.clear()

    def _free(self, key: str) -> bool:
        taken = key in self.gone or key in self._refused
        return not taken and self._stumbles[key] < STUMBLES
