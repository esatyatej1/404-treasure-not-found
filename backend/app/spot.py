"""Round 2 - Hidden Clue Images (visual puzzles).

Three plates per team, each from the team's own set (10 sets, never shared):

  Plate 1  spot 8 differences by tapping; 6 hide letters (left to right) that
           spell a word, 2 are decoys.
  Plate 2  a near-invisible message (Vigenere cipher, key = plate-1 word).
  Plate 3  count triangles per legend colour; the four counts are the code.

Answers and difference positions never leave the server: the app only gets
images, and tap results come back one at a time.
"""
from __future__ import annotations

import json
import math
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

ROUND_NO = 2
DATA_DIR = Path(__file__).resolve().parent.parent / "data" / "spot"

PLATE_POINTS = {1: 120, 2: 100, 3: 100}
PLATE_MIN = {1: 50, 2: 30, 3: 30}
HINT_COST = (10, 20)
WRONG_ANSWER_PENALTY = 2      # per wrong answer (max 10 counted)
WRONG_TAP_PENALTY = 1         # plate 1 only, per tap on nothing (max 15 counted)
LOCK_AFTER_WRONG = 5          # wrong answers in a row ...
LOCK_AFTER_MISSES = 10        # ... or empty taps in a row ...
LOCK_SECONDS = 20             # ... lock the team out for this long
BONUS_MAX = 100
BONUS_FULL_SECONDS = 18 * 60
BONUS_ZERO_SECONDS = 45 * 60
HIT_TOLERANCE_PX = 12         # extra forgiveness around a difference
MIN_HIT_RADIUS_PX = 30
MAX_SCORE = sum(PLATE_POINTS.values()) + BONUS_MAX


def _now() -> datetime:
    return gameclock.now()


def _norm(s: str) -> str:
    return re.sub(r"[^a-z0-9]", "", s.lower())


@lru_cache(maxsize=1)
def _sets() -> dict[int, dict]:
    path = DATA_DIR / "sets.json"
    if not path.exists():
        raise HTTPException(503, "Round 2 content is not installed on the server")
    data = json.loads(path.read_text(encoding="utf-8"))
    return {s["set"]: s for s in data["sets"]}


def init_tables(conn: sqlite3.Connection) -> None:
    conn.executescript(
        """
        CREATE TABLE IF NOT EXISTS spot_teams (
            team_code    TEXT PRIMARY KEY REFERENCES teams(code) ON DELETE CASCADE,
            set_no       INTEGER NOT NULL,
            started_at   TEXT NOT NULL,
            finished_at  TEXT,
            solved       INTEGER NOT NULL DEFAULT 0,
            wrong_streak INTEGER NOT NULL DEFAULT 0,
            miss_streak  INTEGER NOT NULL DEFAULT 0,
            locked_until TEXT,
            bonus        INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS spot_plates (
            team_code  TEXT NOT NULL REFERENCES teams(code) ON DELETE CASCADE,
            k          INTEGER NOT NULL,
            points     INTEGER NOT NULL DEFAULT 0,
            hints      INTEGER NOT NULL DEFAULT 0,
            wrong      INTEGER NOT NULL DEFAULT 0,
            wrong_taps INTEGER NOT NULL DEFAULT 0,
            solved_at  TEXT,
            PRIMARY KEY (team_code, k)
        );
        CREATE TABLE IF NOT EXISTS spot_found (
            team_code TEXT NOT NULL REFERENCES teams(code) ON DELETE CASCADE,
            idx       INTEGER NOT NULL,
            PRIMARY KEY (team_code, idx)
        );
        """
    )


class AnswerReq(BaseModel):
    answer: str = Field(min_length=1, max_length=40)


class TapReq(BaseModel):
    x: float = Field(ge=0, le=1)
    y: float = Field(ge=0, le=1)


