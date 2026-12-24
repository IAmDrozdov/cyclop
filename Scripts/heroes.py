#!/usr/bin/env python3
"""Обновляет список героев Dota 2 и их портреты: запускать руками, когда Valve добавила героя.

Имена берутся с dota2.com, портреты с CDN Valve. Сами приложение и сервис в сеть за ними не
ходят: список лежит в dota-autoq/src/autoq/heroes.json (bundle.sh кладёт его и в бандл), портреты
в Resources/Heroes.
"""

import json
import re
import subprocess
import sys
import tempfile
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LIST = ROOT / "dota-autoq/src/autoq/heroes.json"
PORTRAITS = ROOT / "Resources/Heroes"
NAMES = "https://www.dota2.com/datafeed/herolist?language=english"
PORTRAIT = "https://cdn.cloudflare.steamstatic.com/apps/dota2/images/dota_react/heroes/{key}.png"
PREFIX = "npc_dota_hero_"


def fetch(url: str) -> bytes:
    with urllib.request.urlopen(url, timeout=30) as answer:
        return answer.read()


def heroes() -> list[dict[str, str]]:
    listed = json.loads(fetch(NAMES))["result"]["data"]["heroes"]
    found = [{"key": h["name"].removeprefix(PREFIX), "name": h["name_loc"]} for h in listed]
    for hero in found:
        # Ключ становится именем файла и частью адреса.
        if not re.fullmatch(r"[a-z_]+", hero["key"]) or not hero["name"].strip():
            sys.exit(f"непонятный герой в списке Valve: {hero}")
    return sorted(found, key=lambda hero: hero["name"])


def portrait(key: str, folder: Path) -> None:
    source = folder / f"{key}.png"
    source.write_bytes(fetch(PORTRAIT.format(key=key)))
    subprocess.run(
        ["sips", "-s", "format", "jpeg", "-s", "formatOptions", "80", source, "--out", PORTRAITS / f"{key}.jpg"],
        check=True,
        stdout=subprocess.DEVNULL,
    )


def main() -> None:
    found = heroes()
    if len(found) < 100:
        sys.exit(f"в списке Valve всего {len(found)} героев, это не похоже на правду")
    PORTRAITS.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as folder, ThreadPoolExecutor(max_workers=6) as pool:
        list(pool.map(lambda hero: portrait(hero["key"], Path(folder)), found))
    lines = ",\n".join("  " + json.dumps(hero, ensure_ascii=False) for hero in found)
    LIST.write_text(f"[\n{lines}\n]\n", encoding="utf-8")
    print(f"героев: {len(found)}")


if __name__ == "__main__":
    main()
