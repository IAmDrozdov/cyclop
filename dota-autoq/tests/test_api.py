import json
import time
from collections.abc import Iterator
from datetime import UTC, datetime
from pathlib import Path

import httpx
import pytest
from server import RunningDaemon, run_daemon

from autoq.history import HistoryStore
from autoq.perception import ScreenState
from autoq.perception.synthetic import write_frames
from autoq.session import Mode, PickTiming, SessionSettings

MENU = ScreenState.MAIN_MENU
QUEUE = ScreenState.QUEUE_SEARCHING
FOUND = ScreenState.MATCH_FOUND


@pytest.fixture
def daemon(tmp_path: Path) -> Iterator[RunningDaemon]:
    with run_daemon(tmp_path) as running:
        yield running


@pytest.fixture
def api(daemon: RunningDaemon) -> Iterator[httpx.Client]:
    with daemon.client() as client:
        yield client


def replay(tmp_path: Path, *screens: ScreenState) -> str:
    directory = tmp_path / "frames"
    write_frames(directory, screens)
    return f"replay:{directory}"


def start(api: httpx.Client, source: str, preset: str = "turbo") -> httpx.Response:
    return api.post("/session", json={"preset": preset, "source": source})


def wait_for_state(api: httpx.Client, state: str, timeout: float = 5.0) -> dict[str, object]:
    deadline = time.monotonic() + timeout
    while True:
        status: dict[str, object] = api.get("/session").json()
        if status["state"] == state or time.monotonic() > deadline:
            assert status["state"] == state, status
            return status
        time.sleep(0.02)


def test_health_answers(api: httpx.Client) -> None:
    response = api.get("/health")

    assert response.status_code == 200
    assert (response.json()["status"], response.json()["missing_permissions"]) == ("ok", [])


def test_health_names_each_missing_permission(tmp_path: Path) -> None:
    with (
        run_daemon(tmp_path, lambda: ["Screen Recording", "Accessibility"]) as daemon,
        daemon.client() as api,
    ):
        health = api.get("/health").json()

    assert health["status"] == "degraded"
    assert health["missing_permissions"] == ["Screen Recording", "Accessibility"]


def test_a_live_session_without_permissions_is_refused_naming_them(tmp_path: Path) -> None:
    with run_daemon(tmp_path, lambda: ["Accessibility"]) as daemon, daemon.client() as api:
        response = api.post("/session", json={"preset": "turbo", "source": "live"})

    assert response.status_code == 422
    assert "missing macOS permission: Accessibility" in response.json()["detail"]


def test_a_rehearsal_names_the_accept_point_at_match_found(
    api: httpx.Client, tmp_path: Path
) -> None:
    source = replay(tmp_path, MENU, MENU, QUEUE, QUEUE, FOUND, FOUND)

    created = api.post(
        "/session", json={"preset": "turbo", "source": source, "rehearsal": True}
    ).json()

    assert created["rehearsal"] is True
    session = wait_for_state(api, "match_found")["session"]
    assert isinstance(session, dict)
    found = [t for t in session["transitions"] if t["to_state"] == "match_found"]
    assert found[0]["frame"].endswith("0006_match_found.png")
    assert "clicking ACCEPT at window (0.500, 0.474)" in found[0]["detail"]


def test_start_creates_a_session_that_reaches_queueing(api: httpx.Client, tmp_path: Path) -> None:
    response = api.post(
        "/session",
        json={
            "preset": "turbo",
            "source": replay(tmp_path, MENU, MENU, QUEUE, QUEUE),
            "hero_list": ["Zeus", "anti-mage", "zuus"],
            "pick_timing": "late",
        },
    )

    assert response.status_code == 201
    created = response.json()
    assert (created["preset"], created["mode"], created["hero_list"], created["pick_timing"]) == (
        "turbo",
        "turbo",
        ["zuus", "antimage"],
        "late",
    )
    status = wait_for_state(api, "queueing")
    session = status["session"]
    assert isinstance(session, dict) and session["id"] == created["id"]


def test_the_roles_of_a_ranked_search_come_back_in_dotas_order(
    api: httpx.Client, tmp_path: Path
) -> None:
    body = {"preset": "ranked", "source": replay(tmp_path, MENU), "roles": ["mid_lane", "support"]}

    created = api.post("/session", json=body)

    assert created.status_code == 201
    assert created.json()["roles"] == ["support", "mid_lane"]
    wait_for_state(api, "ensure_client")
    refused = api.post("/session", json={**body, "roles": ["jungle"]})
    assert refused.status_code == 422


def test_a_second_start_while_a_session_runs_is_refused_with_409(
    api: httpx.Client, tmp_path: Path
) -> None:
    source = replay(tmp_path, MENU, MENU, QUEUE, QUEUE)
    first = start(api, source).json()

    second = start(api, source)

    assert second.status_code == 409
    assert first["id"] in second.json()["detail"]


def test_stop_while_queueing_moves_the_session_to_cancelled_then_idle(
    api: httpx.Client, tmp_path: Path
) -> None:
    start(api, replay(tmp_path, MENU, MENU, QUEUE, QUEUE))
    wait_for_state(api, "queueing")

    response = api.post("/session/cancel")

    assert response.status_code == 200
    assert response.json()["outcome"] == "cancelled"
    status = api.get("/session").json()
    assert status["state"] == "idle"
    assert [t["to_state"] for t in status["session"]["transitions"]][-2:] == ["cancelled", "idle"]


