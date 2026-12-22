"""Cipher Hunt - EST Treasure Hunt 2026 backend.

FastAPI + SQLite. Runs inside WSL (Ubuntu-22.04).
"""
from __future__ import annotations

import hashlib
import hmac
import os
import re
import secrets
import sqlite3
from contextlib import asynccontextmanager, closing
from datetime import datetime, timezone
from pathlib import Path

from fastapi import Depends, FastAPI, Header, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field, field_validator

from . import console, ghost, guardian, keys, market, maze, rapid, sequence, shadow, spot, vault, whisper

DB_PATH = Path(__file__).resolve().parent.parent / "data" / "hunt.db"

# Strict event rules.
MAX_TEAMS = 10                     # 50 players / 5 per team
TEAM_SIZE = 5                      # leader + members, exactly
MEMBERS_REQUIRED = TEAM_SIZE - 1   # members besides the leader

# Organiser key for the admin endpoints (set ADMIN_KEY in the environment).
ADMIN_KEY = os.environ.get("ADMIN_KEY", "Admin@123#")

# Rounds of the hunt. Edit here to change the format.
ROUNDS = [
    (1, "Whisper Chain", "Online · Audio"),
    (2, "Hidden Clue Images", "Online · Visual"),
    (3, "Code Breaker", "Online"),
    (4, "Shifting Maze", "Online · Maze"),
    (5, "Rapid Fire Gauntlet", "Online · Speed"),
    (6, "Shadow Lab", "Online · 3D"),
    (7, "Black Market", "Online · Sabotage"),
    (8, "Ghost Signal", "Offline · QR hunt"),
    (9, "Five Keys", "Online · Team co-op"),
    (10, "The Guardian", "Online · AI finale"),
]
ROUND_STATUSES = ("upcoming", "live", "closed")      # a round, for everyone
PROGRESS_STATUSES = ("pending", "in_progress", "completed")  # a team in a round

GAME_INFO = {
    "name": "Cipher Hunt",
    "edition": "EST Treasure Hunt 2026",
    "tagline": "Crack the clues hidden around the office and inside the app.",
    "modes": ["Physical clues around the office", "Online puzzles in the app"],
    "max_teams": MAX_TEAMS,
    "team_size": TEAM_SIZE,
    "members_required": MEMBERS_REQUIRED,
}

# No 0/O/1/I so codes are easy to read aloud and copy off a screen.
CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
PASSWORD_ALPHABET = "abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789"
PBKDF2_ROUNDS = 200_000


def db() -> sqlite3.Connection:
    conn = sqlite3.connect(DB_PATH, timeout=10)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON")
    return conn


