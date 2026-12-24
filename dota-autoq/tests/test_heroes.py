"""The hero catalogue: names as the owner, the screen and the chat write them."""

from pathlib import Path

import pytest

from autoq.heroes import UnknownHero, catalogue, find_hero, read_gone, read_hero, search_letters

PORTRAITS = Path(__file__).parents[2] / "Resources" / "Heroes"


def test_every_hero_has_a_portrait_in_cyclop_and_no_portrait_is_left_over() -> None:
    assert {path.stem for path in PORTRAITS.glob("*.jpg")} == set(catalogue())


@pytest.mark.parametrize("text", ["furion", "Nature's Prophet", "natures prophet", " FURION "])
def test_a_hero_is_found_by_key_or_name(text: str) -> None:
    assert find_hero(text).key == "furion"


def test_a_misspelt_hero_is_refused() -> None:
    with pytest.raises(UnknownHero, match="unknown hero 'pugde'"):
        find_hero("pugde")


@pytest.mark.parametrize(
    ("text", "key"),
    [
        ("MONKEY KING", "monkey_king"),
        ("NATURE'S PROPHET", "furion"),
        ("Eider I itan", "elder_titan"),
        ("LION", "lion"),
        ("LINA", "lina"),
        ("CHOOSE YOUR HERO", None),
        ("LI", None),
        ("", None),
    ],
)
def test_a_name_on_the_screen_is_read_with_ocr_slips_but_never_guessed(
    text: str, key: str | None
) -> None:
    hero = read_hero(text)

    assert (hero and hero.key) == key


@pytest.mark.parametrize(
    ("line", "key"),
    [
        ("Queen of Pain has been Banned.", "queenofpain"),
        ("Mirana was chosen by both teams!", "mirana"),
        ("sato suggests picking Pudge", None),
        ("Axe", None),
    ],
)
def test_the_chat_tells_which_heroes_are_gone(line: str, key: str | None) -> None:
    hero = read_gone(line)

    assert (hero and hero.key) == key


def test_the_typed_word_finds_every_hero_among_a_few_portraits() -> None:
    names = ["".join(c for c in hero.name.upper() if c.isalnum()) for hero in catalogue().values()]
    for hero in catalogue().values():
        letters = search_letters(hero)
        assert letters.isascii() and letters.isalpha()
        assert 1 <= sum(letters in name for name in names) <= 4, hero.name
    assert search_letters(find_hero("Shadow Fiend")) == "FIEND"
    assert search_letters(find_hero("Anti-Mage")) == "ANTI"
