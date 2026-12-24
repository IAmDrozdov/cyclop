"""`autoq` command line: runs the daemon and talks to it over the local API."""

import argparse
import json
import logging
import socket
import sys
from datetime import datetime
from pathlib import Path
from typing import Any, NoReturn

import httpx
import uvicorn

from autoq.config import API_HOST, Config, ConfigError, default_config_path, load_config
from autoq.session import PickTiming, Role


def main(argv: list[str] | None = None) -> None:
    args = _parser().parse_args(argv)
    try:
        config = load_config(args.config or default_config_path())
    except ConfigError as exc:
        _fail(str(exc), code=2)
    args.run(config, args)


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="autoq", description=__doc__)
    parser.add_argument(
        "--config", type=Path, help="config file (default: $AUTOQ_CONFIG or Application Support)"
    )
    commands = parser.add_subparsers(required=True, metavar="command")

    daemon = commands.add_parser("daemon", help="run the daemon in the foreground")
    daemon.set_defaults(run=_daemon)

    install = commands.add_parser(
        "install-agent", help="run the daemon as a macOS service, now and at every login"
    )
    install.set_defaults(run=_install_agent)

    uninstall = commands.add_parser("uninstall-agent", help="stop and remove the macOS service")
    uninstall.set_defaults(run=_uninstall_agent)

    start = commands.add_parser("start", help="start a session with a preset")
    start.add_argument("preset", help="preset name, e.g. turbo or ranked")
    start.add_argument(
        "--source",
        required=True,
        help="frame source: replay:<dir>, or live[:<frames dir>] for the Dota window",
    )
    start.add_argument("--heroes", help="comma-separated hero list overriding the preset")
    start.add_argument("--pick-timing", choices=[t.value for t in PickTiming])
    start.add_argument(
        "--roles",
        help=f"comma-separated Ranked roles to leave ticked in Dota: {', '.join(Role)};"
        " empty leaves them as they are",
    )
    start.add_argument(
        "--rehearsal",
        action="store_true",
        help="at match found put the cursor on Accept and say so; click nothing",
    )
    start.set_defaults(run=_start)

    health = commands.add_parser("health", help="show daemon health and missing permissions")
    health.set_defaults(run=_health)

    status = commands.add_parser("status", help="show the session state")
    status.add_argument("--json", action="store_true", help="print the raw API response")
    status.set_defaults(run=_status)

    stop = commands.add_parser("stop", help="cancel the session while it is queueing")
    stop.set_defaults(run=_stop)
    return parser


def _daemon(config: Config, args: argparse.Namespace) -> None:
    from autoq import desktop, launch_agent
    from autoq.api import create_app

    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s %(message)s",
        stream=sys.stderr,
    )
    # Bind before the app starts, so a second daemon fails before it touches the history.
    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        sock.bind((API_HOST, config.api.port))
    except OSError as exc:
        _fail(
            f"cannot listen on {API_HOST}:{config.api.port} ({exc.strerror});"
            " is another daemon running?",
            code=2,
        )
    if launch_agent.running_as_agent():
        desktop.request_permissions()
    else:
        logging.getLogger(__name__).warning(
            "not running as the macOS service: while Dota is in front, macOS may slow this"
            " process down several times; see `autoq install-agent`"
        )
    server = uvicorn.Server(
        uvicorn.Config(create_app(config), log_level="info", timeout_graceful_shutdown=3)
    )
    server.run(sockets=[sock])


def _install_agent(config: Config, args: argparse.Namespace) -> None:
    from autoq import launch_agent

    try:
        launch_agent.install(args.config)
    except OSError as exc:
        _fail(str(exc), code=1)
    print(f"the daemon runs as {launch_agent.LABEL}; log: {launch_agent.LOG}")
    print(
        "If macOS asks, allow Python under Screen Recording and Accessibility, then run this again."
    )


def _uninstall_agent(config: Config, args: argparse.Namespace) -> None:
    from autoq import launch_agent

    launch_agent.uninstall()
    print(f"removed {launch_agent.LABEL}")


def _start(config: Config, args: argparse.Namespace) -> None:
    body: dict[str, Any] = {"preset": args.preset, "source": _absolute_source(args.source)}
    if args.heroes is not None:
        body["hero_list"] = [hero.strip() for hero in args.heroes.split(",") if hero.strip()]
    if args.roles is not None:
        body["roles"] = [role.strip() for role in args.roles.split(",") if role.strip()]
    if args.pick_timing is not None:
        body["pick_timing"] = args.pick_timing
    if args.rehearsal:
        body["rehearsal"] = True
    session = _request(config, "POST", "/session", json=body)
    rehearsal = ", rehearsal" if session["rehearsal"] else ""
    print(f"started session {session['id']} ({session['preset']}{rehearsal}): {session['state']}")


def _health(config: Config, args: argparse.Namespace) -> None:
    health = _request(config, "GET", "/health")
    print(f"{health['status']}: version {health['version']}, state {health['state']}")
    for name in health["missing_permissions"]:
        print(f"  missing permission: {name}")


def _status(config: Config, args: argparse.Namespace) -> None:
    status = _request(config, "GET", "/session")
    if args.json:
        print(json.dumps(status, indent=2))
        return
    print(f"state: {status['state']}")
    session = status["session"]
    if session is None:
        return
    ended = f", {session['outcome']}" if session["outcome"] else ""
    rehearsal = ", rehearsal" if session["rehearsal"] else ""
    print(f"session {session['id']} {session['preset']} ({session['mode']}{rehearsal}{ended})")
    for t in session["transitions"]:
        at = datetime.fromisoformat(t["at"]).astimezone().strftime("%H:%M:%S.%f")[:-3]
        frame = f"  {t['frame']}" if t["frame"] else ""
        print(f"  {at}  {t['from_state']} -> {t['to_state']}  {t['trigger']}{frame}")
        if t["detail"]:
            print(f"      {t['detail']}")


def _stop(config: Config, args: argparse.Namespace) -> None:
    session = _request(config, "POST", "/session/cancel", timeout=60)
    print(f"cancelled session {session['id']}")


def _absolute_source(spec: str) -> str:
    """The daemon has its own working directory, so a relative path is resolved here."""
    kind, _, argument = spec.partition(":")
    if kind in ("replay", "live") and argument:
        return f"{kind}:{Path(argument).expanduser().resolve()}"
    return spec


def _request(config: Config, method: str, path: str, *, timeout: float = 10, **kwargs: Any) -> Any:
    base_url = f"http://{API_HOST}:{config.api.port}"
    headers = {"Authorization": f"Bearer {config.api.token}"}
    try:
        response = httpx.request(
            method, base_url + path, headers=headers, timeout=timeout, **kwargs
        )
    except httpx.TransportError:
        _fail(f"the daemon is not answering on {base_url}; start it with `autoq daemon`", code=2)
    if response.is_error:
        detail = response.json().get("detail", response.text)
        _fail(f"{response.status_code}: {detail}", code=1)
    return response.json()


def _fail(message: str, code: int) -> NoReturn:
    print(f"autoq: {message}", file=sys.stderr)
    sys.exit(code)