def init_db() -> None:
    DB_PATH.parent.mkdir(parents=True, exist_ok=True)
    with closing(db()) as conn, conn:
        conn.executescript(
            """
            CREATE TABLE IF NOT EXISTS teams (
                code        TEXT PRIMARY KEY,
                name        TEXT NOT NULL UNIQUE COLLATE NOCASE,
                leader      TEXT NOT NULL,
                created_at  TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS team_members (
                id          INTEGER PRIMARY KEY AUTOINCREMENT,
                team_code   TEXT NOT NULL REFERENCES teams(code) ON DELETE CASCADE,
                name        TEXT NOT NULL,
                position    INTEGER NOT NULL
            );
            CREATE TABLE IF NOT EXISTS rounds (
                number      INTEGER PRIMARY KEY,
                name        TEXT NOT NULL,
                kind        TEXT NOT NULL,
                status      TEXT NOT NULL DEFAULT 'upcoming'
            );
            CREATE TABLE IF NOT EXISTS team_rounds (
                team_code   TEXT NOT NULL REFERENCES teams(code) ON DELETE CASCADE,
                round_no    INTEGER NOT NULL REFERENCES rounds(number),
                status      TEXT NOT NULL DEFAULT 'pending',
                score       INTEGER NOT NULL DEFAULT 0,
                finished_at TEXT,
                PRIMARY KEY (team_code, round_no)
            );
            CREATE TABLE IF NOT EXISTS sessions (
                token       TEXT PRIMARY KEY,
                team_code   TEXT NOT NULL REFERENCES teams(code) ON DELETE CASCADE,
                created_at  TEXT NOT NULL
            );
            """
        )
        # Migrate older databases: add login columns.
        cols = {r["name"] for r in conn.execute("PRAGMA table_info(teams)")}
        for col in ("username", "password_salt", "password_hash"):
            if col not in cols:
                conn.execute(f"ALTER TABLE teams ADD COLUMN {col} TEXT")
        conn.execute(
            "CREATE UNIQUE INDEX IF NOT EXISTS teams_username ON teams(username COLLATE NOCASE)"
        )
        for number, name, kind in ROUNDS:
            conn.execute(
                "INSERT INTO rounds (number, name, kind) VALUES (?, ?, ?) "
                "ON CONFLICT(number) DO UPDATE SET name = excluded.name, kind = excluded.kind",
                (number, name, kind),
            )
        whisper.init_tables(conn)
        spot.init_tables(conn)
        vault.init_tables(conn)
        maze.init_tables(conn)
        rapid.init_tables(conn)
        shadow.init_tables(conn)
        market.init_tables(conn)
        ghost.init_tables(conn)
        keys.init_tables(conn)
        guardian.init_tables(conn)
        sequence.init_tables(conn)
        # TESTING ONLY: default login admin / admin (set TEST_ACCOUNT=0 to disable).
        if os.environ.get("TEST_ACCOUNT", "1") != "0" and not conn.execute(
            "SELECT 1 FROM teams WHERE username = 'admin' COLLATE NOCASE"
        ).fetchone():
            code = _new_code(conn)
            conn.execute(
                "INSERT INTO teams (code, name, leader, created_at) VALUES (?, ?, ?, ?)",
                (code, "Admin Test Team", "Admin", datetime.now(timezone.utc).isoformat()),
            )
            _store_password(conn, code, "admin", "admin")
        # TESTING: four visible test teams: test1 to test4.
        # They show on the dashboard, can play any round at any time, and do
        # not count toward the team limit or use up a round's sets.
        if os.environ.get("TEST_ACCOUNT", "1") != "0":
            for user, team_name in (("test1", "Test Team 1"), ("test2", "Test Team 2"), ("test3", "Test Team 3"), ("test4", "Test Team 4")):
                if conn.execute("SELECT 1 FROM teams WHERE username = ? COLLATE NOCASE", (user,)).fetchone():
                    continue
                code = _new_code(conn)
                conn.execute(
                    "INSERT INTO teams (code, name, leader, created_at) VALUES (?, ?, ?, ?)",
                    (code, team_name, team_name, datetime.now(timezone.utc).isoformat()),
                )
                _store_password(conn, code, user, "Admin@123#")
        # Make sure every existing team has a row for every round.
        conn.execute(
            "INSERT OR IGNORE INTO team_rounds (team_code, round_no) "
            "SELECT t.code, r.number FROM teams t CROSS JOIN rounds r"
        )


@asynccontextmanager
async def lifespan(_: FastAPI):
    init_db()
    yield


app = FastAPI(title="Cipher Hunt API", version="0.3.0", lifespan=lifespan)
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)


# ----------------------------------------------------------------- helpers
def _clean(s: str) -> str:
    return " ".join(s.split())


def _hash_password(password: str, salt: str) -> str:
    return hashlib.pbkdf2_hmac(
        "sha256", password.encode(), bytes.fromhex(salt), PBKDF2_ROUNDS
    ).hex()


def _slug(name: str) -> str:
    s = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")
    return (s or "team")[:14].strip("-") or "team"


def _make_credentials(code: str, team_name: str) -> tuple[str, str]:
    """Username = team slug + code, password = 10 random chars. Shown once."""
    username = f"{_slug(team_name)}-{code.lower()}"
    password = "".join(secrets.choice(PASSWORD_ALPHABET) for _ in range(10))
    return username, password


def _store_password(conn: sqlite3.Connection, code: str, username: str, password: str) -> None:
    salt = secrets.token_hex(16)
    conn.execute(
        "UPDATE teams SET username = ?, password_salt = ?, password_hash = ? WHERE code = ?",
        (username, salt, _hash_password(password, salt), code),
    )


