"""Progress state, in one SQLite file.

SQLite rather than JSON because a lab can be interrupted mid-write by a crash or
a reboot, and because "what is due" should be a query rather than a full-file load.
`nc export` writes a plain JSON snapshot so the database is never the only copy.
"""

from __future__ import annotations

import json
import sqlite3
import time
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path

SCHEMA_VERSION = 1

SCHEMA = """
CREATE TABLE IF NOT EXISTS kv (
    k TEXT PRIMARY KEY,
    v TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS modules (
    id           TEXT PRIMARY KEY,
    state        TEXT NOT NULL DEFAULT 'locked',
    unlocked_at  REAL,
    started_at   REAL,
    mastered_at  REAL
);
CREATE TABLE IF NOT EXISTS attempts (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    item_id     TEXT NOT NULL,
    module      TEXT NOT NULL,
    ts          REAL NOT NULL,
    ok          INTEGER NOT NULL,
    elapsed_ms  INTEGER NOT NULL DEFAULT 0,
    hint_level  INTEGER NOT NULL DEFAULT 0,
    score       REAL NOT NULL DEFAULT 0,
    seed        TEXT DEFAULT '',
    response    TEXT DEFAULT '',
    hypothesis  TEXT DEFAULT ''
);
CREATE INDEX IF NOT EXISTS attempts_item ON attempts(item_id, ts);
CREATE TABLE IF NOT EXISTS reveals (
    id       INTEGER PRIMARY KEY AUTOINCREMENT,
    item_id  TEXT NOT NULL,
    level    INTEGER NOT NULL,
    ts       REAL NOT NULL,
    elapsed_ms INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS labs (
    lab_id     TEXT PRIMARY KEY,
    module     TEXT NOT NULL,
    seed       TEXT DEFAULT '',
    state      TEXT NOT NULL DEFAULT 'new',
    score      REAL NOT NULL DEFAULT 0,
    hint_level INTEGER NOT NULL DEFAULT 0,
    attempts   INTEGER NOT NULL DEFAULT 0,
    last_run   REAL,
    passed_at  REAL,
    clean_pass INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS runs (
    run_id    TEXT PRIMARY KEY,
    lab_id    TEXT NOT NULL,
    prefix    TEXT NOT NULL,
    started   REAL NOT NULL,
    closed    REAL
);
CREATE TABLE IF NOT EXISTS days (
    date        TEXT PRIMARY KEY,
    minutes     REAL NOT NULL DEFAULT 0,
    items_done  INTEGER NOT NULL DEFAULT 0,
    labs_done   INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS drill_queue (
    item_id  TEXT PRIMARY KEY,
    module   TEXT NOT NULL,
    reason   TEXT NOT NULL DEFAULT 'missed',
    added_at REAL NOT NULL,
    misses   INTEGER NOT NULL DEFAULT 1
);
"""


@dataclass
class ModuleProgress:
    id: str
    state: str = "locked"
    items_total: int = 0
    items_ok: int = 0
    labs_total: int = 0
    labs_passed: int = 0

    @property
    def done(self) -> bool:
        return self.state == "mastered"


