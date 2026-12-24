"""Live actuation against a fake Mac: launching, focusing, clicks verified by the next screen."""

import pytest
from fakes import T0, WINDOW, FakeClock, FakeDesktop, ScriptedPerception, Seen, seen

from autoq.actuation import ActionNotConfirmed, LiveActuation
from autoq.desktop import ScreenPoint, WindowInfo
from autoq.perception import ScreenState
from autoq.perception.layout import Point
from autoq.session import Mode

MENU = ScreenState.MAIN_MENU
PANEL = ScreenState.PLAY_PANEL
QUEUE = ScreenState.QUEUE_SEARCHING
UNKNOWN = ScreenState.UNKNOWN

TARGETS = {
    MENU: {"play_dota": Point(0.9, 0.95)},
    PANEL: {
        "find_match": Point(0.9, 0.96),
        "ranked": Point(0.85, 0.40),
        "unranked": Point(0.85, 0.45),
        "all_pick": Point(0.80, 0.50),
        "turbo": Point(0.80, 0.55),
    },
    QUEUE: {"cancel": Point(0.97, 0.95)},
    ScreenState.MATCH_FOUND: {"accept": Point(0.5, 0.367)},
}

RANKED_PAGE = seen(PANEL, "ranked_page")
"""The play panel as Dota opens it: Ranked expanded."""


def unranked(*ticks: str) -> Seen:
    return seen(PANEL, "unranked_page", *ticks)


def live(
    screens: list[ScreenState | Seen], desktop: FakeDesktop | None = None
) -> tuple[LiveActuation, FakeDesktop, ScriptedPerception]:
    clock = FakeClock()
    perception = ScriptedPerception(screens, clock, TARGETS)
    desktop = desktop or FakeDesktop()
    desktop.perception = perception
    return LiveActuation(perception, clock, desktop), desktop, perception


async def test_dota_is_launched_through_steam_when_it_has_no_window() -> None:
    actuation, desktop, _ = live([MENU], FakeDesktop(window=None))

    await actuation.ensure_client()

    assert desktop.actions == ["launch_dota"]


async def test_a_launch_that_never_shows_a_window_is_reported() -> None:
    desktop = FakeDesktop(window=None)
    desktop.window_after_launch = None
    actuation, _, _ = live([MENU], desktop)

    with pytest.raises(ActionNotConfirmed, match="no Dota window on screen after 300 s"):
        await actuation.ensure_client()


async def test_dota_behind_another_window_is_brought_to_the_front() -> None:
    behind = WindowInfo(**{**WINDOW.__dict__, "frontmost": False})
    actuation, desktop, _ = live([MENU], FakeDesktop(window=behind))

    await actuation.ensure_client()

    assert desktop.actions == ["bring_dota_to_front"]


async def test_a_dota_still_loading_is_brought_to_the_front_again() -> None:
    desktop = FakeDesktop(window=None)
    desktop.window_after_launch = BEHIND
    desktop.no_dock_icon, desktop.deaf_presses = 1, 2
    actuation, _, _ = live([MENU], desktop)

    await actuation.ensure_client()

    assert desktop.actions == ["launch_dota"] + ["bring_dota_to_front"] * 4


async def test_a_loading_dota_never_in_front_is_given_up_after_two_minutes() -> None:
    desktop = FakeDesktop(window=BEHIND)
    desktop.deaf_presses = 1000
    clock = FakeClock()
    actuation = LiveActuation(ScriptedPerception([MENU], clock, TARGETS), clock, desktop)

    with pytest.raises(ActionNotConfirmed, match="no Dota window in front"):
        await actuation.ensure_client()

    assert 120 <= (clock.now() - T0).total_seconds() <= 140


async def test_dota_already_in_front_is_left_alone() -> None:
    actuation, desktop, _ = live([MENU])

    await actuation.ensure_client()

    assert desktop.actions == []


async def test_opening_the_play_panel_clicks_play_dota_and_waits_for_the_panel() -> None:
    actuation, desktop, _ = live([MENU, MENU])
    desktop.on_click = [[MENU, PANEL, PANEL]]

    shown = await actuation.open_play_panel()

    assert shown.screen is PANEL
    # (0.9, 0.95) of a 1512 x 949 pt window whose top is at y 33
    assert desktop.clicks == [ScreenPoint(1360.8, 33 + 0.95 * 949)]


async def test_an_open_play_panel_needs_no_click() -> None:
    actuation, desktop, _ = live([PANEL, PANEL])

    shown = await actuation.open_play_panel()

    assert shown.screen is PANEL and desktop.clicks == []