class TeamCreate(BaseModel):
    team_name: str = Field(min_length=2, max_length=40)
    leader: str = Field(min_length=1, max_length=40)
    members: list[str] = Field(default_factory=list)

    @field_validator("team_name", "leader")
    @classmethod
    def _strip(cls, v: str) -> str:
        v = _clean(v)
        if not v:
            raise ValueError("must not be blank")
        return v

    @field_validator("members")
    @classmethod
    def _members(cls, v: list[str]) -> list[str]:
        cleaned = [_clean(m) for m in v if _clean(m)]
        for m in cleaned:
            if len(m) > 40:
                raise ValueError(f"member name too long: {m[:20]}…")
        return cleaned


class Team(BaseModel):
    code: str
    team_name: str
    leader: str
    members: list[str]
    size: int
    created_at: str


class RegisteredTeam(Team):
    """Returned once, right after registration: includes the generated login."""
    username: str
    password: str


class LoginReq(BaseModel):
    username: str = Field(min_length=1, max_length=80)
    password: str = Field(min_length=1, max_length=80)


class LoginResp(BaseModel):
    token: str
    team: Team
    username: str


def _load_team(conn: sqlite3.Connection, code: str) -> Team | None:
    row = conn.execute("SELECT * FROM teams WHERE code = ?", (code,)).fetchone()
    if row is None:
        return None
    members = [
        r["name"]
        for r in conn.execute(
            "SELECT name FROM team_members WHERE team_code = ? ORDER BY position", (code,)
        )
    ]
    return Team(
        code=row["code"],
        team_name=row["name"],
        leader=row["leader"],
        members=members,
        size=1 + len(members),
        created_at=row["created_at"],
    )


def _new_code(conn: sqlite3.Connection) -> str:
    while True:
        code = "".join(secrets.choice(CODE_ALPHABET) for _ in range(6))
        if not conn.execute("SELECT 1 FROM teams WHERE code = ?", (code,)).fetchone():
            return code


def current_team(authorization: str | None = Header(default=None)) -> Team:
    token = (authorization or "").removeprefix("Bearer ").strip()
    if not token:
        raise HTTPException(401, "Not logged in")
    with closing(db()) as conn:
        row = conn.execute("SELECT team_code FROM sessions WHERE token = ?", (token,)).fetchone()
        team = _load_team(conn, row["team_code"]) if row else None
    if team is None:
        raise HTTPException(401, "Session expired, please log in again")
    return team


def require_admin(x_admin_key: str | None = Header(default=None),
                  authorization: str | None = Header(default=None)) -> None:
    """Organiser access: the logged-in admin account, or the organiser key (old HTML consoles)."""
    if x_admin_key and hmac.compare_digest(x_admin_key, ADMIN_KEY):
        return
    token = (authorization or "").removeprefix("Bearer ").strip()
    if token:
        with closing(db()) as conn:
            row = conn.execute(
                "SELECT t.username FROM sessions s JOIN teams t ON t.code = s.team_code WHERE s.token = ?",
                (token,),
            ).fetchone()
        if row and (row["username"] or "").lower() == "admin":
            return
    raise HTTPException(403, "Organisers only: log in with the admin account")


# Round 1 - Whisper Chain (audio clues), see whisper.py
app.include_router(whisper.build_router(db, current_team, require_admin))
# Round 2 - Hidden Clue Images (visual puzzles), see spot.py
app.include_router(spot.build_router(db, current_team, require_admin))
# Round 3 - Code Breaker (cipher ladder + vault), see vault.py
app.include_router(vault.build_router(db, current_team, require_admin))
# Round 4 - Shifting Maze (spinning tiles, three mazes), see maze.py
app.include_router(maze.build_router(db, current_team, require_admin))
# Round 5 - Rapid Fire Gauntlet (20 timed mini-puzzles), see rapid.py
app.include_router(rapid.build_router(db, current_team, require_admin))
# Round 6 - Shadow Lab (3D solids, shadows, nets), see shadow.py
app.include_router(shadow.build_router(db, current_team, require_admin))
# Round 7 - Black Market (jobs, coins, sabotage), see market.py
app.include_router(market.build_router(db, current_team, require_admin))
# Round 8 - Ghost Signal (QR stickers around the venue), see ghost.py
app.include_router(ghost.build_router(db, current_team, require_admin))
# Round 9 - Five Keys (one puzzle split across five phones), see keys.py
app.include_router(keys.build_router(db, current_team, require_admin))
# Round 10 - The Guardian (talk AI guards out of their passwords), see guardian.py
app.include_router(guardian.build_router(db, current_team, require_admin))


