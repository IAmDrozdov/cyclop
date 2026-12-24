"""User config: API, capture, history and presets, from one TOML file."""

import os
import secrets
import tomllib
from collections.abc import Sequence
from pathlib import Path
from typing import Annotated, Any

from pydantic import AfterValidator, BaseModel, ConfigDict, Field, ValidationError

from autoq.heroes import find_hero
from autoq.session import Mode, OnExhausted, PickTiming, Role, SessionSettings

API_HOST = "127.0.0.1"  # local only (ADR 0002)
CONFIG_ENV = "AUTOQ_CONFIG"
DEFAULT_DIR = Path("~/Library/Application Support/dota-autoq")

_DEFAULT_PRESETS: dict[str, dict[str, Any]] = {
    "ranked": {"mode": "ranked"},
    "turbo": {"mode": "turbo"},
}

_TEMPLATE = """\
# dota-autoq config. Preset tables override the built-in ranked and turbo presets field by field.
display_profile = "macbook_builtin_2x"
history_path = "history.sqlite3"
max_queue_min = 45

[api]
port = 8765
token = "{token}"

[capture]
look_interval_s = 5.0
confirm_interval_s = 0.5
frames_dir = "frames"

[presets.ranked]
mode = "ranked"
hero_list = []
pick_timing = "early"

[presets.turbo]
mode = "turbo"
hero_list = []
pick_timing = "early"
"""


class ConfigError(Exception):
    pass


class UnknownPreset(Exception):
    def __init__(self, name: str, known: Sequence[str]) -> None:
        super().__init__(f"unknown preset {name!r}; known presets: {', '.join(sorted(known))}")


class _Model(BaseModel):
    model_config = ConfigDict(extra="forbid", frozen=True)


HeroKey = Annotated[str, AfterValidator(lambda text: find_hero(text).key)]
"""A hero by key or English name, kept as its key."""


class Preset(_Model):
    mode: Mode
    hero_list: tuple[HeroKey, ...] = ()
    pick_timing: PickTiming = PickTiming.EARLY
    on_exhausted: OnExhausted = OnExhausted.RANDOM
    default_hero: HeroKey | None = None
    roles: tuple[Role, ...] = ()


class ApiConfig(_Model):
    port: int = Field(default=8765, ge=1, le=65535)
    token: str = Field(min_length=16)


class CaptureConfig(_Model):
    """A steady screen is looked at every `look_interval_s`; a change is rechecked sooner.

    Live frames are saved under `frames_dir` (relative to the config file), one folder a session.
    """

    look_interval_s: float = Field(default=5.0, gt=0, le=60)
    confirm_interval_s: float = Field(default=0.5, gt=0, le=60)
    frames_dir: Path = Path("frames")


class Config(_Model):
    api: ApiConfig
    capture: CaptureConfig = CaptureConfig()
    display_profile: str = "macbook_builtin_2x"
    history_path: Path = Path("history.sqlite3")
    max_queue_min: float = Field(default=45, gt=0, le=24 * 60)
    """A session still queueing after this many minutes cancels its search."""
    presets: dict[str, Preset]

    def session_settings(
        self,
        preset: str,
        *,
        source: str,
        hero_list: Sequence[str] | None = None,
        pick_timing: PickTiming | None = None,
        rehearsal: bool = False,
        roles: Sequence[Role] | None = None,
    ) -> SessionSettings:
        """The preset with the session's overrides applied; UnknownHero for a misspelt hero.
        Only Ranked has roles, so another mode drops them."""
        if preset not in self.presets:
            raise UnknownPreset(preset, list(self.presets))
        chosen = self.presets[preset]
        wanted = chosen.roles if roles is None else roles
        return SessionSettings(
            preset=preset,
            mode=chosen.mode,
            hero_list=chosen.hero_list
            if hero_list is None
            else tuple(dict.fromkeys(find_hero(hero).key for hero in hero_list)),
            pick_timing=pick_timing or chosen.pick_timing,
            source=source,
            rehearsal=rehearsal,
            roles=tuple(r for r in Role if r in wanted) if chosen.mode is Mode.RANKED else (),
        )


def default_config_path() -> Path:
    return Path(os.environ.get(CONFIG_ENV) or DEFAULT_DIR / "config.toml").expanduser()


def load_config(path: Path) -> Config:
    """Load the config, creating it with defaults and a fresh API token if it is missing."""
    if not path.exists():
        _write_default(path)
    try:
        data = tomllib.loads(path.read_text())
    except tomllib.TOMLDecodeError as exc:
        raise ConfigError(f"{path}: {exc}") from exc
    user_presets = data.get("presets", {})
    if isinstance(user_presets, dict):
        data["presets"] = {
            name: _merge(_DEFAULT_PRESETS.get(name, {}), user_presets.get(name, {}))
            for name in {*_DEFAULT_PRESETS, *user_presets}
        }
    try:
        config = Config.model_validate(data)
    except ValidationError as exc:
        problems = "; ".join(
            f"{'.'.join(str(p) for p in error['loc'])}: {error['msg']}" for error in exc.errors()
        )
        raise ConfigError(f"{path}: {problems}") from exc
    capture = config.capture.model_copy(
        update={"frames_dir": _beside(path, config.capture.frames_dir)}
    )
    return config.model_copy(
        update={"history_path": _beside(path, config.history_path), "capture": capture}
    )


def _beside(config_path: Path, path: Path) -> Path:
    """A relative path is kept next to the config file."""
    path = path.expanduser()
    return path if path.is_absolute() else config_path.parent / path


def _merge(default: dict[str, Any], user: Any) -> Any:
    """Overlay a user preset table on the built-in one; a non-table is left for validation."""
    return {**default, **user} if isinstance(user, dict) else user


def _write_default(path: Path) -> None:
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w") as file:
        file.write(_TEMPLATE.format(token=secrets.token_urlsafe(32)))
