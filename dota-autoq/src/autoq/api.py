"""Session API: the local HTTP interface for the CLI and the multi-app (ADR 0002)."""

import asyncio
import secrets
from collections.abc import AsyncIterator, Callable
from contextlib import asynccontextmanager
from dataclasses import asdict
from datetime import datetime
from importlib.metadata import version
from typing import Annotated, Self

from fastapi import Depends, FastAPI, HTTPException, Request, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from fastapi.sse import EventSourceResponse, ServerSentEvent
from pydantic import BaseModel, ConfigDict

from autoq.actuation import ActionNotConfirmed
from autoq.clock import Clock
from autoq.config import Config, UnknownPreset
from autoq.daemon import Daemon
from autoq.heroes import UnknownHero
from autoq.orchestrator import CancelRefused, NoActiveSession, SessionAlreadyRunning
from autoq.perception.replay import FrameSourceError
from autoq.session import (
    Mode,
    Outcome,
    PickTiming,
    Role,
    SessionRecord,
    SessionState,
    Transition,
)


class StartIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    preset: str
    source: str
    hero_list: list[str] | None = None
    pick_timing: PickTiming | None = None
    rehearsal: bool = False
    roles: list[Role] | None = None
    """Ranked only; an empty list leaves the roles as they are ticked in Dota."""


class TransitionOut(BaseModel):
    session_id: str
    seq: int
    from_state: SessionState
    to_state: SessionState
    at: datetime
    trigger: str
    frame: str | None
    detail: str | None

    @classmethod
    def of(cls, transition: Transition) -> Self:
        return cls(**asdict(transition))


class SessionOut(BaseModel):
    id: str
    preset: str
    mode: Mode
    hero_list: list[str]
    pick_timing: PickTiming
    source: str
    rehearsal: bool
    roles: list[Role]
    state: SessionState
    started_at: datetime
    ended_at: datetime | None
    outcome: Outcome | None
    transitions: list[TransitionOut]

    @classmethod
    def of(cls, record: SessionRecord) -> Self:
        return cls(
            id=record.id,
            preset=record.settings.preset,
            mode=record.settings.mode,
            hero_list=list(record.settings.hero_list),
            pick_timing=record.settings.pick_timing,
            source=record.settings.source,
            rehearsal=record.settings.rehearsal,
            roles=list(record.settings.roles),
            state=record.state,
            started_at=record.started_at,
            ended_at=record.ended_at,
            outcome=record.outcome,
            transitions=[TransitionOut.of(t) for t in record.transitions],
        )


class StatusOut(BaseModel):
    state: SessionState
    session: SessionOut | None


class HealthOut(BaseModel):
    status: str
    version: str
    state: SessionState
    missing_permissions: list[str]
    """macOS permissions a live session needs and the daemon lacks, by their Settings names."""


_bearer = HTTPBearer(auto_error=False)


def _daemon(request: Request) -> Daemon:
    daemon: Daemon = request.app.state.daemon
    return daemon


def _require_token(
    request: Request,
    credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(_bearer)],
) -> None:
    expected: str = request.app.state.config.api.token
    if credentials is None or not secrets.compare_digest(
        credentials.credentials.encode(), expected.encode()
    ):
        raise HTTPException(
            status.HTTP_401_UNAUTHORIZED,
            "missing or wrong bearer token",
            headers={"WWW-Authenticate": "Bearer"},
        )


async def _subscription(request: Request) -> AsyncIterator[asyncio.Queue[Transition]]:
    """Subscribe before the response starts, so no transition after connect is missed."""
    bus = _daemon(request).bus
    queue = bus.subscribe()
    try:
        yield queue
    finally:
        bus.unsubscribe(queue)


DaemonDep = Annotated[Daemon, Depends(_daemon)]


def create_app(
    config: Config,
    clock: Clock | None = None,
    permissions: Callable[[], list[str]] | None = None,
) -> FastAPI:
    """The API app; `permissions` lists missing macOS permissions (the real check by default)."""

    @asynccontextmanager
    async def lifespan(app: FastAPI) -> AsyncIterator[None]:
        daemon = Daemon(config, clock, permissions)
        app.state.daemon = daemon
        try:
            yield
        finally:
            await daemon.close()

    app = FastAPI(title="dota-autoq", lifespan=lifespan, dependencies=[Depends(_require_token)])
    app.state.config = config

    @app.get("/health")
    async def health(daemon: DaemonDep) -> HealthOut:
        missing = daemon.missing_permissions()
        return HealthOut(
            status="degraded" if missing else "ok",
            version=version("dota-autoq"),
            state=daemon.orchestrator.state,
            missing_permissions=missing,
        )

    @app.post("/session", status_code=status.HTTP_201_CREATED)
    async def start_session(body: StartIn, daemon: DaemonDep) -> SessionOut:
        try:
            record = await daemon.start_session(
                body.preset,
                source=body.source,
                hero_list=body.hero_list,
                pick_timing=body.pick_timing,
                rehearsal=body.rehearsal,
                roles=body.roles,
            )
        except SessionAlreadyRunning as exc:
            raise HTTPException(status.HTTP_409_CONFLICT, str(exc)) from exc
        except (UnknownPreset, UnknownHero, FrameSourceError) as exc:
            raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, str(exc)) from exc
        return SessionOut.of(record)

    @app.get("/session")
    async def current_session(daemon: DaemonDep) -> StatusOut:
        state, record = daemon.status()
        return StatusOut(state=state, session=SessionOut.of(record) if record else None)

    @app.post("/session/cancel")
    async def cancel_session(daemon: DaemonDep) -> SessionOut:
        try:
            record = await daemon.cancel_session()
        except NoActiveSession as exc:
            raise HTTPException(status.HTTP_404_NOT_FOUND, str(exc)) from exc
        except CancelRefused as exc:
            raise HTTPException(status.HTTP_409_CONFLICT, str(exc)) from exc
        except ActionNotConfirmed as exc:
            detail = f"the search was not cancelled, the session goes on: {exc}"
            raise HTTPException(status.HTTP_409_CONFLICT, detail) from exc
        return SessionOut.of(record)

    @app.get("/events", response_class=EventSourceResponse)
    async def events(
        queue: Annotated[asyncio.Queue[Transition], Depends(_subscription)],
    ) -> AsyncIterator[ServerSentEvent]:
        while True:
            transition = await queue.get()
            yield ServerSentEvent(
                event="transition",
                id=f"{transition.session_id}:{transition.seq}",
                data=TransitionOut.of(transition),
            )

    return app