# ------------------------------------------------------------------- routes
@app.get("/api/health")
def health() -> dict:
    return {"status": "ok", "time": datetime.now(timezone.utc).isoformat()}


@app.get("/api/game")
def game() -> dict:
    with closing(db()) as conn:
        teams = conn.execute("SELECT COUNT(*) FROM teams WHERE LOWER(COALESCE(username,'')) NOT IN ('admin','test1','test2','test3','test4')").fetchone()[0]
        members = conn.execute(
            "SELECT COUNT(*) FROM team_members WHERE team_code IN (SELECT code FROM teams WHERE LOWER(COALESCE(username,'')) NOT IN ('admin','test1','test2','test3','test4'))"
        ).fetchone()[0]
    return {
        **GAME_INFO,
        "teams": teams,
        "players": teams + members,
        "teams_remaining": max(MAX_TEAMS - teams, 0),
        "registration_open": teams < MAX_TEAMS,
    }


@app.post("/api/teams", response_model=RegisteredTeam, status_code=201)
def register_team(req: TeamCreate) -> RegisteredTeam:
    if len(req.members) != MEMBERS_REQUIRED:
        raise HTTPException(
            422,
            f"Each team needs exactly {TEAM_SIZE} people: the leader plus "
            f"{MEMBERS_REQUIRED} members (you entered {len(req.members)} members)",
        )

    everyone = [req.leader, *req.members]
    seen: set[str] = set()
    for person in everyone:
        key = person.lower()
        if key in seen:
            raise HTTPException(422, f"'{person}' is listed twice")
        seen.add(key)

    now = datetime.now(timezone.utc).isoformat()
    with closing(db()) as conn, conn:
        # Take the write lock first so two simultaneous registrations can't
        # both slip in as the 8th team.
        conn.execute("BEGIN IMMEDIATE")
        if conn.execute("SELECT COUNT(*) FROM teams WHERE LOWER(COALESCE(username,'')) NOT IN ('admin','test1','test2','test3','test4')").fetchone()[0] >= MAX_TEAMS:
            raise HTTPException(
                409, f"Registration is closed: all {MAX_TEAMS} teams are already registered"
            )
        if conn.execute(
            "SELECT 1 FROM teams WHERE name = ? COLLATE NOCASE", (req.team_name,)
        ).fetchone():
            raise HTTPException(409, f"Team name '{req.team_name}' is already taken")
        code = _new_code(conn)
        username, password = _make_credentials(code, req.team_name)
        conn.execute(
            "INSERT INTO teams (code, name, leader, created_at) VALUES (?, ?, ?, ?)",
            (code, req.team_name, req.leader, now),
        )
        _store_password(conn, code, username, password)
        conn.executemany(
            "INSERT INTO team_members (team_code, name, position) VALUES (?, ?, ?)",
            [(code, m, i) for i, m in enumerate(req.members)],
        )
        conn.execute(
            "INSERT INTO team_rounds (team_code, round_no) SELECT ?, number FROM rounds", (code,)
        )
        team = _load_team(conn, code)
    assert team is not None
    return RegisteredTeam(**team.model_dump(), username=username, password=password)


@app.get("/api/teams", response_model=list[Team])
def list_teams() -> list[Team]:
    with closing(db()) as conn:
        codes = [r["code"] for r in conn.execute(
            "SELECT code FROM teams WHERE LOWER(COALESCE(username,'')) NOT IN ('admin','test1','test2','test3','test4') ORDER BY created_at")]
        return [t for c in codes if (t := _load_team(conn, c))]


@app.get("/api/teams/{code}", response_model=Team)
def get_team(code: str) -> Team:
    with closing(db()) as conn:
        team = _load_team(conn, code.strip().upper())
    if team is None:
        raise HTTPException(404, "No team with that code")
    return team


