"""The game clock: real time, minus every minute the organisers paused the game.

Everything a team is timed on (round clocks, question windows, locks, Black
Market effects) reads now() / mono() from here, so all of it stands still while
the game is paused and carries on from the same instant afterwards.

Stored timestamps are in this clock's time, so its offsets are kept in the
database and must never be cleared, not even by an organiser's data reset.
"""
from __future__ import annotations

import sqlite3
import threading
import time
from contextlib import closing
from dataclasses import dataclass, replace
from datetime import datetime, timedelta, timezone
from typing import Callable

EPOCH = datetime(1970, 1, 1, tzinfo=timezone.utc)
MICRO = timedelta(microseconds=1)
# After a resume teams can play at once, but the clocks stand still this much
# longer: devices poll every 2 s, and a question may last only 6.
RESUME_GRACE_S = 2.5


@dataclass(frozen=True)
class State:
    id: int = 0
    paused: bool = False
    kind: str = ""                  # pause | announcement | "" while running
    title: str = ""
    message: str = ""
    wall_offset_us: int = 0         # real UTC minus game UTC, microseconds
    mono_offset: float = 0.0        # time.monotonic() minus the game's, seconds
    past_paused_ms: int = 0         # every pause that is over, each with its grace
    floor_ms: int = 0               # total_paused_ms already given out before this pause
    frozen_wall_us: int = 0         # the game time both clocks (last) stopped at
    frozen_mono: float = 0.0
    began_wall_us: int = 0          # real time this pause began; while running, its grace
    began_mono: float = 0.0
    boot: str = ""                  # the boot began_mono belongs to


FIELDS = tuple(State.__dataclass_fields__)

# _change: one pause/resume at a time, held across its database write.
# _lock: the values below, held for an instant only. Never wait for the database
# while holding _lock: round handlers read the clock inside their transactions.
_change = threading.Lock()
_lock = threading.Lock()
_state = State()
_loaded = False
_hold: tuple[int, float] | None = None      # clocks stopped at (wall us, mono)
_until: float | None = None                 # ... up to this time.monotonic(); None = until resume
_measure: tuple[int, float] = (0, 0.0)      # this pause: (ms so far, at this monotonic)


def _wall_us() -> int:
    return (datetime.now(timezone.utc) - EPOCH) // MICRO


def _boot() -> str:
    """monotonic starts again at every boot; this tells one boot from another."""
    try:
        with open("/proc/sys/kernel/random/boot_id") as f:
            return f.read().strip()
    except OSError:
        return ""


# ------------------------------------------------------------------ clocks
def _held() -> bool:
    return _hold is not None and (_until is None or time.monotonic() < _until)


def now() -> datetime:
    """Game time as an aware UTC datetime."""
    with _lock:
        us = _hold[0] if _held() else _wall_us() - _state.wall_offset_us
    return EPOCH + timedelta(microseconds=us)


def mono() -> float:
    """Game time in seconds, steady: it never jumps when the wall clock is corrected."""
    with _lock:
        return _hold[1] if _held() else time.monotonic() - _state.mono_offset


def is_paused() -> bool:
    return _state.paused


def _paused_ms() -> int:
    ms, since = _measure
    return ms + max(0, int((time.monotonic() - since) * 1000)) if _state.paused else 0


def broadcast() -> dict:
    """What every device polls: is the game paused, and what to show. Memory only."""
    with _lock:
        s, ms = _state, _paused_ms()
    return {"id": s.id, "paused": s.paused, "kind": s.kind, "title": s.title, "message": s.message,
            "paused_ms": ms, "total_paused_ms": max(s.floor_ms, s.past_paused_ms + ms)}


# --------------------------------------------------------------- organiser
def pause(db: Callable[[], sqlite3.Connection], kind: str, title: str = "", message: str = "") -> dict:
    """Stop the clocks and show a message. If already paused, only the message changes."""
    global _state, _hold, _until, _measure
    with _change, closing(db()) as conn:
        conn.execute("BEGIN IMMEDIATE")     # first: no team can be mid-write when the clocks stop
        new = replace(_state, id=_state.id + 1, paused=True, kind=kind, title=title, message=message)
        measure = _measure
        fresh = not _state.paused
        if fresh:
            boot = _boot()
            with _lock:
                # The clocks stop here, before the commit, so nobody can be given
                # a later time than the one that is stored.
                wall, steady = _wall_us(), time.monotonic()
                old = _hold, _until
                # Paused again within the grace: stay at the same instant, and take
                # back the part of the grace that has not passed (this pause covers it).
                unused = _until - steady if _held() else 0.0
                if not _held():
                    _hold = (wall - _state.wall_offset_us, steady - _state.mono_offset)
                _until = None
                hold = _hold
            new = replace(new, past_paused_ms=_state.past_paused_ms - max(0, int(unused * 1000)),
                          floor_ms=_state.past_paused_ms, frozen_wall_us=hold[0], frozen_mono=hold[1],
                          began_wall_us=wall, began_mono=steady, boot=boot)
            measure = (0, steady)
        try:
            _save(conn, new)
            conn.commit()
        except BaseException:
            if fresh:
                with _lock:
                    _hold, _until = old     # not stored: the game goes on
            raise
        with _lock:
            _state, _measure = new, measure
    return broadcast()