async def test_a_menu_that_ignores_three_clicks_stops_with_the_frame() -> None:
    actuation, desktop, perception = live([MENU, MENU])
    desktop.on_click = [[MENU]]

    with pytest.raises(ActionNotConfirmed) as failed:
        await actuation.open_play_panel()

    assert "after clicking play_dota: expected play_panel" in str(failed.value)
    assert failed.value.frame == perception.last_frame
    assert len(desktop.clicks) == 3


async def test_a_target_the_screen_does_not_show_is_never_clicked() -> None:
    actuation, desktop, _ = live([UNKNOWN])

    with pytest.raises(ActionNotConfirmed, match="expected main_menu or play_panel"):
        await actuation.open_play_panel()

    assert desktop.clicks == []


async def test_no_click_is_sent_while_dota_is_not_the_front_window() -> None:
    behind = WindowInfo(**{**WINDOW.__dict__, "frontmost": False})
    actuation, desktop, _ = live([MENU, MENU], FakeDesktop(window=behind))

    with pytest.raises(ActionNotConfirmed, match="not the front window"):
        await actuation.open_play_panel()

    assert desktop.clicks == []


async def test_input_waits_until_the_owner_has_been_idle_for_a_second() -> None:
    desktop = FakeDesktop()
    desktop.idle = [0.1, 0.4, 0.9, 1.5]
    actuation, _, perception = live([MENU, MENU], desktop)
    desktop.on_click = [[PANEL, PANEL]]

    await actuation.open_play_panel()

    assert len(desktop.clicks) == 1
    assert desktop.idle == [1.5]


def clicked(desktop: FakeDesktop) -> list[str]:
    """The targets the clicks hit, by name."""
    names = {
        WINDOW.to_screen(at): name for targets in TARGETS.values() for name, at in targets.items()
    }
    return [names[point] for point in desktop.clicks]


async def test_turbo_from_the_default_ranked_page_ticks_turbo_alone_then_finds_a_match() -> None:
    actuation, desktop, _ = live([MENU, MENU])
    desktop.on_click = [
        [RANKED_PAGE, RANKED_PAGE],
        [unranked("all_pick_on", "turbo_off")] * 2,
        [unranked("all_pick_on", "turbo_on")] * 2,
        [unranked("all_pick_off", "turbo_on")] * 2,
        [seen(QUEUE, "queue_turbo")] * 2,
    ]

    await actuation.start_search(Mode.TURBO)

    assert clicked(desktop) == ["play_dota", "unranked", "turbo", "all_pick", "find_match"]


async def test_turbo_already_ticked_alone_needs_only_find_match() -> None:
    actuation, desktop, _ = live([unranked("all_pick_off", "turbo_on")] * 2)
    desktop.on_click = [[seen(QUEUE, "queue_turbo")] * 2]

    await actuation.start_search(Mode.TURBO)

    assert clicked(desktop) == ["find_match"]


async def test_a_tick_that_does_not_take_stops_before_find_match() -> None:
    actuation, desktop, _ = live([unranked("all_pick_off", "turbo_off")] * 2)
    desktop.on_click = [[unranked("all_pick_off", "turbo_off")]]

    with pytest.raises(ActionNotConfirmed, match="after clicking turbo: expected play_panel with "):
        await actuation.start_search(Mode.TURBO)

    assert clicked(desktop) == ["turbo"]


async def test_a_turbo_tick_that_cannot_be_read_is_never_guessed() -> None:
    actuation, desktop, _ = live([unranked()] * 2)

    with pytest.raises(ActionNotConfirmed, match="cannot tell whether Turbo is ticked"):
        await actuation.start_search(Mode.TURBO)

    assert desktop.clicks == []


async def test_a_queue_for_another_mode_is_cancelled_and_reported() -> None:
    actuation, desktop, _ = live([unranked("all_pick_off", "turbo_on")] * 2)
    desktop.on_click = [[seen(QUEUE, "queue_ranked", "queue_all_pick")] * 2, [MENU, MENU]]

    with pytest.raises(ActionNotConfirmed, match="instead of turbo; search cancelled"):
        await actuation.start_search(Mode.TURBO)

    assert clicked(desktop) == ["find_match", "cancel"]


async def test_a_queue_line_never_read_is_cancelled() -> None:
    actuation, desktop, _ = live([unranked("all_pick_off", "turbo_on")] * 2)
    desktop.on_click = [[QUEUE, QUEUE], [MENU, MENU]]

    with pytest.raises(ActionNotConfirmed, match="queued a mode the queue line did not show"):
        await actuation.start_search(Mode.TURBO)

    assert clicked(desktop) == ["find_match", "cancel"]