@app.post("/api/login", response_model=LoginResp)
def login(req: LoginReq) -> LoginResp:
    with closing(db()) as conn, conn:
        row = conn.execute(
            "SELECT * FROM teams WHERE username = ? COLLATE NOCASE", (req.username.strip(),)
        ).fetchone()
        ok = False
        if row and row["password_salt"] and row["password_hash"]:
            ok = hmac.compare_digest(
                _hash_password(req.password, row["password_salt"]), row["password_hash"]
            )
        else:
            _hash_password(req.password, "00" * 16)  # keep timing similar
        if not ok:
            raise HTTPException(401, "Wrong username or password")
        token = secrets.token_urlsafe(32)
        conn.execute(
            "INSERT INTO sessions (token, team_code, created_at) VALUES (?, ?, ?)",
            (token, row["code"], datetime.now(timezone.utc).isoformat()),
        )
        team = _load_team(conn, row["code"])
    assert team is not None
    return LoginResp(token=token, team=team, username=row["username"])


@app.post("/api/logout", status_code=204)
def logout(authorization: str | None = Header(default=None)) -> None:
    token = (authorization or "").removeprefix("Bearer ").strip()
    with closing(db()) as conn, conn:
        conn.execute("DELETE FROM sessions WHERE token = ?", (token,))


@app.get("/api/me", response_model=Team)
def me(team: Team = Depends(current_team)) -> Team:
    return team


# How far each team is inside each round: (round, team) -> (done, total, unit).
INNER_UNITS = {1: "CLUE", 2: "PLATE", 3: "STEP", 4: "MAZE", 5: "Q", 6: "Q", 7: "MIN", 8: "SIG", 9: "KEY", 10: "GUARD"}


