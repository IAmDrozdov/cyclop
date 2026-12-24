"""Hero catalogue: Valve's key and English name of every hero, from `../Scripts/heroes.py`."""

import json
import re
from dataclasses import dataclass
from functools import cache
from importlib.resources import files

from autoq.perception.text import distance, normalize

HAS_BEEN_BANNED = re.compile(r"^(.+?) HAS BEEN BANNED")
CHOSEN_BY_BOTH = re.compile(r"^(.+?) WAS CHOSEN BY BOTH")


class UnknownHero(ValueError):
    def __init__(self, text: str) -> None:
        super().__init__(f"unknown hero {text!r}")


@dataclass(frozen=True)
class Hero:
    key: str
    """Valve's internal name, e.g. `antimage`; what sessions, the API and Cyclop store."""
    name: str
    """The name the English client shows."""


@cache
def catalogue() -> dict[str, Hero]:
    listed = json.loads(files("autoq").joinpath("heroes.json").read_text(encoding="utf-8"))
    return {hero["key"]: Hero(hero["key"], hero["name"]) for hero in listed}


@cache
def _by_name() -> dict[str, Hero]:
    return {_squeeze(hero.name): hero for hero in catalogue().values()}


def find_hero(text: str) -> Hero:
    """The hero with this key or English name; spelling must match, case and spaces need not."""
    hero = catalogue().get(text.strip().lower()) or _by_name().get(_squeeze(text))
    if hero is None:
        raise UnknownHero(text)
    return hero


def read_hero(text: str) -> Hero | None:
    """The hero whose name OCR read as `text`, allowing one misread per 5 letters."""
    line = _squeeze(text)
    exact = _by_name().get(line)
    if exact is not None or not line:
        return exact
    near = sorted((distance(line, name), name) for name in _by_name())
    (best, name), (second, _) = near[0], near[1]
    return _by_name()[name] if best <= len(name) // 5 and best < second else None


def read_gone(text: str) -> Hero | None:
    """The hero a chat line reports as banned, or as picked by both teams, which bans it too."""
    line = normalize(text)
    told = HAS_BEEN_BANNED.match(line) or CHOSEN_BY_BOTH.match(line)
    return read_hero(told.group(1)) if told else None


@cache
def search_letters(hero: Hero) -> str:
    """What to type into the draft's hero grid: the word of the name that fits the fewest heroes.

    Letters only: how the grid's search takes a space or an apostrophe is not known.
    """
    words = normalize(hero.name).split()
    names = [_squeeze(other.name) for other in catalogue().values()]
    return min(
        (word for word in words if len(word) > 1),
        key=lambda word: (sum(word in name for name in names), -len(word)),
    )


def finds(letters: str, hero: Hero) -> bool:
    """Whether these letters, typed into the grid, find this hero."""
    return letters in _squeeze(hero.name)


def _squeeze(text: str) -> str:
    return normalize(text).replace(" ", "")
