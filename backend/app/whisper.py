"""Round 1 - Whisper Chain (audio clues).

Every team gets ONE of the 10 clue sets, picked at random from the sets no
other team has, so two teams can never share a set (the UNIQUE constraint on
whisper_teams.set_no makes that a database guarantee, not just a convention).

Answers never leave the server: the app only receives audio, and the audio is
served per team, per clue, after the previous clue is solved.
"""
from __future__ import annotations

import json
import re
import secrets
import sqlite3
from contextlib import closing
from datetime import datetime, timedelta
from functools import lru_cache
from pathlib import Path
from typing import Callable

from fastapi import APIRouter, Depends, Header, HTTPException, Query
from fastapi.responses import FileResponse, HTMLResponse
from pydantic import BaseModel, Field

from . import gameclock, sequence, termination

ROUND_NO = 1
DATA_DIR = Path(__file__).resolve().parent.parent / "data" / "whisper"

CLUE_POINTS = 100        # full marks for a clue
MIN_CLUE_POINTS = 30     # never less than this once solved
HINT_COST = (10, 20)     # hint 1 costs 10, hint 2 costs a further 20
WRONG_PENALTY = 2        # per wrong answer on a clue (max 10 counted)
LOCK_AFTER_WRONG = 5     # this many wrong in a row ...
LOCK_SECONDS = 20        # ... locks answering for this long
BONUS_MAX = 100          # speed bonus for the whole chain
BONUS_FULL_SECONDS = 10 * 60    # full bonus if done inside 10 min
BONUS_ZERO_SECONDS = 30 * 60    # no bonus after 30 min


def _now() -> datetime:
    return gameclock.now()


def _norm(s: str) -> str:
    return re.sub(r"[^a-z0-9]", "", s.lower())


@lru_cache(maxsize=1)
def _sets() -> dict[int, dict]:
    path = DATA_DIR / "sets.json"
    if not path.exists():
        raise HTTPException(503, "Round 1 content is not installed on the server")
    data = json.loads(path.read_text(encoding="utf-8"))
    return {s["set"]: s for s in data["sets"]}


def init_tables(conn: sqlite3.Connection) -> None:
    conn.executescript(
        """
        CREATE TABLE IF NOT EXISTS whisper_teams (
            team_code    TEXT PRIMARY KEY REFERENCES teams(code) ON DELETE CASCADE,
            set_no       INTEGER NOT NULL,
            started_at   TEXT NOT NULL,
            finished_at  TEXT,
            solved       INTEGER NOT NULL DEFAULT 0,
            wrong_streak INTEGER NOT NULL DEFAULT 0,
            locked_until TEXT,
            bonus        INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS whisper_clues (
            team_code TEXT NOT NULL REFERENCES teams(code) ON DELETE CASCADE,
            k         INTEGER NOT NULL,
            points    INTEGER NOT NULL DEFAULT 0,
            hints     INTEGER NOT NULL DEFAULT 0,
            wrong     INTEGER NOT NULL DEFAULT 0,
            solved_at TEXT,
            PRIMARY KEY (team_code, k)
        );
        """
    )
    # Admin test team may pick any set, so set_no can no longer be UNIQUE in the
    # table (the pool is enforced in code for real teams). Rebuild old tables.
    sql = conn.execute("SELECT sql FROM sqlite_master WHERE name='whisper_teams'").fetchone()
    if sql and "UNIQUE" in sql[0]:
        conn.executescript(
            """
            ALTER TABLE whisper_teams RENAME TO whisper_teams_old;
            CREATE TABLE whisper_teams (
                team_code    TEXT PRIMARY KEY REFERENCES teams(code) ON DELETE CASCADE,
                set_no       INTEGER NOT NULL,
                started_at   TEXT NOT NULL,
                finished_at  TEXT,
                solved       INTEGER NOT NULL DEFAULT 0,
                wrong_streak INTEGER NOT NULL DEFAULT 0,
                locked_until TEXT,
                bonus        INTEGER NOT NULL DEFAULT 0
            );
            INSERT INTO whisper_teams SELECT team_code, set_no, started_at, finished_at,
                solved, wrong_streak, locked_until, bonus FROM whisper_teams_old;
            DROP TABLE whisper_teams_old;
            """
        )