def _inner_progress(conn: sqlite3.Connection) -> dict[tuple[int, str], tuple[int, int]]:
    out: dict[tuple[int, str], tuple[int, int]] = {}
    queries = {
        1: ("SELECT team_code, solved FROM whisper_teams", 5),
        2: ("SELECT team_code, solved FROM spot_teams", 3),
        3: ("SELECT team_code, solved FROM vault_teams", vault.N_STEPS),
        4: ("SELECT team_code, COUNT(*) FROM maze_levels WHERE solved_at IS NOT NULL GROUP BY team_code",
            maze.N_LEVELS),
        5: ("SELECT team_code, COUNT(*) FROM rapid_answers GROUP BY team_code", rapid.N_QUESTIONS),
        6: ("SELECT team_code, COUNT(*) FROM shadow_answers GROUP BY team_code", shadow.N_QUESTIONS),
    }
    for rnd, (sql, total) in queries.items():
        try:
            rows = conn.execute(sql).fetchall()
        except sqlite3.Error:
            continue
        for code, done in rows:
            out[(rnd, code)] = (min(int(done or 0), total), total)
    for code, mins in market.progress_rows(conn):
        out[(7, code)] = (mins, market.DURATION_S // 60)
    for code, done in ghost.progress_rows(conn):
        out[(8, code)] = (min(done, ghost.N_STEPS + 1), ghost.N_STEPS + 1)
    for code, done in keys.progress_rows(conn):
        out[(9, code)] = (min(done, keys.N_STAGES), keys.N_STAGES)
    for code, done in guardian.progress_rows(conn):
        out[(10, code)] = (min(done, guardian.N_GUARDS), guardian.N_GUARDS)
    return out


@app.get("/api/dashboard")
def dashboard() -> dict:
    """Public live view: every round, and every team's progress in each."""
    with closing(db()) as conn:
        rounds = [dict(r) for r in conn.execute("SELECT * FROM rounds ORDER BY number")]
        inner = _inner_progress(conn)
        market_feed = market.tv_feed(conn)
        guard_feed = guardian.tv_feed(conn)
        hunt = sequence.hunt(conn)
        teams = []
        for t in conn.execute("SELECT code, name, leader, username FROM teams ORDER BY created_at"):
            prog = {
                r["round_no"]: r
                for r in conn.execute(
                    "SELECT * FROM team_rounds WHERE team_code = ?", (t["code"],)
                )
            }
            acc = sequence.access(conn, t["code"])
            clock = sequence.team_clock(conn, t["code"], acc)
            per_round = []
            for rd in rounds:
                p = prog.get(rd["number"])
                per_round.append(
                    {
                        "round": rd["number"],
                        "status": p["status"] if p else "pending",
                        "score": p["score"] if p else 0,
                        "finished_at": p["finished_at"] if p else None,
                        "done": inner.get((rd["number"], t["code"]), (0, 0))[0],
                        "total": inner.get((rd["number"], t["code"]), (0, 0))[1],
                        "unit": INNER_UNITS.get(rd["number"], "STEP"),
                        "access": acc[rd["number"]],
                        "seconds": clock["rounds"].get(rd["number"]),
                    }
                )
            size = 1 + conn.execute(
                "SELECT COUNT(*) FROM team_members WHERE team_code = ?", (t["code"],)
            ).fetchone()[0]
            teams.append(
                {
                    "code": t["code"],
                    "team_name": t["name"],
                    "leader": t["leader"],
                    "size": size,
                    "is_test": (t["username"] or "").lower() == "admin",
                    "rounds": per_round,
                    "completed": sum(1 for x in per_round if x["status"] == "completed"),
                    "total_score": sum(x["score"] for x in per_round),
                    "clock": {k: clock[k] for k in ("started", "running", "seconds")},
                    "finished": sequence.finished(acc),
                }
            )
    # A round's name stays off the TV until the first team reaches it.
    for rd in rounds:
        rd["revealed"] = any(
            x["round"] == rd["number"] and x["access"] not in ("sealed", "waiting")
            for t in teams if not t["is_test"] for x in t["rounds"]
        )
    # Rank: score, then most rounds completed; ties share a rank.
    teams.sort(key=lambda x: (-x["total_score"], -x["completed"], x["team_name"].lower()))
    rank, prev = 0, None
    for i, t in enumerate(teams, start=1):
        key = (t["total_score"], t["completed"])
        if key != prev:
            rank, prev = i, key
        t["rank"] = rank
    with closing(db()) as conn:
        result = sequence.result(conn, teams)
    return {
        "rounds": rounds,
        "teams": teams,
        "market_feed": market_feed,
        "guard_feed": guard_feed,
        "hunt": hunt,
        "result": result,
        "max_teams": MAX_TEAMS,
        "updated_at": datetime.now(timezone.utc).isoformat(),
    }


# -------------------------------------------------- organiser (admin) routes
class RoundUpdate(BaseModel):
    status: str


class ProgressUpdate(BaseModel):
    status: str | None = None
    score: int | None = Field(default=None, ge=0, le=100000)


@app.put("/api/admin/rounds/{number}", dependencies=[Depends(require_admin)])
def admin_set_round(number: int, req: RoundUpdate) -> dict:
    if req.status not in ROUND_STATUSES:
        raise HTTPException(422, f"status must be one of {ROUND_STATUSES}")
    with closing(db()) as conn, conn:
        if not conn.execute("UPDATE rounds SET status = ? WHERE number = ?", (req.status, number)).rowcount:
            raise HTTPException(404, "No such round")
        if req.status == "live":
            sequence.mark_started(conn)
    return {"round": number, "status": req.status}


@app.post("/api/admin/hunt/{action}", dependencies=[Depends(require_admin)])
def admin_hunt(action: str) -> dict:
    """start: open the whole hunt (teams still go round by round); end: close it and stop the clocks."""
    if action not in ("start", "end"):
        raise HTTPException(404, "action must be start or end")
    with closing(db()) as conn, conn:
        conn.execute("BEGIN IMMEDIATE")
        (sequence.start if action == "start" else sequence.end)(conn)
        return sequence.hunt(conn)


class SkipUpdate(BaseModel):
    skip: bool


@app.put("/api/admin/teams/{code}/rounds/{number}/skip", dependencies=[Depends(require_admin)])
def admin_skip_round(code: str, number: int, req: SkipUpdate) -> dict:
    """Let one stuck team move on to the next round (it keeps the points it has)."""
    code = code.strip().upper()
    with closing(db()) as conn, conn:
        if not conn.execute("SELECT 1 FROM team_rounds WHERE team_code = ? AND round_no = ?", (code, number)).fetchone():
            raise HTTPException(404, "No such team or round")
        sequence.set_skip(conn, code, number, req.skip)
    return {"team": code, "round": number, "skip": req.skip}


@app.put("/api/admin/teams/{code}/rounds/{number}", dependencies=[Depends(require_admin)])
def admin_set_progress(code: str, number: int, req: ProgressUpdate) -> dict:
    code = code.strip().upper()
    if req.status is not None and req.status not in PROGRESS_STATUSES:
        raise HTTPException(422, f"status must be one of {PROGRESS_STATUSES}")
    with closing(db()) as conn, conn:
        conn.execute("INSERT OR IGNORE INTO team_rounds (team_code, round_no) VALUES (?, ?)", (code, number))
        if req.status is not None:
            finished = datetime.now(timezone.utc).isoformat() if req.status == "completed" else None
            conn.execute(
                "UPDATE team_rounds SET status = ?, finished_at = ? WHERE team_code = ? AND round_no = ?",
                (req.status, finished, code, number),
            )
        if req.score is not None:
            conn.execute(
                "UPDATE team_rounds SET score = ? WHERE team_code = ? AND round_no = ?",
                (req.score, code, number),
            )
    return {"team": code, "round": number, "status": req.status, "score": req.score}


@app.post("/api/admin/teams/{code}/reset-credentials", dependencies=[Depends(require_admin)])
def admin_reset_credentials(code: str) -> dict:
    """Issue a fresh username/password (e.g. a team that lost theirs)."""
    code = code.strip().upper()
    with closing(db()) as conn, conn:
        row = conn.execute("SELECT name FROM teams WHERE code = ?", (code,)).fetchone()
        if not row:
            raise HTTPException(404, "No team with that code")
        username, password = _make_credentials(code, row["name"])
        _store_password(conn, code, username, password)
        conn.execute("DELETE FROM sessions WHERE team_code = ?", (code,))
    return {"code": code, "username": username, "password": password}


# ------------------------------------------------ organiser: data reset
# Every table that holds a team's play in a round (and so its set assignment).
ROUND_TABLES = {
    1: ("whisper_clues", "whisper_teams"),
    2: ("spot_found", "spot_plates", "spot_teams"),
    3: ("vault_steps", "vault_teams"),
    4: ("maze_levels", "maze_teams"),
    5: ("rapid_answers", "rapid_teams"),
    6: ("shadow_answers", "shadow_teams"),
    7: ("market_events", "market_fx", "market_teams"),
    8: ("ghost_scans", "ghost_steps", "ghost_teams"),
    9: ("keys_stages", "keys_seats", "keys_teams"),
    10: ("guard_msgs", "guard_levels", "guard_teams"),
}
BACKUP_DIR = DB_PATH.parent / "backups"
RESET_SCOPES = ("round", "progress", "everything")


class ResetRequest(BaseModel):
    scope: str
    round: int | None = None
    confirm: str = ""


def _backup_db(tag: str) -> str:
    """Copy hunt.db to data/backups before a reset, so it can be undone by hand."""
    BACKUP_DIR.mkdir(parents=True, exist_ok=True)
    stamp = datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S")
    target = BACKUP_DIR / f"hunt-{stamp}-before-{tag}.db"
    with closing(db()) as src, closing(sqlite3.connect(target)) as dst:
        src.backup(dst)
    return target.name


@app.get("/api/admin/check", dependencies=[Depends(require_admin)])
def admin_check() -> dict:
    return {"ok": True}


@app.get("/api/admin/overview", dependencies=[Depends(require_admin)])
def admin_overview() -> dict:
    with closing(db()) as conn:
        real = "LOWER(COALESCE(username,'')) NOT IN ('admin','test1','test2','test3','test4')"
        teams = conn.execute(f"SELECT COUNT(*) FROM teams WHERE {real}").fetchone()[0]
        rounds = []
        for number, name, _kind in ROUNDS:
            started = conn.execute(f"SELECT COUNT(*) FROM {ROUND_TABLES[number][-1]}").fetchone()[0]
            done = conn.execute(
                "SELECT COUNT(*) FROM team_rounds WHERE round_no = ? AND status = 'completed'", (number,)
            ).fetchone()[0]
            status = conn.execute("SELECT status FROM rounds WHERE number = ?", (number,)).fetchone()[0]
            rounds.append({"number": number, "name": name, "status": status,
                           "sets_in_use": started, "completed": done})
        hunt = sequence.hunt(conn)
        backups = sorted((p.name for p in BACKUP_DIR.glob("hunt-*.db")), reverse=True) if BACKUP_DIR.exists() else []
    return {"teams": teams, "max_teams": MAX_TEAMS, "rounds": rounds, "hunt": hunt,
            "backups": backups[:5]}


@app.post("/api/admin/reset", dependencies=[Depends(require_admin)])
def admin_reset(req: ResetRequest) -> dict:
    """round: one round's play + set assignments; progress: every round, teams kept;
    everything: also deletes every team (the admin test team is re-made)."""
    if req.scope not in RESET_SCOPES:
        raise HTTPException(422, f"scope must be one of {RESET_SCOPES}")
    if req.confirm.strip().upper() != "RESET":
        raise HTTPException(422, "Type RESET to confirm")
    if req.scope == "round" and req.round not in ROUND_TABLES:
        raise HTTPException(404, "No such round")
    numbers = [req.round] if req.scope == "round" else list(ROUND_TABLES)
    backup = _backup_db(f"round{req.round}" if req.scope == "round" else req.scope)
    with closing(db()) as conn, conn:
        for n in numbers:
            for table in ROUND_TABLES[n]:
                conn.execute(f"DELETE FROM {table}")
        marks = ",".join("?" * len(numbers))
        conn.execute(
            f"UPDATE team_rounds SET status = 'pending', score = 0, finished_at = NULL "
            f"WHERE round_no IN ({marks})", numbers,
        )
        sequence.clear(conn, req.round if req.scope == "round" else None)
        if req.scope == "everything":
            conn.execute("DELETE FROM sessions")
            conn.execute("DELETE FROM team_members")
            conn.execute("DELETE FROM team_rounds")
            conn.execute("DELETE FROM teams")
            conn.execute("UPDATE rounds SET status = 'upcoming'")
    if req.scope == "everything":
        init_db()  # re-creates the admin test team and its round rows
    return {"scope": req.scope, "rounds": numbers, "backup": backup}


# ------------------------------------------------- in-app organiser console
@app.get("/api/admin/console/{number}", dependencies=[Depends(require_admin)])
def admin_console(number: int) -> dict:
    """One round: status, every team's set, progress and score (and live job answers in Round 7)."""
    names = {n: (name, kind) for n, name, kind in ROUNDS}
    if number not in names:
        raise HTTPException(404, "No such round")
    import json as _json
    with closing(db()) as conn:
        status = conn.execute("SELECT status FROM rounds WHERE number = ?", (number,)).fetchone()[0]
        inner = _inner_progress(conn)
        sets = {}
        if number in console.SET_TABLES:
            sets = {r[0]: r[1] for r in conn.execute(f"SELECT team_code, set_no FROM {console.SET_TABLES[number]}")}
        jobs = {}
        if number == 7:
            for r in conn.execute("SELECT team_code, job, coins FROM market_teams"):
                job = _json.loads(r["job"]) if r["job"] else None
                jobs[r["team_code"]] = {"coins": r["coins"], "job": None if not job else {
                    "tier": job.get("tier"), "title": job.get("title", ""), "prompt": job.get("prompt", ""),
                    "show": job.get("show", ""), "answer": job.get("answer")}}
        rows = conn.execute(
            "SELECT t.code, t.name, t.username, r.status, r.score FROM teams t "
            "LEFT JOIN team_rounds r ON r.team_code = t.code AND r.round_no = ? ORDER BY t.created_at",
            (number,),
        ).fetchall()
        access = {r["code"]: sequence.access(conn, r["code"])[number] for r in rows}
    teams, used = [], set()
    for r in rows:
        user = (r["username"] or "").lower()
        test = user in ("admin", "test1", "test2", "test3", "test4")
        done, total = inner.get((number, r["code"]), (0, 0))
        set_no = sets.get(r["code"])
        if set_no and not test:
            used.add(set_no)
        teams.append({
            "code": r["code"], "team_name": r["name"], "username": r["username"], "is_test": test,
            "set": set_no, "started": r["code"] in sets or bool(jobs.get(r["code"])) or done > 0,
            "done": done, "total": total, "unit": INNER_UNITS.get(number, ""),
            "access": access[r["code"]],
            "status": r["status"] or "pending", "score": r["score"] or 0, **jobs.get(r["code"], {}),
        })
    total_sets = console.sets_total(number)
    return {"number": number, "name": names[number][0], "kind": names[number][1], "status": status,
            "slug": console.SLUGS[number], "sets_total": total_sets, "sets_free": max(0, total_sets - len(used)),
            "teams": teams}


@app.get("/api/admin/console/{number}/answers/{set_no}", dependencies=[Depends(require_admin)])
def admin_console_answers(number: int, set_no: int) -> dict:
    return {"round": number, "set": set_no, "items": console.answer_key(number, set_no)}
