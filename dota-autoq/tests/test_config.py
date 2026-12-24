import stat
from pathlib import Path

import pytest

from autoq.config import ConfigError, UnknownPreset, load_config
from autoq.session import Mode, PickTiming, Role, SessionSettings


def test_a_missing_config_is_created_with_the_v1_presets_and_a_private_token(
    tmp_path: Path,
) -> None:
    path = tmp_path / "autoq" / "config.toml"

    config = load_config(path)

    assert sorted(config.presets) == ["ranked", "turbo"]
    assert config.presets["ranked"].mode is Mode.RANKED
    assert len(config.api.token) >= 32
    assert stat.S_IMODE(path.stat().st_mode) == 0o600
    assert load_config(path).api.token == config.api.token


def test_a_preset_table_overrides_only_the_fields_it_names(tmp_path: Path) -> None:
    path = tmp_path / "config.toml"
    path.write_text(
        '[api]\ntoken = "0123456789abcdef0123"\n\n'
        '[presets.turbo]\nhero_list = ["zeus", "rubick"]\npick_timing = "late"\n'
    )

    config = load_config(path)

    assert config.presets["turbo"].mode is Mode.TURBO
    assert config.presets["turbo"].hero_list == ("zuus", "rubick")
    assert config.presets["turbo"].pick_timing is PickTiming.LATE
    assert config.presets["ranked"].mode is Mode.RANKED


def test_a_hero_the_game_does_not_have_is_rejected_by_name(tmp_path: Path) -> None:
    path = tmp_path / "config.toml"
    path.write_text(
        '[api]\ntoken = "0123456789abcdef0123"\n[presets.turbo]\nhero_list = ["Zeuss"]\n'
    )

    with pytest.raises(ConfigError, match="Zeuss"):
        load_config(path)


def test_an_unknown_key_is_rejected_with_its_name(tmp_path: Path) -> None:
    path = tmp_path / "config.toml"
    path.write_text('[api]\ntoken = "0123456789abcdef0123"\nprot = 9000\n')

    with pytest.raises(ConfigError, match=r"api\.prot"):
        load_config(path)


def test_a_relative_history_path_is_kept_next_to_the_config(tmp_path: Path) -> None:
    path = tmp_path / "config.toml"
    path.write_text('history_path = "db/history.sqlite3"\n[api]\ntoken = "0123456789abcdef0123"\n')

    assert load_config(path).history_path == tmp_path / "db" / "history.sqlite3"


def test_session_settings_take_the_preset_unless_overridden(tmp_path: Path) -> None:
    path = tmp_path / "config.toml"
    path.write_text(
        '[api]\ntoken = "0123456789abcdef0123"\n[presets.turbo]\nhero_list = ["zeus"]\n'
    )
    config = load_config(path)

    assert config.session_settings("turbo", source="replay:/f") == SessionSettings(
        preset="turbo",
        mode=Mode.TURBO,
        hero_list=("zuus",),
        pick_timing=PickTiming.EARLY,
        source="replay:/f",
    )
    overridden = config.session_settings(
        "turbo", source="replay:/f", hero_list=["rubick"], pick_timing=PickTiming.LATE
    )
    assert (overridden.hero_list, overridden.pick_timing) == (("rubick",), PickTiming.LATE)


def test_roles_are_kept_in_dotas_order_and_only_for_ranked(tmp_path: Path) -> None:
    config = load_config(tmp_path / "config.toml")
    asked = [Role.SAFE_LANE, Role.SUPPORT, Role.SAFE_LANE]

    ranked = config.session_settings("ranked", source="replay:/f", roles=asked)
    turbo = config.session_settings("turbo", source="replay:/f", roles=asked)

    assert ranked.roles == (Role.SUPPORT, Role.SAFE_LANE)
    assert turbo.roles == ()


def test_session_settings_for_an_unknown_preset_are_refused(tmp_path: Path) -> None:
    config = load_config(tmp_path / "config.toml")

    with pytest.raises(UnknownPreset, match="allpick"):
        config.session_settings("allpick", source="replay:/f")


def test_the_screen_is_looked_at_every_5_s_and_a_change_rechecked_after_half_a_second(
    tmp_path: Path,
) -> None:
    config = load_config(tmp_path / "config.toml")

    assert (config.capture.look_interval_s, config.capture.confirm_interval_s) == (5.0, 0.5)
