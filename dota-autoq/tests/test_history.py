"""History schema: a database from an older version is migrated in place."""

import sqlite3
from pathlib import Path

from autoq.history import HistoryStore
from autoq.session import SessionState


def test_a_version_1_database_gains_rehearsal_detail_and_roles(tmp_path: Path) -> None:
    path = tmp_path / "history.sqlite3"
    db = sqlite3.connect(path)
    db.executescript(
        """
        CREATE TABLE sessions (id TEXT PRIMARY KEY, preset TEXT NOT NULL, mode TEXT NOT NULL,
            hero_list TEXT NOT NULL, pick_timing TEXT NOT NULL, source TEXT NOT NULL,
            started_at TEXT NOT NULL, ended_at TEXT, outcome TEXT);
        CREATE TABLE transitions (session_id TEXT NOT NULL REFERENCES sessions(id),
            seq INTEGER NOT NULL, from_state TEXT NOT NULL, to_state TEXT NOT NULL,
            at TEXT NOT NULL, trigger TEXT NOT NULL, frame TEXT, PRIMARY KEY (session_id, seq));
        INSERT INTO sessions VALUES ('old', 'turbo', 'turbo', '[]', 'early', 'replay:/f',
            '2026-12-16T12:00:00+00:00', NULL, NULL);
        INSERT INTO transitions VALUES ('old', 1, 'idle', 'ensure_client',
            '2026-12-16T12:00:00+00:00', 'command:start', NULL);
        PRAGMA user_version = 1;
        """
    )
    db.close()

    store = HistoryStore(path)
    record = store.session("old")

    assert record is not None and record.settings.rehearsal is False
    assert record.settings.roles == ()
    assert record.transitions[0].to_state is SessionState.ENSURE_CLIENT
    assert record.transitions[0].detail is None
    store.close()
    assert sqlite3.connect(path).execute("PRAGMA user_version").fetchone() == (3,)