async def test_a_queue_line_read_on_a_later_look_is_accepted() -> None:
    actuation, desktop, _ = live([unranked("all_pick_off", "turbo_on")] * 2)
    desktop.on_click = [[QUEUE, QUEUE, QUEUE, seen(QUEUE, "queue_turbo")]]

    await actuation.start_search(Mode.TURBO)

    assert clicked(desktop) == ["find_match"]


async def test_a_queue_naming_turbo_beside_another_mode_is_cancelled() -> None:
    actuation, desktop, _ = live([unranked("all_pick_off", "turbo_on")] * 2)
    desktop.on_click = [[seen(QUEUE, "queue_turbo", "queue_all_pick")] * 2, [MENU, MENU]]

    with pytest.raises(ActionNotConfirmed, match="queued queue_all_pick, queue_turbo instead"):
        await actuation.start_search(Mode.TURBO)

    assert clicked(desktop) == ["find_match", "cancel"]


async def test_a_click_is_dropped_when_the_screen_changed_while_waiting_for_the_owner() -> None:
    desktop = FakeDesktop()
    desktop.idle = [0.5, 0.5, 4.0]
    actuation, _, perception = live([QUEUE, QUEUE, ScreenState.MATCH_FOUND], desktop)

    with pytest.raises(
        ActionNotConfirmed, match="screen changed from queue_searching to match_found"
    ):
        await actuation.cancel_search()

    assert desktop.clicks == []


async def test_an_owner_who_keeps_using_the_mac_blocks_the_click_for_a_minute_at_most() -> None:
    actuation, desktop, _ = live([MENU, MENU], FakeDesktop(idle=0.1))

    with pytest.raises(ActionNotConfirmed, match="kept using the Mac for 60 s; not doing play_d"):
        await actuation.open_play_panel()

    assert desktop.clicks == []


async def test_a_cancel_does_not_wait_for_moving_hands_longer_than_two_seconds() -> None:
    actuation, desktop, perception = live([QUEUE, QUEUE], FakeDesktop(idle=0.1))
    desktop.on_click = [[MENU, MENU]]

    await actuation.cancel_search()

    assert clicked(desktop) == ["cancel"]
    assert (perception.seen_at[2] - perception.seen_at[1]).total_seconds() <= 3


async def test_a_cancel_stops_at_once_when_a_match_is_found() -> None:
    actuation, desktop, perception = live([ScreenState.MATCH_FOUND])

    with pytest.raises(ActionNotConfirmed, match="the screen shows match_found"):
        await actuation.cancel_search()

    assert desktop.clicks == [] and len(perception.seen_at) == 1


async def test_a_menu_that_ignores_its_first_click_is_clicked_again() -> None:
    actuation, desktop, _ = live([MENU])
    desktop.on_click = [[MENU], [PANEL, PANEL]]

    seen = await actuation.open_play_panel()

    assert seen.screen is PANEL
    assert clicked(desktop) == ["play_dota", "play_dota"]


async def test_clicks_that_do_nothing_name_the_launch_option() -> None:
    actuation, _, _ = live([MENU])

    with pytest.raises(ActionNotConfirmed, match="SDL_MAC_USE_GCMOUSE=0 %command%"):
        await actuation.open_play_panel()


async def test_a_match_found_right_after_find_match_ends_the_search_step() -> None:
    actuation, desktop, _ = live([unranked("all_pick_off", "turbo_on")] * 2)
    desktop.on_click = [[ScreenState.MATCH_FOUND] * 2]

    await actuation.start_search(Mode.TURBO)

    assert clicked(desktop) == ["find_match"]


async def test_ranked_opens_the_ranked_page_and_leaves_the_roles_alone() -> None:
    actuation, desktop, _ = live([unranked("all_pick_off", "turbo_on")] * 2)
    desktop.on_click = [[RANKED_PAGE] * 2, [seen(QUEUE, "queue_ranked")] * 2]

    await actuation.start_search(Mode.RANKED)

    assert clicked(desktop) == ["ranked", "find_match"]


async def test_cancel_clicks_the_queue_cancel_and_waits_for_the_menu() -> None:
    actuation, desktop, _ = live([QUEUE, QUEUE])
    desktop.on_click = [[MENU, MENU]]

    await actuation.cancel_search()

    assert desktop.clicks == [ScreenPoint(0.97 * 1512, 33 + 0.95 * 949)]