def test_stop_before_queueing_is_refused_with_the_reason(api: httpx.Client, tmp_path: Path) -> None:
    start(api, replay(tmp_path, MENU, MENU))
    wait_for_state(api, "start_search")

    response = api.post("/session/cancel")

    assert response.status_code == 409
    assert "only while queueing" in response.json()["detail"]
    assert api.get("/session").json()["state"] == "start_search"


def test_stop_without_a_session_is_404(api: httpx.Client) -> None:
    assert api.post("/session/cancel").status_code == 404


@pytest.mark.parametrize(
    ("preset", "source", "message"),
    [
        ("allpick", None, "unknown preset 'allpick'"),
        ("turbo", "screen", "unsupported frame source 'screen'"),
        ("turbo", "live:relative/dir", "must be an absolute path"),
        ("turbo", "replay:relative/dir", "must be an absolute path"),
        ("turbo", "replay:/nonexistent/autoq-frames", "not a directory"),
    ],
)
def test_a_start_that_cannot_run_is_refused_with_422(
    api: httpx.Client, tmp_path: Path, preset: str, source: str | None, message: str
) -> None:
    response = start(api, source or replay(tmp_path, MENU), preset=preset)

    assert response.status_code == 422
    assert message in response.json()["detail"]


def test_a_hero_the_game_does_not_have_is_refused_by_name(
    api: httpx.Client, tmp_path: Path
) -> None:
    body = {"preset": "turbo", "source": replay(tmp_path, MENU), "hero_list": ["axe", "Zeuss"]}

    response = api.post("/session", json=body)

    assert response.status_code == 422
    assert "Zeuss" in response.json()["detail"]


@pytest.mark.parametrize(
    ("method", "path"),
    [
        ("GET", "/health"),
        ("GET", "/session"),
        ("POST", "/session"),
        ("POST", "/session/cancel"),
        ("GET", "/events"),
    ],
)
@pytest.mark.parametrize("token", [None, "wrong-token-wrong-token"])
def test_every_endpoint_requires_the_bearer_token(
    daemon: RunningDaemon, method: str, path: str, token: str | None
) -> None:
    headers = {"Authorization": f"Bearer {token}"} if token else {}

    response = httpx.request(method, daemon.base_url + path, headers=headers, timeout=5)

    assert response.status_code == 401


def test_the_event_stream_emits_one_event_per_transition_in_order(
    daemon: RunningDaemon, api: httpx.Client, tmp_path: Path
) -> None:
    source = replay(tmp_path, MENU, MENU, QUEUE, QUEUE)
    frames = tmp_path / "frames"
    with daemon.client() as listener, listener.stream("GET", "/events") as stream:
        assert stream.headers["content-type"].startswith("text/event-stream")
        lines = stream.iter_lines()
        session_id = start(api, source).json()["id"]
        received = read_events(lines, 3)
        api.post("/session/cancel")
        received += read_events(lines, 2)

    assert [(e["session_id"], e["seq"]) for e in received] == [(session_id, n) for n in range(1, 6)]
    assert [(e["from_state"], e["to_state"], e["frame"]) for e in received] == [
        ("idle", "ensure_client", None),
        ("ensure_client", "start_search", str(frames / "0002_main_menu.png")),
        ("start_search", "queueing", str(frames / "0004_queue_searching.png")),
        ("queueing", "cancelled", received[3]["frame"]),
        ("cancelled", "idle", None),
    ]
    assert str(received[3]["frame"]).startswith(str(frames))


def read_events(lines: Iterator[str], count: int) -> list[dict[str, object]]:
    events: list[dict[str, object]] = []
    kind = None
    for line in lines:
        if line.startswith("event: "):
            kind = line.removeprefix("event: ")
        elif line.startswith("data: ") and kind == "transition":
            events.append(json.loads(line.removeprefix("data: ")))
            if len(events) == count:
                return events
    raise AssertionError(f"stream ended after {len(events)} of {count} events")


def test_transitions_survive_in_the_history_database(api: httpx.Client, tmp_path: Path) -> None:
    session_id = start(api, replay(tmp_path, MENU, MENU, QUEUE, QUEUE)).json()["id"]
    wait_for_state(api, "queueing")
    api.post("/session/cancel")

    record = HistoryStore(tmp_path / "history.sqlite3").session(session_id)

    assert record is not None
    assert [t.to_state for t in record.transitions] == [
        "ensure_client",
        "start_search",
        "queueing",
        "cancelled",
        "idle",
    ]
    assert all(t.at.tzinfo is not None for t in record.transitions)


def test_a_session_left_open_by_a_previous_daemon_is_shown_as_interrupted(
    tmp_path: Path,
) -> None:
    history = HistoryStore(tmp_path / "history.sqlite3")
    settings = SessionSettings("turbo", Mode.TURBO, (), PickTiming.EARLY, "replay:/old")
    history.create_session("old-session", settings, datetime(2026, 12, 1, tzinfo=UTC))
    history.close()

    with run_daemon(tmp_path) as daemon, daemon.client() as api:
        status = api.get("/session").json()

    assert status["state"] == "idle"
    assert (status["session"]["id"], status["session"]["outcome"]) == ("old-session", "interrupted")
