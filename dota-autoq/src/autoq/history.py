"""History store: sessions and their transitions in SQLite."""

import json
import sqlite3
from datetime import datetime
from pathlib import Path

from autoq.session import (
    Mode,
    Outcome,
    PickTiming,
    Role,
    SessionRecord,
    SessionSettings,
    SessionState,
    Transition,
)

_SCHEMA = """
CREATE TABLE sessions (
    id TEXT PRIMARY KEY,
    preset TEXT NOT NULL,
    mode TEXT NOT NULL,
    hero_list TEXT NOT NULL,
    pick_timing TEXT NOT NULL,
    source TEXT NOT NULL,
    started_at TEXT NOT NULL,
    ended_at TEXT,
    outcome TEXT,
    rehearsal INTEGER NOT NULL DEFAULT 0,
    roles TEXT NOT NULL DEFAULT '[]'
);
CREATE TABLE transitions (
    session_id TEXT NOT NULL REFERENCES sessions(id),
    seq INTEGER NOT NULL,
    from_state TEXT NOT NULL,
    to_state TEXT NOT NULL,
    at TEXT NOT NULL,
    trigger TEXT NOT NULL,
    frame TEXT,
    detail TEXT,
    PRIMARY KEY (session_id, seq)
);
"""
_SCHEMA_VERSION = 3
_MIGRATIONS = {
    1: """
ALTER TABLE sessions ADD COLUMN rehearsal INTEGER NOT NULL DEFAULT 0;
ALTER TABLE transitions ADD COLUMN detail TEXT;
""",
    2: "ALTER TABLE sessions ADD COLUMN roles TEXT NOT NULL DEFAULT '[]';",
}
"""Scripts that move a database from the keyed version to the next."""


_SELECT_SESSION = (
    "SELECT id, preset, mode, hero_list, pick_timing, source, started_at, ended_at, outcome,"
    " rehearsal, roles FROM sessions"
)


class HistoryStore:
    def __init__(self, path: Path) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        self._db = sqlite3.connect(path, isolation_level=None)
        self._db.execute("PRAGMA foreign_keys = ON")
        (version,) = self._db.execute("PRAGMA user_version").fetchone()
        if version == 0:
            self._db.executescript(_SCHEMA)
            version = _SCHEMA_VERSION
        while version in _MIGRATIONS:
            self._db.executescript(_MIGRATIONS[version])
            version += 1
        if version != _SCHEMA_VERSION:
            raise RuntimeError(f"{path}: unsupported history schema version {version}")
        self._db.execute(f"PRAGMA user_version = {_SCHEMA_VERSION}")

    def close(self) -> None:
        self._db.close()

    def create_session(
        self, session_id: str, settings: SessionSettings, started_at: datetime
    ) -> None:
        self._db.execute(
            "INSERT INTO sessions"
            " (id, preset, mode, hero_list, pick_timing, source, started_at, rehearsal, roles)"
            " VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (
                session_id,
                settings.preset,
                settings.mode,
                json.dumps(list(settings.hero_list)),
                settings.pick_timing,
                settings.source,
                started_at.isoformat(),
                int(settings.rehearsal),
                json.dumps(list(settings.roles)),
            ),
        )

    def record_transition(self, t: Transition) -> None:
        self._db.execute(
            "INSERT INTO transitions"
            " (session_id, seq, from_state, to_state, at, trigger, frame, detail)"
            " VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
            (
                t.session_id,
                t.seq,
                t.from_state,
                t.to_state,
                t.at.isoformat(),
                t.trigger,
                t.frame,
                t.detail,
            ),
        )

    def end_session(self, session_id: str, outcome: Outcome, ended_at: datetime) -> None:
        self._db.execute(
            "UPDATE sessions SET outcome = ?, ended_at = ? WHERE id = ?",
            (outcome, ended_at.isoformat(), session_id),
        )

    def close_unfinished(self, outcome: Outcome, ended_at: datetime) -> int:
        """End sessions left open by a daemon that stopped mid-session."""
        cursor = self._db.execute(
            "UPDATE sessions SET outcome = ?, ended_at = ? WHERE outcome IS NULL",
            (outcome, ended_at.isoformat()),
        )
        return cursor.rowcount

    def session(self, session_id: str) -> SessionRecord | None:
        row = self._db.execute(f"{_SELECT_SESSION} WHERE id = ?", (session_id,)).fetchone()
        return self._record(row) if row else None

    def latest_session(self) -> SessionRecord | None:
        row = self._db.execute(f"{_SELECT_SESSION} ORDER BY rowid DESC LIMIT 1").fetchone()
        return self._record(row) if row else None

    def _record(self, row: tuple[str, ...]) -> SessionRecord:
        (session_id, preset, mode, hero_list, pick_timing, source, started, ended, outcome,
         rehearsal, roles) = row  # fmt: skip
        rows = self._db.execute(
            "SELECT seq, from_state, to_state, at, trigger, frame, detail FROM transitions"
            " WHERE session_id = ? ORDER BY seq",
            (session_id,),
        ).fetchall()
        return SessionRecord(
            id=session_id,
            settings=SessionSettings(
                preset=preset,
                mode=Mode(mode),
                hero_list=tuple(json.loads(hero_list)),
                pick_timing=PickTiming(pick_timing),
                source=source,
                rehearsal=bool(rehearsal),
                roles=tuple(Role(role) for role in json.loads(roles)),
            ),
            started_at=datetime.fromisoformat(started),
            ended_at=datetime.fromisoformat(ended) if ended else None,
            outcome=Outcome(outcome) if outcome else None,
            transitions=tuple(
                Transition(
                    session_id=session_id,
                    seq=seq,
                    from_state=SessionState(from_state),
                    to_state=SessionState(to_state),
                    at=datetime.fromisoformat(at),
                    trigger=trigger,
                    frame=frame,
                    detail=detail,
                )
                for seq, from_state, to_state, at, trigger, frame, detail in rows
            ),
        )
