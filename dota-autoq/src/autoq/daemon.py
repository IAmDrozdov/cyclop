"""The daemon: wires config, history, events and the orchestrator, and opens frame sources."""

import asyncio
from collections.abc import Callable, Sequence
from datetime import datetime
from pathlib import Path

from autoq.actuation import Actuation, DryRunActuation
from autoq.clock import Clock, SystemClock
from autoq.config import Config
from autoq.events import EventBus
from autoq.history import HistoryStore
from autoq.orchestrator import Orchestrator, SessionAlreadyRunning
from autoq.perception import Perception
from autoq.perception.replay import FrameSourceError, open_replay
from autoq.session import Outcome, PickTiming, Role, SessionRecord, SessionSettings, SessionState


def real_missing_permissions() -> list[str]:
    from autoq.desktop import missing_permissions

    return missing_permissions()


class Daemon:
    def __init__(
        self,
        config: Config,
        clock: Clock | None = None,
        permissions: Callable[[], list[str]] | None = None,
    ) -> None:
        self.config = config
        self.clock = clock or SystemClock()
        self.missing_permissions = permissions or real_missing_permissions
        self.history = HistoryStore(config.history_path)
        self.history.close_unfinished(Outcome.INTERRUPTED, self.clock.now())
        self.bus = EventBus()
        self.orchestrator = Orchestrator(
            history=self.history,
            bus=self.bus,
            clock=self.clock,
            look_interval=config.capture.look_interval_s,
            confirm_interval=config.capture.confirm_interval_s,
            max_queue=config.max_queue_min * 60,
        )

    async def start_session(
        self,
        preset: str,
        *,
        source: str,
        hero_list: Sequence[str] | None = None,
        pick_timing: PickTiming | None = None,
        rehearsal: bool = False,
        roles: Sequence[Role] | None = None,
    ) -> SessionRecord:
        running = self.orchestrator.session_id
        if running is not None:  # before opening the source: a busy daemon answers 409, not 422
            raise SessionAlreadyRunning(running)
        settings = self.config.session_settings(
            preset,
            source=source,
            hero_list=hero_list,
            pick_timing=pick_timing,
            rehearsal=rehearsal,
            roles=roles,
        )
        perception, actuation = await self._open_source(settings)
        session_id = await self.orchestrator.start(settings, perception, actuation)
        return self._session(session_id)

    async def cancel_session(self) -> SessionRecord:
        session_id = self.orchestrator.session_id
        await self.orchestrator.cancel()
        assert session_id is not None  # cancel() raises NoActiveSession otherwise
        return self._session(session_id)

    def status(self) -> tuple[SessionState, SessionRecord | None]:
        """The orchestrator state and the running session, or the last one."""
        return self.orchestrator.state, self.history.latest_session()

    async def close(self) -> None:
        await self.orchestrator.shutdown()
        self.history.close()

    async def _open_source(self, settings: SessionSettings) -> tuple[Perception, Actuation]:
        """`replay:<dir>` pairs with dry-run input; `live[:<frames dir>]` with real input."""
        kind, _, argument = settings.source.partition(":")
        if kind == "replay" and argument:
            return open_replay(_absolute(argument, "replay"), self.config.display_profile), (
                DryRunActuation()
            )
        if kind == "live":
            return await self._open_live(argument)
        raise FrameSourceError(
            f"unsupported frame source {settings.source!r};"
            " use replay:<absolute dir>, live or live:<absolute frames dir>"
        )

    async def _open_live(self, argument: str) -> tuple[Perception, Actuation]:
        missing = self.missing_permissions()
        if missing:
            raise FrameSourceError(
                f"missing macOS permission: {', '.join(missing)}; enable the app that runs"
                " the daemon in System Settings > Privacy & Security"
            )
        from autoq.actuation import LiveActuation
        from autoq.desktop import MacDesktop
        from autoq.perception.live import LiveFrameSource
        from autoq.perception.recorder import FrameRecorder
        from autoq.perception.replay import FramePerception, classifier_for
        from autoq.perception.vision import VisionTextReader

        frames = _absolute(argument, "live") if argument else self.config.capture.frames_dir
        profile = self.config.display_profile
        reader = VisionTextReader()
        await asyncio.to_thread(reader.warm_up)
        recorder = FrameRecorder(frames / datetime.now().strftime("%Y%m%d-%H%M%S"), profile)
        perception = FramePerception(LiveFrameSource(), classifier_for(profile, reader), recorder)
        actuation = LiveActuation(
            perception,
            self.clock,
            MacDesktop(),
            confirm_interval=self.config.capture.confirm_interval_s,
        )
        return perception, actuation

    def _session(self, session_id: str) -> SessionRecord:
        record = self.history.session(session_id)
        if record is None:
            raise LookupError(f"session {session_id} is missing from history")
        return record


def _absolute(argument: str, kind: str) -> Path:
    directory = Path(argument)
    if not directory.is_absolute():
        raise FrameSourceError(f"{kind} directory {argument!r} must be an absolute path")
    return directory