def resume(db: Callable[[], sqlite3.Connection]) -> dict:
    """Open the game at once, and let both clocks run on from where they stopped
    after RESUME_GRACE_S. Does nothing if the game is running."""
    global _state, _until
    with _change:
        if _state.paused:
            with closing(db()) as conn:
                conn.execute("BEGIN IMMEDIATE")
                with _lock:
                    ms = _paused_ms()
                wall, steady, old = _wall_us(), time.monotonic(), _state
                new = State(id=old.id + 1,
                            past_paused_ms=old.past_paused_ms + ms + int(RESUME_GRACE_S * 1000),
                            wall_offset_us=wall + int(RESUME_GRACE_S * 1e6) - old.frozen_wall_us,
                            mono_offset=steady + RESUME_GRACE_S - old.frozen_mono,
                            frozen_wall_us=old.frozen_wall_us, frozen_mono=old.frozen_mono,
                            began_wall_us=wall, began_mono=steady, boot=_boot())
                _save(conn, new)
                conn.commit()
                with _lock:
                    _state, _until = new, steady + RESUME_GRACE_S
    return broadcast()


# ----------------------------------------------------------------- storage
def _save(conn: sqlite3.Connection, s: State) -> None:
    conn.execute(f"UPDATE game_clock SET {', '.join(f'{f} = ?' for f in FIELDS)} WHERE one = 1",
                 [getattr(s, f) for f in FIELDS])


def init_tables(conn: sqlite3.Connection) -> None:
    """Create the one-row table and, once per process, load it."""
    global _state, _loaded, _hold, _until, _measure
    conn.execute(
        """CREATE TABLE IF NOT EXISTS game_clock (
            one            INTEGER PRIMARY KEY CHECK (one = 1),
            id             INTEGER NOT NULL DEFAULT 0,
            paused         INTEGER NOT NULL DEFAULT 0,
            kind           TEXT NOT NULL DEFAULT '',
            title          TEXT NOT NULL DEFAULT '',
            message        TEXT NOT NULL DEFAULT '',
            wall_offset_us INTEGER NOT NULL DEFAULT 0,
            mono_offset    REAL NOT NULL DEFAULT 0,
            past_paused_ms INTEGER NOT NULL DEFAULT 0,
            floor_ms       INTEGER NOT NULL DEFAULT 0,
            frozen_wall_us INTEGER NOT NULL DEFAULT 0,
            frozen_mono    REAL NOT NULL DEFAULT 0,
            began_wall_us  INTEGER NOT NULL DEFAULT 0,
            began_mono     REAL NOT NULL DEFAULT 0,
            boot           TEXT NOT NULL DEFAULT '')"""
    )
    if "floor_ms" not in {r[1] for r in conn.execute("PRAGMA table_info(game_clock)")}:
        conn.execute("ALTER TABLE game_clock ADD COLUMN floor_ms INTEGER NOT NULL DEFAULT 0")
    conn.execute("INSERT OR IGNORE INTO game_clock (one) VALUES (1)")
    if _loaded:
        return      # init_db runs again after a full reset; memory is already right
    row = conn.execute(f"SELECT {', '.join(FIELDS)} FROM game_clock WHERE one = 1").fetchone()
    s = State(**dict(zip(FIELDS, tuple(row))))
    s = replace(s, paused=bool(s.paused))
    steady = time.monotonic()
    same_boot = s.boot == _boot() and steady >= s.began_mono
    if same_boot:
        ms = int((steady - s.began_mono) * 1000)
    else:                                   # rebooted during the pause
        ms = max(0, (_wall_us() - s.began_wall_us) // 1000)
    with _lock:
        _state, _loaded = s, True
        in_grace = same_boot and s.id > 0 and steady < s.began_mono + RESUME_GRACE_S
        _hold = (s.frozen_wall_us, s.frozen_mono) if s.paused or in_grace else None
        _until = None if s.paused else s.began_mono + RESUME_GRACE_S
        _measure = (ms, steady) if s.paused else (0, 0.0)
