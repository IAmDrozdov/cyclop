"""Runs the daemon's HTTP API on a real local socket for contract tests."""

import socket
import threading
import time
from collections.abc import Callable, Iterator
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path

import httpx
import uvicorn

from autoq.api import create_app
from autoq.config import load_config

TOKEN = "test-token-0123456789abcdef"


def write_config(directory: Path, port: int = 8765) -> Path:
    path = directory / "config.toml"
    path.write_text(
        'display_profile = "macbook_builtin_2x"\n'
        'history_path = "history.sqlite3"\n'
        f'[api]\nport = {port}\ntoken = "{TOKEN}"\n'
        "[capture]\nlook_interval_s = 0.02\nconfirm_interval_s = 0.02\n"
    )
    return path


@dataclass(frozen=True)
class RunningDaemon:
    base_url: str

    def client(self) -> httpx.Client:
        return httpx.Client(
            base_url=self.base_url,
            headers={"Authorization": f"Bearer {TOKEN}"},
            timeout=5,
        )


def no_missing_permissions() -> list[str]:
    return []


@contextmanager
def run_daemon(
    directory: Path, permissions: Callable[[], list[str]] = no_missing_permissions
) -> Iterator[RunningDaemon]:
    """The daemon on a free port; `permissions` stands in for the macOS permission check."""
    config = load_config(write_config(directory))
    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    sock.bind(("127.0.0.1", 0))
    port = sock.getsockname()[1]
    app = create_app(config, permissions=permissions)
    server = uvicorn.Server(uvicorn.Config(app, log_level="warning", timeout_graceful_shutdown=1))
    thread = threading.Thread(target=server.run, kwargs={"sockets": [sock]}, daemon=True)
    thread.start()
    deadline = time.monotonic() + 10
    while not server.started:
        if not thread.is_alive() or time.monotonic() > deadline:
            raise RuntimeError("daemon did not start")
        time.sleep(0.01)
    try:
        yield RunningDaemon(f"http://127.0.0.1:{port}")
    finally:
        server.should_exit = True
        thread.join(10)
        sock.close()