def build_router(db: Callable[[], sqlite3.Connection], current_team, require_admin) -> APIRouter:
    router = APIRouter()

    # ------------------------------------------------------------ helpers
    def _is_admin(conn, code: str) -> bool:
        return bool(conn.execute(
            "SELECT 1 FROM teams WHERE code=? AND username='admin' COLLATE NOCASE", (code,)).fetchone())

    def _is_tester(conn, code: str) -> bool:
        """admin, test1, test2, test3, test4: test accounts that can play any round at any time."""
        return bool(conn.execute(
            "SELECT 1 FROM teams WHERE code=? AND LOWER(username) IN ('admin','test1','test2','test3','test4')",
            (code,)).fetchone())

    def _used_sets(conn) -> set[int]:
        return {r["set_no"] for r in conn.execute(
            "SELECT set_no FROM spot_teams WHERE team_code IN "
            "(SELECT code FROM teams WHERE LOWER(COALESCE(username,'')) NOT IN ('admin','test1','test2','test3','test4'))")}

    def _round_status(conn, code: str | None = None) -> str:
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

    def _begin(conn, code: str, set_no: int) -> None:
        conn.execute("INSERT INTO spot_teams (team_code, set_no, started_at) VALUES (?, ?, ?)",
                     (code, set_no, _now().isoformat()))
        conn.execute("INSERT INTO spot_plates (team_code, k) VALUES (?, 1)", (code,))
        _sync_round(conn, code)

    def _wipe(conn, code: str) -> None:
        for t in ("spot_found", "spot_plates", "spot_teams"):
            conn.execute(f"DELETE FROM {t} WHERE team_code=?", (code,))

    def _sync_round(conn, code: str) -> None:
        """Keep the shared leaderboard (team_rounds) in step with Round 2."""
        wt = conn.execute("SELECT * FROM spot_teams WHERE team_code = ?", (code,)).fetchone()
        conn.execute("INSERT OR IGNORE INTO team_rounds (team_code, round_no) VALUES (?, ?)", (code, ROUND_NO))
        if wt is None:
            conn.execute("UPDATE team_rounds SET status='pending', score=0, finished_at=NULL "
                         "WHERE team_code=? AND round_no=?", (code, ROUND_NO))
            return
        pts = conn.execute("SELECT COALESCE(SUM(points),0) FROM spot_plates WHERE team_code=?", (code,)).fetchone()[0]
        done = wt["finished_at"] is not None
        conn.execute("UPDATE team_rounds SET status=?, score=?, finished_at=? WHERE team_code=? AND round_no=?",
                     ("completed" if done else "in_progress", pts + wt["bonus"], wt["finished_at"], code, ROUND_NO))

    def _bonus(seconds: float) -> int:
        if seconds <= BONUS_FULL_SECONDS:
            return BONUS_MAX
        if seconds >= BONUS_ZERO_SECONDS:
            return 0
        return round(BONUS_MAX * (BONUS_ZERO_SECONDS - seconds) / (BONUS_ZERO_SECONDS - BONUS_FULL_SECONDS))

    def _lock_left(wt) -> int:
        if not wt["locked_until"]:
            return 0
        return max(0, int((datetime.fromisoformat(wt["locked_until"]) - _now()).total_seconds() + 0.99))

    def _hint_text(s: dict, plate: int, n: int, found: set[int]) -> list[str]:
        p = s[f"plate{plate}"]
        out = []
        for i in range(n):
            t = p[f"hint{i + 1}"]
            if plate == 1 and i == 1:
                left = [d for d in p["diffs"] if d["idx"] not in found]
                t = t.format(obj=left[0]["obj"]) if left else "You have found every difference. Read the letters left to right."
            out.append(t)
        return out

    def _state(conn, code: str) -> dict:
        status = _round_status(conn, code)
        wt = conn.execute("SELECT * FROM spot_teams WHERE team_code = ?", (code,)).fetchone()
        admin = _is_admin(conn, code)
        base = {
            "round_status": status, "started": wt is not None, "finished": False, "plate": 0,
            "plates": [], "score": 0, "bonus": 0, "max_score": MAX_SCORE,
            "found": [], "slots": [], "total_diffs": 8, "word_len": 6,
            "hints": [], "hints_left": 0, "next_hint_cost": 0, "lock_seconds": 0,
            "elapsed_seconds": 0, "is_admin": admin, "set_no": None, "sets_total": len(_sets()),
            "answers": {},
        }
        if wt is None:
            return base
        if admin:
            base["set_no"] = wt["set_no"]
        s = _sets()[wt["set_no"]]
        rows = {r["k"]: r for r in conn.execute("SELECT * FROM spot_plates WHERE team_code=?", (code,))}
        finished = wt["finished_at"] is not None
        cur = 4 if finished else wt["solved"] + 1
        found = {r["idx"] for r in conn.execute("SELECT idx FROM spot_found WHERE team_code=?", (code,))}
        p1 = s["plate1"]
        fl = [{"idx": d["idx"], "cx": d["cx"], "cy": d["cy"], "r": d["r"],
               "slot": d["slot"], "letter": d["letter"]} for d in p1["diffs"] if d["idx"] in found]
        slots = [None] * len(p1["word"])
        for d in fl:
            if d["slot"] is not None:
                slots[d["slot"]] = d["letter"]
        plates, answers = [], {}
        for k in (1, 2, 3):
            r = rows.get(k)
            st = "solved" if k <= wt["solved"] else "current" if k == cur else "locked"
            plates.append({"k": k, "status": st, "points": r["points"] if r else 0})
            if st == "solved":
                answers[str(k)] = {1: p1["word"], 2: s["plate2"]["answer"], 3: s["plate3"]["code"]}[k]
        start = datetime.fromisoformat(wt["started_at"])
        end = datetime.fromisoformat(wt["finished_at"]) if finished else _now()
        used = rows[cur]["hints"] if cur in rows else 0
        pts = sum(r["points"] for r in rows.values())
        return {
            **base, "finished": finished, "plate": cur, "plates": plates, "answers": answers,
            "score": pts + wt["bonus"], "bonus": wt["bonus"], "found": fl, "slots": slots,
            "total_diffs": len(p1["diffs"]), "word_len": len(p1["word"]),
            "hints": _hint_text(s, cur, used, found) if cur <= 3 else [],
            "hints_left": (2 - used) if cur <= 3 else 0,
            "next_hint_cost": HINT_COST[used] if cur <= 3 and used < 2 else 0,
            "lock_seconds": _lock_left(wt), "elapsed_seconds": int((end - start).total_seconds()),
        }

    def _lock(conn, code: str) -> None:
        conn.execute("UPDATE spot_teams SET locked_until=?, wrong_streak=0, miss_streak=0 WHERE team_code=?",
                     ((_now() + timedelta(seconds=LOCK_SECONDS)).isoformat(), code))

    # ------------------------------------------------------------- team API
    @router.get("/api/spot/state")
    def state(team=Depends(current_team)) -> dict:
        with closing(db()) as conn:
            return _state(conn, team.code)

    @router.post("/api/spot/start")
    def start(team=Depends(current_team)) -> dict:
        sets = _sets()
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            if conn.execute("SELECT 1 FROM spot_teams WHERE team_code=?", (team.code,)).fetchone():
                return _state(conn, team.code)
            if _round_status(conn, team.code) != "live":
                raise HTTPException(409, "Round 2 is still sealed. Finish the rounds before it first, or wait for the organisers.")
            if _is_admin(conn, team.code):
                set_no = min(sets)
            else:
                free = [n for n in sets if n not in _used_sets(conn)]
                if not free:
                    raise HTTPException(409, "All image sets are already taken. Tell an organiser.")
                set_no = secrets.choice(free)
            _begin(conn, team.code, set_no)
            return _state(conn, team.code)

    @router.post("/api/spot/admin/set/{n}")
    def admin_pick_set(n: int, team=Depends(current_team)) -> dict:
        sets = _sets()
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            if not _is_admin(conn, team.code):
                raise HTTPException(403, "Only the admin test account can choose a set")
            if n not in sets:
                raise HTTPException(404, "No such image set")
            _wipe(conn, team.code)
            _begin(conn, team.code, n)
            return _state(conn, team.code)

    @router.get("/api/spot/image/{name}")
    def image(name: str, token: str = Query(default=""), authorization: str | None = Header(default=None)):
        code = _team_from_token(authorization or token)
        need = {"p1a": 1, "p1b": 1, "p2": 2, "p3": 3}.get(name)
        if need is None:
            raise HTTPException(404, "No such image")
        with closing(db()) as conn:
            wt = conn.execute("SELECT * FROM spot_teams WHERE team_code=?", (code,)).fetchone()
        if wt is None:
            raise HTTPException(409, "Start Round 2 first")
        cur = 4 if wt["finished_at"] else wt["solved"] + 1
        if need > cur:
            raise HTTPException(403, "That plate is still locked")
        path = DATA_DIR / f"s{wt['set_no']:02d}_{name}.png"
        if not path.exists():
            raise HTTPException(404, "Image missing on the server")
        return FileResponse(path, media_type="image/png", headers={"Cache-Control": "private, max-age=600"})

    @router.post("/api/spot/tap")
    def tap(req: TapReq, team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            wt = conn.execute("SELECT * FROM spot_teams WHERE team_code=?", (team.code,)).fetchone()
            if wt is None:
                raise HTTPException(409, "Start Round 2 first")
            if wt["finished_at"] or wt["solved"] >= 1:
                raise HTTPException(409, "Plate 1 is already solved")
            if _round_status(conn, team.code) == "closed":
                raise HTTPException(409, "Round 2 is closed")
            left = _lock_left(wt)
            if left > 0:
                raise HTTPException(429, f"Too many wrong taps. Try again in {left} seconds.")
            p1 = _sets()[wt["set_no"]]["plate1"]
            px, py = req.x * p1["w"], req.y * p1["h"]
            found = {r["idx"] for r in conn.execute("SELECT idx FROM spot_found WHERE team_code=?", (team.code,))}
            hit = None
            for d in p1["diffs"]:
                dist = math.hypot(px - d["cx"] * p1["w"], py - d["cy"] * p1["h"])
                if dist <= max(d["r"], MIN_HIT_RADIUS_PX) + HIT_TOLERANCE_PX:
                    hit = d
                    break
            if hit is None:
                streak = wt["miss_streak"] + 1
                conn.execute("UPDATE spot_plates SET wrong_taps = wrong_taps + 1 WHERE team_code=? AND k=1", (team.code,))
                conn.execute("UPDATE spot_teams SET miss_streak=? WHERE team_code=?", (streak, team.code))
                msg = "Nothing different there."
                if streak >= LOCK_AFTER_MISSES:
                    _lock(conn, team.code)
                    msg = f"Too many wrong taps. Tapping is locked for {LOCK_SECONDS} seconds."
                return {"result": "miss", "message": msg, "state": _state(conn, team.code)}
            if hit["idx"] in found:
                return {"result": "known", "message": "You already found that one.", "state": _state(conn, team.code)}
            conn.execute("INSERT INTO spot_found (team_code, idx) VALUES (?, ?)", (team.code, hit["idx"]))
            conn.execute("UPDATE spot_teams SET miss_streak=0 WHERE team_code=?", (team.code,))
            if hit["letter"]:
                msg = f"Found one. It hides the letter {hit['letter']}."
            else:
                msg = "Found one. This one hides nothing: a decoy."
            return {"result": "hit", "message": msg, "state": _state(conn, team.code)}

    @router.post("/api/spot/answer")
    def answer(req: AnswerReq, team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            wt = conn.execute("SELECT * FROM spot_teams WHERE team_code=?", (team.code,)).fetchone()
            if wt is None:
                raise HTTPException(409, "Start Round 2 first")
            if wt["finished_at"]:
                raise HTTPException(409, "You already finished Round 2")
            if _round_status(conn, team.code) == "closed":
                raise HTTPException(409, "Round 2 is closed")
            left = _lock_left(wt)
            if left > 0:
                raise HTTPException(429, f"Too many wrong answers. Try again in {left} seconds.")
            s = _sets()[wt["set_no"]]
            k = wt["solved"] + 1
            truth = {1: s["plate1"]["word"], 2: s["plate2"]["answer"], 3: s["plate3"]["code"]}[k]
            row = conn.execute("SELECT * FROM spot_plates WHERE team_code=? AND k=?", (team.code, k)).fetchone()
            # TESTING: the admin/admin account skips through: any answer counts as correct.
            if _is_admin(conn, team.code):
                req.answer = truth
            if _norm(req.answer) != _norm(truth):
                conn.execute("UPDATE spot_plates SET wrong = wrong + 1 WHERE team_code=? AND k=?", (team.code, k))
                streak = wt["wrong_streak"] + 1
                msg = {1: "That is not the word. Check your letters.",
                       2: "Not quite. Check the cipher and the key.",
                       3: "Not quite. Recount the triangles."}[k]
                if streak >= LOCK_AFTER_WRONG:
                    _lock(conn, team.code)
                    msg = f"Too many wrong answers. Answering is locked for {LOCK_SECONDS} seconds."
                else:
                    conn.execute("UPDATE spot_teams SET wrong_streak=? WHERE team_code=?", (streak, team.code))
                return {"correct": False, "message": msg, "points": 0, "state": _state(conn, team.code)}

            pts = (PLATE_POINTS[k] - sum(HINT_COST[: row["hints"]])
                   - min(row["wrong"], 10) * WRONG_ANSWER_PENALTY
                   - (min(row["wrong_taps"], 15) * WRONG_TAP_PENALTY if k == 1 else 0))
            pts = max(PLATE_MIN[k], pts)
            now = _now()
            conn.execute("UPDATE spot_plates SET points=?, solved_at=? WHERE team_code=? AND k=?",
                         (pts, now.isoformat(), team.code, k))
            if k == 3:
                secs = (now - datetime.fromisoformat(wt["started_at"])).total_seconds()
                conn.execute("UPDATE spot_teams SET solved=3, wrong_streak=0, miss_streak=0, locked_until=NULL, "
                             "finished_at=?, bonus=? WHERE team_code=?", (now.isoformat(), _bonus(secs), team.code))
                msg = "Vault code accepted! Round 2 finished."
            else:
                conn.execute("UPDATE spot_teams SET solved=?, wrong_streak=0, miss_streak=0, locked_until=NULL "
                             "WHERE team_code=?", (k, team.code))
                conn.execute("INSERT OR IGNORE INTO spot_plates (team_code, k) VALUES (?, ?)", (team.code, k + 1))
                msg = f"Correct! Plate {k + 1} is open."
            _sync_round(conn, team.code)
            return {"correct": True, "message": msg, "points": pts, "state": _state(conn, team.code)}

    @router.post("/api/spot/hint")
    def hint(team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            wt = conn.execute("SELECT * FROM spot_teams WHERE team_code=?", (team.code,)).fetchone()
            if wt is None or wt["finished_at"]:
                raise HTTPException(409, "No plate is open")
            k = wt["solved"] + 1
            row = conn.execute("SELECT hints FROM spot_plates WHERE team_code=? AND k=?", (team.code, k)).fetchone()
            if row["hints"] >= 2:
                raise HTTPException(409, "No hints left for this plate")
            conn.execute("UPDATE spot_plates SET hints = hints + 1 WHERE team_code=? AND k=?", (team.code, k))
            return _state(conn, team.code)

    # ------------------------------------------------------------ organisers
    @router.get("/api/admin/spot/overview", dependencies=[Depends(require_admin)])
    def overview() -> dict:
        sets = _sets()
        with closing(db()) as conn:
            rows = conn.execute(
                "SELECT t.code, t.name, w.set_no, w.solved, w.finished_at, w.bonus, w.started_at, "
                "(SELECT COALESCE(SUM(points),0) FROM spot_plates c WHERE c.team_code=t.code) AS pts, "
                "(SELECT COALESCE(SUM(wrong+wrong_taps),0) FROM spot_plates c WHERE c.team_code=t.code) AS wrong, "
                "(SELECT COALESCE(SUM(hints),0) FROM spot_plates c WHERE c.team_code=t.code) AS hints, "
                "(SELECT COUNT(*) FROM spot_found f WHERE f.team_code=t.code) AS found "
                "FROM teams t LEFT JOIN spot_teams w ON w.team_code=t.code ORDER BY t.created_at").fetchall()
            status = _round_status(conn)
            admin_codes = {r["code"] for r in conn.execute(
                "SELECT code FROM teams WHERE username='admin' COLLATE NOCASE")}
        teams = [{
            "code": r["code"], "team_name": r["name"], "set": r["set_no"],
            "solved": r["solved"] or 0, "finished": bool(r["finished_at"]), "found": r["found"],
            "score": (r["pts"] or 0) + (r["bonus"] or 0), "wrong": r["wrong"], "hints": r["hints"],
            "started_at": r["started_at"],
        } for r in rows]
        used = {t["set"] for t in teams if t["set"] and t["code"] not in admin_codes}
        return {"round_status": status, "teams": teams, "sets_total": len(sets),
                "sets_free": len(sets) - len(used)}

    @router.post("/api/admin/spot/reset/{code}", dependencies=[Depends(require_admin)])
    def reset(code: str) -> dict:
        code = code.strip().upper()
        with closing(db()) as conn, conn:
            _wipe(conn, code)
            _sync_round(conn, code)
        return {"team": code, "reset": True}

    @router.get("/api/admin/spot-console", response_class=HTMLResponse)
    def console() -> str:
        return CONSOLE_HTML

    return router


CONSOLE_HTML = """<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1">
<title>Hidden Clue Images - organiser console</title>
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
<h1>Hidden Clue Images - Round 2 console</h1><p>Open the round, watch each team's plate and progress, and reset a team if needed.</p>
<div class=row><input id=key type=password placeholder="Organiser key" size=26>
<button class=go onclick="save()">Connect</button>
<span id=st class=pill>unknown</span>
<button onclick="setRound('live')">Open round 2</button><button onclick="setRound('closed')">Close round 2</button>
<span id=free style="color:#8a93a8"></span></div>
<div id=err class=err></div>
<table><thead><tr><th>Team</th><th>Code</th><th>Set</th><th>Progress</th><th>Gold</th><th>Misses</th><th>Hints</th><th></th></tr></thead><tbody id=rows></tbody></table>
<script>
const $=id=>document.getElementById(id);
let key=localStorage.getItem('wc_key')||'';$('key').value=key;
function save(){key=$('key').value.trim();localStorage.setItem('wc_key',key);load()}
async function call(path,method='GET',body){
  const r=await fetch(path,{method,headers:{'X-Admin-Key':key,'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined});
  if(!r.ok){let m='Error '+r.status;try{m=(await r.json()).detail||m}catch(e){}throw new Error(m)}
  return r.json();
}
async function setRound(s){try{await call('/api/admin/rounds/2','PUT',{status:s});load()}catch(e){$('err').textContent=e.message}}
async function reset(c){if(!confirm('Reset '+c+' and free its set?'))return;try{await call('/api/admin/spot/reset/'+c,'POST');load()}catch(e){$('err').textContent=e.message}}
async function load(){
  if(!key)return;
  try{
    const d=await call('/api/admin/spot/overview');$('err').textContent='';
    $('st').textContent='round 2: '+d.round_status;$('st').className='pill '+(d.round_status==='live'?'live':'');
    $('free').textContent=d.sets_free+' of '+d.sets_total+' sets still free';
    $('rows').innerHTML=d.teams.map(t=>'<tr><td>'+esc(t.team_name)+'</td><td>'+t.code+'</td><td>'+(t.set?('#'+t.set):'-')+
      '</td><td>'+(t.finished?'finished':t.set?('plate '+(t.solved+1)+' / 3'+(t.solved===0?' ('+t.found+'/8 found)':'')):'not started')+'</td><td>'+t.score+'</td><td>'+t.wrong+'</td><td>'+t.hints+
      '</td><td>'+(t.set?'<button onclick="reset(\\''+t.code+'\\')">Reset</button>':'')+'</td></tr>').join('');
  }catch(e){$('err').textContent=e.message}
}
function esc(s){return String(s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]))}
load();setInterval(load,5000);
</script>"""