FOUND = ScreenState.MATCH_FOUND
WAITING = ScreenState.WAITING_FOR_PLAYERS
ACCEPT_AT = WINDOW.to_screen(TARGETS[FOUND]["accept"])
BEHIND = WindowInfo(**{**WINDOW.__dict__, "frontmost": False})


async def test_cancel_brings_dota_to_the_front_first() -> None:
    actuation, desktop, _ = live([QUEUE, QUEUE], FakeDesktop(window=BEHIND))
    desktop.on_click = [[MENU, MENU]]

    await actuation.cancel_search()

    assert desktop.actions[0] == "bring_dota_to_front" and clicked(desktop) == ["cancel"]


async def test_accept_clicks_once_and_returns_the_screen_after_the_dialog() -> None:
    actuation, desktop, _ = live([FOUND])
    desktop.on_click = [[WAITING, WAITING]]

    after = await actuation.accept_match()

    assert after is not None and after.screen is WAITING
    assert desktop.clicks == [ACCEPT_AT]


async def test_accept_clicks_again_while_the_dialog_stays() -> None:
    actuation, desktop, _ = live([FOUND])
    desktop.on_click = [[FOUND], [UNKNOWN, UNKNOWN]]

    after = await actuation.accept_match()

    assert after is not None and desktop.clicks == [ACCEPT_AT, ACCEPT_AT]


async def test_a_dialog_gone_before_the_click_is_not_an_accept() -> None:
    actuation, desktop, _ = live([WAITING, WAITING])

    assert await actuation.accept_match() is None
    assert desktop.clicks == []


async def test_a_look_that_cannot_see_dota_does_not_count_as_the_dialog_gone() -> None:
    actuation, desktop, _ = live([seen(UNKNOWN, "no_frame"), seen(UNKNOWN, "no_frame"), FOUND])
    desktop.on_click = [[WAITING, WAITING]]

    assert await actuation.accept_match() is not None
    assert desktop.clicks == [ACCEPT_AT]


async def test_accept_brings_dota_to_the_front_before_it_clicks() -> None:
    actuation, desktop, _ = live([FOUND], FakeDesktop(window=BEHIND))
    desktop.on_click = [[WAITING, WAITING]]

    await actuation.accept_match()

    assert [a.partition("(")[0] for a in desktop.actions] == ["bring_dota_to_front", "click"]


async def test_accept_waits_two_seconds_for_moving_hands_then_clicks_anyway() -> None:
    actuation, desktop, perception = live([FOUND], FakeDesktop(idle=0.1))
    desktop.on_click = [[WAITING, WAITING]]

    assert await actuation.accept_match() is not None

    assert desktop.clicks == [ACCEPT_AT]
    waited = (perception.seen_at[0] - T0).total_seconds()
    assert 2 <= waited <= 3


async def test_hovering_moves_the_cursor_and_presses_nothing() -> None:
    actuation, desktop, _ = live([FOUND], FakeDesktop(window=BEHIND))

    await actuation.hover(TARGETS[FOUND]["accept"])

    at = f"move({ACCEPT_AT.x:.0f},{ACCEPT_AT.y:.0f})"
    assert desktop.actions == ["bring_dota_to_front", at] and desktop.clicks == []


class DockFailsOnce(FakeDesktop):
    def bring_dota_to_front(self) -> None:
        if "failed" not in self.actions:
            self.actions.append("failed")
            raise OSError("pressing Dota's Dock icon failed")
        super().bring_dota_to_front()


async def test_accept_tries_again_when_dota_does_not_come_to_the_front() -> None:
    actuation, desktop, _ = live([FOUND], DockFailsOnce(window=BEHIND))
    desktop.on_click = [[WAITING, WAITING]]

    assert await actuation.accept_match() is not None
    assert desktop.clicks == [ACCEPT_AT]


async def test_an_accept_never_located_is_reported_and_nothing_is_clicked() -> None:
    clock = FakeClock()
    perception = ScriptedPerception([seen(FOUND, "accept_on_decline")], clock)
    desktop = FakeDesktop()

    with pytest.raises(ActionNotConfirmed, match="still open after 30 s: ACCEPT was not located"):
        await LiveActuation(perception, clock, desktop).accept_match()

    assert desktop.clicks == []


def test_a_window_point_is_described_as_its_screen_point() -> None:
    actuation, _, _ = live([MENU])

    assert actuation.describe_point(Point(0.5, 0.474)) == (
        "screen point (756, 483), window (0.500, 0.474)"
    )
