"""Teams the organisers have thrown out of the hunt (rule breaking), in any round.

A terminated team can still log in, but only to be told so: every play request is
refused, it is off the TV board, no rival can target it, and it neither wins nor
keeps the others waiting for a winner. Nothing it did is deleted, so an organiser
can bring it back exactly where it was.
"""
from __future__ import annotations

import sqlite3
from datetime import datetime, timezone

from fastapi import HTTPException

MESSAGE = "Your team has been terminated from the hunt by the organisers"


def init_tables(conn: sqlite3.Connection) -> None:
    conn.execute(
        """CREATE TABLE IF NOT EXISTS terminations (
            team_code TEXT PRIMARY KEY REFERENCES teams(code) ON DELETE CASCADE,
            reason    TEXT NOT NULL DEFAULT '',
            at        TEXT NOT NULL)"""
    )


def status(conn: sqlite3.Connection, code: str) -> dict:
    row = conn.execute("SELECT reason, at FROM terminations WHERE team_code = ?", (code,)).fetchone()
    return {"terminated": row is not None, "reason": row["reason"] if row else "", "at": row["at"] if row else None}


def codes(conn: sqlite3.Connection) -> set[str]:
    return {r["team_code"] for r in conn.execute("SELECT team_code FROM terminations")}


def refuse(conn: sqlite3.Connection, code: str) -> None:
    """Stop here (403) if this team is out."""
    if conn.execute("SELECT 1 FROM terminations WHERE team_code = ?", (code,)).fetchone():
        raise HTTPException(403, MESSAGE)


def terminate(conn: sqlite3.Connection, code: str, reason: str = "") -> None:
    """Again on a team that is already out: only the reason changes."""
    conn.execute(
        "INSERT INTO terminations (team_code, reason, at) VALUES (?, ?, ?) "
        "ON CONFLICT(team_code) DO UPDATE SET reason = excluded.reason",
        (code, reason, datetime.now(timezone.utc).isoformat()),
    )


def reinstate(conn: sqlite3.Connection, code: str) -> None:
    conn.execute("DELETE FROM terminations WHERE team_code = ?", (code,))


def clear(conn: sqlite3.Connection) -> None:
    conn.execute("DELETE FROM terminations")