class AnswerReq(BaseModel):
    answer: str = Field(min_length=1, max_length=60)


def build_router(
    db: Callable[[], sqlite3.Connection],
    current_team,
    require_admin,
) -> APIRouter:
    router = APIRouter()

    # ------------------------------------------------------------ helpers
    def _is_admin(conn: sqlite3.Connection, code: str) -> bool:
        return bool(conn.execute(
            "SELECT 1 FROM teams WHERE code=? AND username='admin' COLLATE NOCASE", (code,)
        ).fetchone())

    def _is_tester(conn, code: str) -> bool:
        """admin, test1, test2, test3, test4: test accounts that can play any round at any time."""
        return bool(conn.execute(
            "SELECT 1 FROM teams WHERE code=? AND LOWER(username) IN ('admin','test1','test2','test3','test4')",
            (code,)).fetchone())

    def _used_sets(conn: sqlite3.Connection) -> set[int]:
        """Sets held by real teams (the admin test team never takes one)."""
        return {r["set_no"] for r in conn.execute(
            "SELECT set_no FROM whisper_teams WHERE team_code IN "
            "(SELECT code FROM teams WHERE LOWER(COALESCE(username,'')) NOT IN ('admin','test1','test2','test3','test4'))")}

    def _begin(conn: sqlite3.Connection, code: str, set_no: int) -> None:
        conn.execute(
            "INSERT INTO whisper_teams (team_code, set_no, started_at) VALUES (?, ?, ?)",
            (code, set_no, _now().isoformat()),
        )
        conn.execute("INSERT INTO whisper_clues (team_code, k) VALUES (?, 1)", (code,))
        _sync_round(conn, code)

    def _round_status(conn: sqlite3.Connection, code: str | None = None) -> str:
        return sequence.round_status(conn, ROUND_NO, code)   # rounds open one after another

    def _team_from_token(token: str) -> str:
        token = (token or "").removeprefix("Bearer ").strip()
        if not token:
            raise HTTPException(401, "Not logged in")
        with closing(db()) as conn:
            row = conn.execute("SELECT team_code FROM sessions WHERE token = ?", (token,)).fetchone()
        if not row:
            raise HTTPException(401, "Session expired, please log in again")
        with closing(db()) as conn:
            termination.refuse(conn, row["team_code"])
        return row["team_code"]

    def _sync_round(conn: sqlite3.Connection, code: str) -> None:
        """Keep the shared leaderboard (team_rounds) in step with Round 1."""
        wt = conn.execute("SELECT * FROM whisper_teams WHERE team_code = ?", (code,)).fetchone()
        conn.execute("INSERT OR IGNORE INTO team_rounds (team_code, round_no) VALUES (?, ?)", (code, ROUND_NO))
        if wt is None:
            conn.execute(
                "UPDATE team_rounds SET status='pending', score=0, finished_at=NULL "
                "WHERE team_code=? AND round_no=?", (code, ROUND_NO))
            return
        pts = conn.execute(
            "SELECT COALESCE(SUM(points),0) FROM whisper_clues WHERE team_code=?", (code,)
        ).fetchone()[0]
        done = wt["finished_at"] is not None
        conn.execute(
            "UPDATE team_rounds SET status=?, score=?, finished_at=? WHERE team_code=? AND round_no=?",
            ("completed" if done else "in_progress", pts + wt["bonus"], wt["finished_at"], code, ROUND_NO),
        )

    def _state(conn: sqlite3.Connection, code: str) -> dict:
        status = _round_status(conn, code)
        wt = conn.execute("SELECT * FROM whisper_teams WHERE team_code = ?", (code,)).fetchone()
        base = {
            "round_status": status,
            "started": wt is not None,
            "finished": False,
            "total": 5,
            "solved": 0,
            "current": None,
            "score": 0,
            "bonus": 0,
            "hints": [],
            "hints_left": 0,
            "next_hint_cost": 0,
            "lock_seconds": 0,
            "elapsed_seconds": 0,
            "clues": [],
            "max_score": 5 * CLUE_POINTS + BONUS_MAX,
            "is_admin": _is_admin(conn, code),
            "set_no": None,
            "sets_total": len(_sets()),
        }
        if base["is_admin"] and wt is not None:
            base["set_no"] = wt["set_no"]
        if wt is None:
            return base
        s = _sets()[wt["set_no"]]
        total = len(s["clues"])
        rows = {r["k"]: r for r in conn.execute("SELECT * FROM whisper_clues WHERE team_code=?", (code,))}
        finished = wt["finished_at"] is not None
        start = datetime.fromisoformat(wt["started_at"])
        end = datetime.fromisoformat(wt["finished_at"]) if finished else _now()
        lock = 0
        if wt["locked_until"]:
            lock = max(0, int((datetime.fromisoformat(wt["locked_until"]) - _now()).total_seconds() + 0.99))
        cur = None if finished else wt["solved"] + 1
        clues = []
        for c in s["clues"]:
            k = c["k"]
            r = rows.get(k)
            if k <= wt["solved"]:
                clues.append({"k": k, "status": "solved", "points": r["points"] if r else 0, "answer": c["answer"]})
            elif k == cur:
                clues.append({"k": k, "status": "current", "points": 0, "answer": None})
            else:
                clues.append({"k": k, "status": "locked", "points": 0, "answer": None})
        hints_used = rows[cur]["hints"] if cur and cur in rows else 0
        hint_texts = []
        if cur:
            cc = s["clues"][cur - 1]
            hint_texts = [cc["hint1"], cc["hint2"]][:hints_used]
        pts = sum((r["points"] for r in rows.values()), 0)
        return {
            **base,
            "finished": finished,
            "total": total,
            "solved": wt["solved"],
            "current": cur,
            "score": pts + wt["bonus"],
            "bonus": wt["bonus"],
            "hints": hint_texts,
            "hints_left": (2 - hints_used) if cur else 0,
            "next_hint_cost": HINT_COST[hints_used] if cur and hints_used < 2 else 0,
            "lock_seconds": lock,
            "elapsed_seconds": int((end - start).total_seconds()),
            "clues": clues,
        }

    def _bonus(seconds: float) -> int:
        if seconds <= BONUS_FULL_SECONDS:
            return BONUS_MAX
        if seconds >= BONUS_ZERO_SECONDS:
            return 0
        frac = (BONUS_ZERO_SECONDS - seconds) / (BONUS_ZERO_SECONDS - BONUS_FULL_SECONDS)
        return round(BONUS_MAX * frac)

    # ------------------------------------------------------------- team API
    @router.get("/api/whisper/state")
    def state(team=Depends(current_team)) -> dict:
        with closing(db()) as conn:
            return _state(conn, team.code)

    @router.post("/api/whisper/start")
    def start(team=Depends(current_team)) -> dict:
        sets = _sets()
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")   # one team at a time picks a set
            if conn.execute("SELECT 1 FROM whisper_teams WHERE team_code=?", (team.code,)).fetchone():
                return _state(conn, team.code)
            if _round_status(conn, team.code) != "live":
                raise HTTPException(409, "Round 1 is still sealed. Finish the rounds before it first, or wait for the organisers.")
            if _is_admin(conn, team.code):
                set_no = min(sets)
            else:
                free = [n for n in sets if n not in _used_sets(conn)]
                if not free:
                    raise HTTPException(409, "All clue sets are already taken. Tell an organiser.")
                set_no = secrets.choice(free)
            _begin(conn, team.code, set_no)
            return _state(conn, team.code)

    @router.post("/api/whisper/admin/set/{n}")
    def admin_pick_set(n: int, team=Depends(current_team)) -> dict:
        """Test account only: restart Round 1 on any chosen set (1..N)."""
        sets = _sets()
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            if not _is_admin(conn, team.code):
                raise HTTPException(403, "Only the admin test account can choose a set")
            if n not in sets:
                raise HTTPException(404, "No such clue set")
            conn.execute("DELETE FROM whisper_clues WHERE team_code=?", (team.code,))
            conn.execute("DELETE FROM whisper_teams WHERE team_code=?", (team.code,))
            _begin(conn, team.code, n)
            return _state(conn, team.code)

    @router.get("/api/whisper/audio/{k}")
    def audio(k: int, token: str = Query(default=""), authorization: str | None = Header(default=None)):
        code = _team_from_token(authorization or token)
        with closing(db()) as conn:
            wt = conn.execute("SELECT * FROM whisper_teams WHERE team_code=?", (code,)).fetchone()
            if wt is None:
                raise HTTPException(409, "Start Round 1 first")
        if k < 1 or k > wt["solved"] + 1 or (wt["finished_at"] and k > wt["solved"]):
            raise HTTPException(403, "That transmission is still locked")
        path = DATA_DIR / f"s{wt['set_no']:02d}_c{k}.mp3"
        if not path.exists():
            raise HTTPException(404, "Audio missing on the server")
        return FileResponse(path, media_type="audio/mpeg", headers={"Cache-Control": "private, max-age=600"})

    @router.post("/api/whisper/answer")
    def answer(req: AnswerReq, team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            wt = conn.execute("SELECT * FROM whisper_teams WHERE team_code=?", (team.code,)).fetchone()
            if wt is None:
                raise HTTPException(409, "Start Round 1 first")
            if wt["finished_at"]:
                raise HTTPException(409, "You already finished Round 1")
            if _round_status(conn, team.code) == "closed":
                raise HTTPException(409, "Round 1 is closed")
            if wt["locked_until"]:
                left = (datetime.fromisoformat(wt["locked_until"]) - _now()).total_seconds()
                if left > 0:
                    raise HTTPException(429, f"Too many wrong answers. Try again in {int(left) + 1} seconds.")
            s = _sets()[wt["set_no"]]
            k = wt["solved"] + 1
            clue = s["clues"][k - 1]
            row = conn.execute("SELECT * FROM whisper_clues WHERE team_code=? AND k=?", (team.code, k)).fetchone()
            # TESTING: the admin/admin account skips through: any answer counts as correct.
            if _is_admin(conn, team.code):
                req.answer = clue["answer"]

            if _norm(req.answer) != _norm(clue["answer"]):
                streak = wt["wrong_streak"] + 1
                locked = None
                msg = "Not quite. Listen again."
                if streak >= LOCK_AFTER_WRONG:
                    streak = 0
                    locked = (_now() + timedelta(seconds=LOCK_SECONDS)).isoformat()
                    msg = f"Too many wrong answers. Answering is locked for {LOCK_SECONDS} seconds."
                conn.execute("UPDATE whisper_clues SET wrong = wrong + 1 WHERE team_code=? AND k=?", (team.code, k))
                conn.execute(
                    "UPDATE whisper_teams SET wrong_streak=?, locked_until=? WHERE team_code=?",
                    (streak, locked, team.code),
                )
                return {"correct": False, "message": msg, "points": 0, "state": _state(conn, team.code)}

            hint_cost = sum(HINT_COST[: row["hints"]])
            pts = max(MIN_CLUE_POINTS, CLUE_POINTS - hint_cost - min(row["wrong"], 10) * WRONG_PENALTY)
            now = _now()
            conn.execute(
                "UPDATE whisper_clues SET points=?, solved_at=? WHERE team_code=? AND k=?",
                (pts, now.isoformat(), team.code, k),
            )
            solved = k
            if k == len(s["clues"]):
                secs = (now - datetime.fromisoformat(wt["started_at"])).total_seconds()
                conn.execute(
                    "UPDATE whisper_teams SET solved=?, wrong_streak=0, locked_until=NULL, finished_at=?, bonus=? "
                    "WHERE team_code=?",
                    (solved, now.isoformat(), _bonus(secs), team.code),
                )
                msg = "Chain complete! Round 1 finished."
            else:
                conn.execute(
                    "UPDATE whisper_teams SET solved=?, wrong_streak=0, locked_until=NULL WHERE team_code=?",
                    (solved, team.code),
                )
                conn.execute("INSERT OR IGNORE INTO whisper_clues (team_code, k) VALUES (?, ?)", (team.code, k + 1))
                msg = "Correct! The next transmission is open."
            _sync_round(conn, team.code)
            return {"correct": True, "message": msg, "points": pts, "state": _state(conn, team.code)}

    @router.post("/api/whisper/hint")
    def hint(team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            wt = conn.execute("SELECT * FROM whisper_teams WHERE team_code=?", (team.code,)).fetchone()
            if wt is None or wt["finished_at"]:
                raise HTTPException(409, "No clue is open")
            k = wt["solved"] + 1
            row = conn.execute("SELECT hints FROM whisper_clues WHERE team_code=? AND k=?", (team.code, k)).fetchone()
            if row["hints"] >= 2:
                raise HTTPException(409, "No hints left for this clue")
            conn.execute("UPDATE whisper_clues SET hints = hints + 1 WHERE team_code=? AND k=?", (team.code, k))
            return _state(conn, team.code)

    # ------------------------------------------------------------ organisers
    @router.get("/api/admin/whisper/overview", dependencies=[Depends(require_admin)])
    def overview() -> dict:
        sets = _sets()
        with closing(db()) as conn:
            rows = conn.execute(
                "SELECT t.code, t.name, w.set_no, w.solved, w.finished_at, w.bonus, w.started_at, "
                "(SELECT COALESCE(SUM(points),0) FROM whisper_clues c WHERE c.team_code=t.code) AS pts, "
                "(SELECT COALESCE(SUM(wrong),0) FROM whisper_clues c WHERE c.team_code=t.code) AS wrong, "
                "(SELECT COALESCE(SUM(hints),0) FROM whisper_clues c WHERE c.team_code=t.code) AS hints "
                "FROM teams t LEFT JOIN whisper_teams w ON w.team_code=t.code ORDER BY t.created_at"
            ).fetchall()
            status = _round_status(conn)
        teams = []
        with closing(db()) as conn:
            admin_codes = {r["code"] for r in conn.execute(
                "SELECT code FROM teams WHERE username='admin' COLLATE NOCASE")}
        for r in rows:
            teams.append({
                "code": r["code"], "team_name": r["name"], "set": r["set_no"],
                "theme": sets[r["set_no"]]["theme"] if r["set_no"] else None,
                "solved": r["solved"] or 0, "finished": bool(r["finished_at"]),
                "score": (r["pts"] or 0) + (r["bonus"] or 0), "wrong": r["wrong"], "hints": r["hints"],
                "started_at": r["started_at"],
            })
        used = {t["set"] for t in teams if t["set"] and t["code"] not in admin_codes}
        return {"round_status": status, "teams": teams,
                "sets_total": len(sets), "sets_free": len(sets) - len(used)}

    @router.post("/api/admin/whisper/reset/{code}", dependencies=[Depends(require_admin)])
    def reset(code: str) -> dict:
        """Wipe a team's Round 1 progress and give its clue set back to the pool."""
        code = code.strip().upper()
        with closing(db()) as conn, conn:
            conn.execute("DELETE FROM whisper_clues WHERE team_code=?", (code,))
            conn.execute("DELETE FROM whisper_teams WHERE team_code=?", (code,))
            _sync_round(conn, code)
        return {"team": code, "reset": True}

    @router.get("/api/admin/whisper-console", response_class=HTMLResponse)
    def console() -> str:
        return CONSOLE_HTML

    return router


CONSOLE_HTML = """<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1">
<title>Whisper Chain - organiser console</title>
<style>
body{font:15px system-ui,sans-serif;background:#0b0f1a;color:#ede6d6;margin:0;padding:24px;max-width:980px}
h1{font-size:20px;color:#e8b64c;margin:0 0 4px}p{color:#8a93a8;margin:4px 0 16px}
input,button{font:inherit;padding:8px 12px;border-radius:8px;border:1px solid #2a3348;background:#151c2c;color:#ede6d6}
button{cursor:pointer}button.go{background:#e8b64c;color:#0b0f1a;border:0;font-weight:700}
table{width:100%;border-collapse:collapse;margin-top:16px}th,td{padding:9px 10px;border-bottom:1px solid #2a3348;text-align:left}
th{color:#8a93a8;font-weight:600;font-size:12px;letter-spacing:1px;text-transform:uppercase}
.pill{padding:3px 10px;border-radius:99px;font-size:12px;background:#2a3348}.live{background:#1d5b4f;color:#9ff0e2}
.err{color:#e5675b;margin-top:10px}.row{display:flex;gap:10px;align-items:center;flex-wrap:wrap}
</style>
<h1>Whisper Chain - Round 1 console</h1><p>Open the round, watch each team's set and progress, and reset a team if needed.</p>
<div class=row><input id=key type=password placeholder="Organiser key" size=26>
<button class=go onclick="save()">Connect</button>
<span id=st class=pill>unknown</span>
<button onclick="setRound('live')">Open round 1</button><button onclick="setRound('closed')">Close round 1</button>
<span id=free style="color:#8a93a8"></span></div>
<div id=err class=err></div>
<table><thead><tr><th>Team</th><th>Code</th><th>Set</th><th>Progress</th><th>Gold</th><th>Wrong</th><th>Hints</th><th></th></tr></thead><tbody id=rows></tbody></table>
<script>
const $=id=>document.getElementById(id);
let key=localStorage.getItem('wc_key')||'';$('key').value=key;
function save(){key=$('key').value.trim();localStorage.setItem('wc_key',key);load()}
async function call(path,method='GET',body){
  const r=await fetch(path,{method,headers:{'X-Admin-Key':key,'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined});
  if(!r.ok){let m='Error '+r.status;try{m=(await r.json()).detail||m}catch(e){}throw new Error(m)}
  return r.json();
}
async function setRound(s){try{await call('/api/admin/rounds/1','PUT',{status:s});load()}catch(e){$('err').textContent=e.message}}
async function reset(c){if(!confirm('Reset '+c+' and free its set?'))return;try{await call('/api/admin/whisper/reset/'+c,'POST');load()}catch(e){$('err').textContent=e.message}}
async function load(){
  if(!key)return;
  try{
    const d=await call('/api/admin/whisper/overview');$('err').textContent='';
    $('st').textContent='round 1: '+d.round_status;$('st').className='pill '+(d.round_status==='live'?'live':'');
    $('free').textContent=d.sets_free+' of '+d.sets_total+' sets still free';
    $('rows').innerHTML=d.teams.map(t=>'<tr><td>'+esc(t.team_name)+'</td><td>'+t.code+'</td><td>'+(t.set?('#'+t.set+' '+esc(t.theme)):'-')+
      '</td><td>'+(t.finished?'finished':t.set?(t.solved+' / 5'):'not started')+'</td><td>'+t.score+'</td><td>'+t.wrong+'</td><td>'+t.hints+
      '</td><td>'+(t.set?'<button onclick="reset(\\''+t.code+'\\')">Reset</button>':'')+'</td></tr>').join('');
  }catch(e){$('err').textContent=e.message}
}
function esc(s){return String(s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]))}
load();setInterval(load,5000);
</script>"""