class State:
    def __init__(self, path: Path):
        self.path = Path(path)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        # check_same_thread=False because lab work runs off the UI thread: bringing
        # a topology up takes docker time and cannot block the interface.
        self.db = sqlite3.connect(str(self.path), isolation_level=None,
                                  check_same_thread=False)
        self.db.row_factory = sqlite3.Row
        self.db.execute("PRAGMA journal_mode=WAL")
        self.db.execute("PRAGMA foreign_keys=ON")
        self.db.executescript(SCHEMA)
        self.set_kv("schema_version", str(SCHEMA_VERSION))

    def close(self) -> None:
        self.db.close()

    @contextmanager
    def tx(self):
        self.db.execute("BEGIN")
        try:
            yield self.db
            self.db.execute("COMMIT")
        except Exception:
            self.db.execute("ROLLBACK")
            raise

    # ---- kv ---------------------------------------------------------------

    def set_kv(self, key: str, value: str) -> None:
        self.db.execute(
            "INSERT INTO kv(k,v) VALUES(?,?) ON CONFLICT(k) DO UPDATE SET v=excluded.v",
            (key, value),
        )

    def get_kv(self, key: str, default: str = "") -> str:
        row = self.db.execute("SELECT v FROM kv WHERE k=?", (key,)).fetchone()
        return row["v"] if row else default

    # ---- attempts ---------------------------------------------------------

    def record_attempt(self, item_id: str, module: str, ok: bool, elapsed_ms: int,
                       hint_level: int, score: float, seed: str = "",
                       response: str = "", hypothesis: str = "") -> None:
        self.db.execute(
            "INSERT INTO attempts(item_id,module,ts,ok,elapsed_ms,hint_level,score,seed,"
            "response,hypothesis) VALUES(?,?,?,?,?,?,?,?,?,?)",
            (item_id, module, time.time(), int(ok), elapsed_ms, hint_level, score,
             seed, response[:2000], hypothesis[:500]),
        )
        self._bump_day(items=1)
        # An item answered wrong, or leaned on past hint 1, goes into the drill queue.
        if not ok or hint_level >= 2:
            reason = "missed" if not ok else "hinted"
            self.db.execute(
                "INSERT INTO drill_queue(item_id,module,reason,added_at,misses) "
                "VALUES(?,?,?,?,1) ON CONFLICT(item_id) DO UPDATE SET "
                "misses=misses+1, reason=excluded.reason, added_at=excluded.added_at",
                (item_id, module, reason, time.time()),
            )
        elif ok and hint_level <= 1:
            # A clean solve clears it from the queue.
            self.db.execute("DELETE FROM drill_queue WHERE item_id=?", (item_id,))

    def record_reveal(self, item_id: str, level: int, elapsed_ms: int = 0) -> None:
        self.db.execute(
            "INSERT INTO reveals(item_id,level,ts,elapsed_ms) VALUES(?,?,?,?)",
            (item_id, level, time.time(), elapsed_ms),
        )

    def item_status(self, item_id: str) -> dict:
        row = self.db.execute(
            "SELECT ok, hint_level, score, ts FROM attempts WHERE item_id=? "
            "ORDER BY ts DESC LIMIT 1", (item_id,)
        ).fetchone()
        if not row:
            return {"seen": False, "ok": False, "hint_level": 0, "score": 0.0}
        return {"seen": True, "ok": bool(row["ok"]), "hint_level": row["hint_level"],
                "score": row["score"], "ts": row["ts"]}

    # ---- labs -------------------------------------------------------------

    def lab_status(self, lab_id: str) -> dict:
        row = self.db.execute("SELECT * FROM labs WHERE lab_id=?", (lab_id,)).fetchone()
        if not row:
            return {"state": "new", "score": 0.0, "attempts": 0, "hint_level": 0,
                    "clean_pass": False, "passed": False}
        return {"state": row["state"], "score": row["score"], "attempts": row["attempts"],
                "hint_level": row["hint_level"], "clean_pass": bool(row["clean_pass"]),
                "passed": row["state"] == "passed"}

    def record_lab(self, lab_id: str, module: str, score: float, passed: bool,
                   hint_level: int, seed: str = "") -> None:
        now = time.time()
        clean = 1 if (passed and hint_level == 0) else 0
        self.db.execute(
            "INSERT INTO labs(lab_id,module,seed,state,score,hint_level,attempts,last_run,"
            "passed_at,clean_pass) VALUES(?,?,?,?,?,?,1,?,?,?) "
            "ON CONFLICT(lab_id) DO UPDATE SET "
            "  state=excluded.state,"
            "  score=MAX(labs.score, excluded.score),"
            "  hint_level=MAX(labs.hint_level, excluded.hint_level),"
            "  attempts=labs.attempts+1,"
            "  last_run=excluded.last_run,"
            "  passed_at=COALESCE(labs.passed_at, excluded.passed_at),"
            "  clean_pass=MAX(labs.clean_pass, excluded.clean_pass)",
            (lab_id, module, seed, "passed" if passed else "attempted", score,
             hint_level, now, now if passed else None, clean),
        )
        if passed:
            self._bump_day(labs=1)

    # ---- runs -------------------------------------------------------------

    def open_run(self, run_id: str, lab_id: str, prefix: str) -> None:
        self.db.execute(
            "INSERT OR REPLACE INTO runs(run_id,lab_id,prefix,started,closed) "
            "VALUES(?,?,?,?,NULL)", (run_id, lab_id, prefix, time.time()))

    def close_run(self, run_id: str) -> None:
        self.db.execute("UPDATE runs SET closed=? WHERE run_id=?", (time.time(), run_id))

    def open_runs(self) -> list[dict]:
        rows = self.db.execute("SELECT * FROM runs WHERE closed IS NULL").fetchall()
        return [dict(r) for r in rows]

    def open_run_ids(self) -> set[str]:
        return {r["run_id"] for r in self.open_runs()}

    # ---- modules ----------------------------------------------------------

    def set_module_state(self, module_id: str, state: str) -> None:
        now = time.time()
        col = {"unlocked": "unlocked_at", "started": "started_at",
               "mastered": "mastered_at"}.get(state)
        self.db.execute(
            "INSERT INTO modules(id,state) VALUES(?,?) "
            "ON CONFLICT(id) DO UPDATE SET state=excluded.state", (module_id, state))
        if col:
            self.db.execute(
                f"UPDATE modules SET {col}=COALESCE({col},?) WHERE id=?", (now, module_id))

    def module_state(self, module_id: str) -> str:
        row = self.db.execute("SELECT state FROM modules WHERE id=?", (module_id,)).fetchone()
        return row["state"] if row else "locked"

    # ---- drill ------------------------------------------------------------

    def drill_items(self, limit: int = 20) -> list[dict]:
        rows = self.db.execute(
            "SELECT * FROM drill_queue ORDER BY misses DESC, added_at ASC LIMIT ?",
            (limit,)).fetchall()
        return [dict(r) for r in rows]

    def drill_count(self) -> int:
        row = self.db.execute("SELECT COUNT(*) AS n FROM drill_queue").fetchone()
        return int(row["n"])

    def clear_drill(self, item_id: str) -> None:
        self.db.execute("DELETE FROM drill_queue WHERE item_id=?", (item_id,))

    # ---- time -------------------------------------------------------------

    def _bump_day(self, minutes: float = 0.0, items: int = 0, labs: int = 0) -> None:
        today = time.strftime("%Y-%m-%d")
        self.db.execute(
            "INSERT INTO days(date,minutes,items_done,labs_done) VALUES(?,?,?,?) "
            "ON CONFLICT(date) DO UPDATE SET minutes=days.minutes+excluded.minutes, "
            "items_done=days.items_done+excluded.items_done, "
            "labs_done=days.labs_done+excluded.labs_done",
            (today, minutes, items, labs))

    def add_minutes(self, minutes: float) -> None:
        self._bump_day(minutes=minutes)

    def total_minutes(self) -> float:
        row = self.db.execute("SELECT COALESCE(SUM(minutes),0) AS m FROM days").fetchone()
        return float(row["m"])

    def stats(self) -> dict:
        def scalar(sql: str, default=0):
            row = self.db.execute(sql).fetchone()
            return list(row)[0] if row else default
        return {
            "minutes": self.total_minutes(),
            "attempts": scalar("SELECT COUNT(*) FROM attempts"),
            "correct": scalar("SELECT COUNT(*) FROM attempts WHERE ok=1"),
            "labs_passed": scalar("SELECT COUNT(*) FROM labs WHERE state='passed'"),
            "labs_clean": scalar("SELECT COUNT(*) FROM labs WHERE clean_pass=1"),
            "reveals": scalar("SELECT COUNT(*) FROM reveals"),
            "drill_due": self.drill_count(),
        }

    def export(self) -> dict:
        out: dict = {"schema_version": SCHEMA_VERSION, "exported_at": time.time()}
        for table in ("kv", "modules", "attempts", "reveals", "labs", "days", "drill_queue"):
            rows = self.db.execute(f"SELECT * FROM {table}").fetchall()
            out[table] = [dict(r) for r in rows]
        return out

    def export_json(self, path: Path) -> Path:
        path = Path(path)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(self.export(), indent=2))
        return path
