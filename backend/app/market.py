"""Round 7 - The Black Market.

Every team plays at the same time for 10 minutes (server clock). They take
contracts (quick puzzles) to earn points and coins, and spend the coins in the
black market to sabotage rival teams, or to protect themselves.

Contracts (pick a size, solve it before its timer runs out):
  small   easy puzzle    15 s   +10 points  +3 coins
  medium  harder puzzle  20 s   +20 points  +5 coins
  big     hard puzzle    25 s   +35 points  +8 coins
  A wrong answer or a timeout costs 2 coins.

The shop:
  freeze    rival cannot take or answer contracts for 30 s (their timer keeps running)
  flip      rival's screen turns upside down for 45 s
  reverse   rival's screen is mirrored left to right for 20 s
  blackout  rival's screen goes dark except for a small torch for 20 s
  steal     take up to 30 points from a rival (each team can buy it only twice)
  shield    blocks the next attack on you (lasts 90 s)
  mirror    bounces the next attack back at whoever sent it (lasts 60 s)

Fair play: an attacked team is immune for 8 s, and one team can hit the same
rival only once every 25 s (45 s after a freeze). Every attack is shown on the TV.

Only a team inside its market can buy, but ANY team can be hit, whatever round
it is playing: the effects (table market_fx) show on every screen of the app.
A steal takes points from the victim's whole hunt total (never below 0); the
amount is booked on both teams' Round 7 score.

Round 7 score = job points + points stolen - points stolen from you.
Puzzles reuse the Rapid Fire generators (rapid.py).
"""
from __future__ import annotations

import json
import random
import secrets
import sqlite3
from contextlib import closing
from typing import Callable

from fastapi import APIRouter, Depends, HTTPException
from fastapi.responses import HTMLResponse
from pydantic import BaseModel, Field

from . import gameclock, rapid, sequence, termination

ROUND_NO = 7
DURATION_S = 600            # each team's market is open 10 minutes
GRACE_MS = 700
WRONG_COINS = 2
START_COINS = 3
IMMUNE_S = 8                # after being hit
COOLDOWN_S = 25             # same attacker -> same target
FREEZE_COOLDOWN_S = 45      # the same wait after a freeze, so nobody can be kept frozen
STEAL_POINTS = 30
STEAL_MAX = 2               # steals one team can buy in the round, whatever the result
FEED_SECONDS = 120          # how long an attack stays on the TV ticker

TIERS = {
    "small": {"name": "Small job", "d": 0.15, "secs": 15, "points": 10, "coins": 3},
    "medium": {"name": "Medium job", "d": 0.55, "secs": 20, "points": 20, "coins": 5},
    "big": {"name": "Big heist", "d": 0.92, "secs": 25, "points": 35, "coins": 8},
}
KINDS = ["caesar", "atbash", "stroop", "count", "odd", "math", "series"]

# id: (name, cost, kind, seconds, description)
ITEMS = {
    "freeze": ("Freeze", 5, "attack", 30, "They can't take or answer jobs for 30 s. Their job timer keeps running."),
    "flip": ("Flip", 3, "attack", 45, "Their screen turns upside down for 45 s."),
    "reverse": ("Reverse", 3, "attack", 20, "Their screen is mirrored left to right for 20 s."),
    "blackout": ("Blackout", 4, "attack", 20, "Their screen goes dark except for a small torch, 20 s."),
    "steal": ("Steal", 6, "attack", 0, f"Take up to {STEAL_POINTS} gold coins from them. Only {STEAL_MAX} steals per team."),
    "shield": ("Shield", 4, "defence", 90, "Blocks the next attack on you. Lasts 90 s."),
    "mirror": ("Mirror", 6, "defence", 60, "Bounces the next attack back at the sender. Lasts 60 s."),
}
TIMED = ("freeze", "flip", "reverse", "blackout", "shield", "mirror")
TESTERS = ("admin", "test1", "test2", "test3", "test4")


def _clock() -> float:
    """Steady clock (never jumps when WSL corrects its wall clock)."""
    return gameclock.mono()


def _ms(a: float, b: float) -> int:
    ms = int((b - a) * 1000)
    return ms if ms >= 0 else 10 ** 9   # clock restarted (reboot): treat as long ago


def _now_iso() -> str:
    return gameclock.now().isoformat()


def _make_job(tier: str) -> dict:
    t = TIERS[tier]
    rng = random.Random(secrets.randbits(64))
    kind = rng.choice(KINDS)
    q = rapid.GEN[kind](rng, t["d"])
    q.setdefault("data", {})
    return {"tier": tier, "type": q["type"], "title": q["title"], "prompt": q["prompt"], "show": q["show"],
            "options": q["options"], "data": q["data"], "answer": str(q["answer"]).upper(),
            "window_ms": t["secs"] * 1000}


class JobReq(BaseModel):
    tier: str = Field(max_length=10)


class AnswerReq(BaseModel):
    choice: str | None = Field(default=None, max_length=40)


class BuyReq(BaseModel):
    item: str = Field(max_length=12)
    target: str | None = Field(default=None, max_length=10)


def build_router(db: Callable[[], sqlite3.Connection], current_team, require_admin) -> APIRouter:
    router = APIRouter()

    def _user(conn, code: str) -> str:
        r = conn.execute("SELECT LOWER(COALESCE(username,'')) FROM teams WHERE code=?", (code,)).fetchone()
        return r[0] if r else ""

    def _is_admin(conn, code: str) -> bool:
        return _user(conn, code) == "admin"

    def _is_tester(conn, code: str) -> bool:
        return _user(conn, code) in TESTERS

    def _round_status(conn, code: str | None = None) -> str:
        return sequence.round_status(conn, ROUND_NO, code)   # rounds open one after another

    def _row(conn, code: str):
        return conn.execute("SELECT * FROM market_teams WHERE team_code=?", (code,)).fetchone()

    def _name(conn, code: str) -> str:
        r = conn.execute("SELECT name FROM teams WHERE code=?", (code,)).fetchone()
        return r["name"] if r else code

    def _fx_read(conn, code: str):
        return conn.execute("SELECT * FROM market_fx WHERE team_code=?", (code,)).fetchone()

    def _fx(conn, code: str):
        conn.execute("INSERT OR IGNORE INTO market_fx (team_code) VALUES (?)", (code,))
        return _fx_read(conn, code)

    def _net(conn, code: str) -> int:
        f = _fx_read(conn, code)
        return f["steal_net"] if f else 0

    def _total(conn, code: str) -> int:
        return conn.execute("SELECT COALESCE(SUM(score),0) FROM team_rounds WHERE team_code=?", (code,)).fetchone()[0]

    def _frozen(conn, code: str, now: float) -> bool:
        f = _fx_read(conn, code)
        return bool(f and f["freeze_until"] > now)

    def _sync_round(conn, code: str) -> None:
        mt = _row(conn, code)
        net = _net(conn, code)
        conn.execute("INSERT OR IGNORE INTO team_rounds (team_code, round_no) VALUES (?, ?)", (code, ROUND_NO))
        if mt is None:
            conn.execute("UPDATE team_rounds SET status='pending', score=?, finished_at=NULL "
                         "WHERE team_code=? AND round_no=?", (net, code, ROUND_NO))
            return
        done = mt["finished_at"] is not None
        conn.execute("UPDATE team_rounds SET status=?, score=?, finished_at=? WHERE team_code=? AND round_no=?",
                     ("completed" if done else "in_progress", mt["points"] + net, mt["finished_at"],
                      code, ROUND_NO))

    def _sweep(conn, now: float) -> None:
        """Close every market whose 10 minutes are up; time out stale jobs."""
        for mt in conn.execute("SELECT * FROM market_teams WHERE finished_at IS NULL").fetchall():
            code = mt["team_code"]
            if _ms(mt["start_mono"], now) >= DURATION_S * 1000:
                conn.execute("UPDATE market_teams SET finished_at=?, job=NULL, job_issued=NULL WHERE team_code=?",
                             (_now_iso(), code))
                _sync_round(conn, code)
            elif mt["job"] and mt["job_issued"] is not None:
                job = json.loads(mt["job"])
                if _ms(mt["job_issued"], now) > job["window_ms"] + GRACE_MS:
                    _fail(conn, code, job, None, timeout=True)

    def _fail(conn, code: str, job: dict, choice: str | None, timeout: bool) -> dict:
        conn.execute("UPDATE market_teams SET coins=MAX(0, coins-?), wrong=wrong+1, job=NULL, job_issued=NULL, "
                     "last_result=? WHERE team_code=?",
                     (WRONG_COINS, json.dumps({"correct": False, "timeout": timeout, "answer": job["answer"],
                                               "choice": choice, "tier": job["tier"]}), code))
        return {"correct": False, "timeout": timeout, "answer": job["answer"], "points": 0, "coins": -WRONG_COINS}

    def _left(until: float, now: float) -> int:
        return max(0, int((until - now) * 1000)) if until and until > now else 0

    def _feed(conn, now: float, me: str | None, limit: int = 14) -> list[dict]:
        rows = conn.execute("SELECT * FROM market_events ORDER BY id DESC LIMIT ?", (limit,)).fetchall()
        names = {r["code"]: r["name"] for r in conn.execute("SELECT code, name FROM teams")}
        return [{"id": r["id"], "attacker": r["attacker"], "attacker_name": names.get(r["attacker"], "?"),
                 "target": r["target"], "target_name": names.get(r["target"], "?"), "item": r["item"],
                 "result": r["result"], "amount": r["amount"], "age_ms": _ms(r["at_mono"], now),
                 "at": r["at_iso"], "mine": me in (r["attacker"], r["target"])} for r in rows]

    def _targets(conn, code: str, now: float) -> list[dict]:
        tester = _is_tester(conn, code)
        out_of_hunt = termination.codes(conn)
        out = []
        for t in conn.execute("SELECT code, name, LOWER(COALESCE(username,'')) AS u FROM teams "
                              "WHERE code<>? ORDER BY name", (code,)).fetchall():
            if (t["u"] in TESTERS) != tester or t["code"] in out_of_hunt:
                continue
            f = _fx_read(conn, t["code"])
            cool = 0
            for e in conn.execute("SELECT item='freeze' AS frz, MAX(at_mono) AS last FROM market_events "
                                  "WHERE attacker=? AND target=? GROUP BY frz", (code, t["code"])).fetchall():
                wait = FREEZE_COOLDOWN_S if e["frz"] else COOLDOWN_S
                cool = max(cool, wait * 1000 - _ms(e["last"], now))
            playing = conn.execute("SELECT MAX(round_no) FROM team_rounds WHERE team_code=? AND status='in_progress'",
                                   (t["code"],)).fetchone()[0]
            out.append({"code": t["code"], "team_name": t["name"], "points": _total(conn, t["code"]),
                        "immune_ms": _left(f["immune_until"], now) if f else 0, "cooldown_ms": cool,
                        "frozen": bool(f and f["freeze_until"] > now), "round": playing or 0})
        return out

    def _state(conn, code: str) -> dict:
        now = _clock()
        _sweep(conn, now)
        mt = _row(conn, code)
        base = {"round_status": _round_status(conn, code), "started": mt is not None, "finished": False,
                "duration_ms": DURATION_S * 1000, "remaining_ms": 0, "coins": 0, "points": 0, "solved": 0,
                "wrong": 0, "effects": {}, "job": None, "last_result": None, "is_admin": _is_admin(conn, code),
                "tiers": [{"id": k, **{x: v[x] for x in ("name", "secs", "points", "coins")}}
                          for k, v in TIERS.items()],
                "shop": [{"id": k, "name": v[0], "cost": v[1], "kind": v[2], "secs": v[3], "desc": v[4],
                          "left": max(0, STEAL_MAX - (mt["steals"] if mt else 0)) if k == "steal" else None}
                         for k, v in ITEMS.items()],
                "targets": [], "feed": _feed(conn, now, code), "my_code": code,
                "immune_s": IMMUNE_S, "cooldown_s": COOLDOWN_S}
        if mt is None:
            return base
        f = _fx_read(conn, code)
        out = {**base, "finished": mt["finished_at"] is not None, "coins": mt["coins"],
               "points": mt["points"] + _net(conn, code), "solved": mt["solved"], "wrong": mt["wrong"],
               "remaining_ms": 0 if mt["finished_at"] else max(0, DURATION_S * 1000 - _ms(mt["start_mono"], now)),
               "effects": {k: _left(f[f"{k}_until"], now) for k in TIMED if f and _left(f[f"{k}_until"], now) > 0},
               "last_result": json.loads(mt["last_result"]) if mt["last_result"] else None}
        if not out["finished"]:
            out["targets"] = _targets(conn, code, now)
        if mt["job"] and mt["job_issued"] is not None:
            job = json.loads(mt["job"])
            pub = {k: v for k, v in job.items() if k != "answer"}
            pub["remaining_ms"] = max(0, job["window_ms"] - _ms(mt["job_issued"], now))
            out["job"] = pub
        return out

    def _open(conn, code: str):
        _sweep(conn, _clock())
        mt = _row(conn, code)
        if mt is None:
            raise HTTPException(409, "Start Round 7 first")
        if mt["finished_at"]:
            raise HTTPException(409, "The market has closed for your team")
        if _round_status(conn, code) == "closed":
            raise HTTPException(409, "Round 7 is closed")
        return mt

    def _apply(conn, victim: str, item: str, now: float, gainer: str) -> int:
        """Land an attack on victim. Returns points moved (steal)."""
        amount = 0
        _fx(conn, victim)
        _fx(conn, gainer)
        if item == "steal":
            amount = min(STEAL_POINTS, max(0, _total(conn, victim)))
            conn.execute("UPDATE market_fx SET steal_net=steal_net-? WHERE team_code=?", (amount, victim))
            conn.execute("UPDATE market_fx SET steal_net=steal_net+? WHERE team_code=?", (amount, gainer))
            _sync_round(conn, gainer)
        else:
            secs = ITEMS[item][3]
            conn.execute(f"UPDATE market_fx SET {item}_until=MAX({item}_until, ?) WHERE team_code=?",
                         (now + secs, victim))
        conn.execute("UPDATE market_fx SET immune_until=? WHERE team_code=?", (now + IMMUNE_S, victim))
        _sync_round(conn, victim)
        return amount

    def _log(conn, now, attacker, target, item, result, amount=0) -> None:
        conn.execute("INSERT INTO market_events (at_mono, at_iso, attacker, target, item, result, amount) "
                     "VALUES (?, ?, ?, ?, ?, ?, ?)", (now, _now_iso(), attacker, target, item, result, amount))

    # ------------------------------------------------------------- team API
    @router.get("/api/market/state")
    def state(team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            return _state(conn, team.code)

    @router.post("/api/market/start")
    def start(team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            if _row(conn, team.code) is None:
                if _round_status(conn, team.code) != "live":
                    raise HTTPException(409, "Round 7 is still sealed. Finish the rounds before it first, or wait for the organisers.")
                conn.execute("INSERT INTO market_teams (team_code, started_at, start_mono, coins) VALUES (?, ?, ?, ?)",
                             (team.code, _now_iso(), _clock(), START_COINS))
                _sync_round(conn, team.code)
            return _state(conn, team.code)

    @router.post("/api/market/job")
    def take_job(req: JobReq, team=Depends(current_team)) -> dict:
        if req.tier not in TIERS:
            raise HTTPException(422, "Unknown job size")
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            mt = _open(conn, team.code)
            now = _clock()
            if _frozen(conn, team.code, now):
                raise HTTPException(409, "You are FROZEN. Wait it out.")
            if not mt["job"]:
                conn.execute("UPDATE market_teams SET job=?, job_issued=?, last_result=NULL WHERE team_code=?",
                             (json.dumps(_make_job(req.tier)), now, team.code))
            return _state(conn, team.code)

    @router.post("/api/market/answer")
    def answer(req: AnswerReq, team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            mt = _open(conn, team.code)
            now = _clock()
            if not mt["job"]:
                raise HTTPException(409, "That job is gone (its time ran out).")
            if _frozen(conn, team.code, now):
                raise HTTPException(409, "You are FROZEN. Wait it out (your job timer keeps running).")
            job = json.loads(mt["job"])
            choice = (req.choice or "").strip().upper() or None
            if _is_admin(conn, team.code):           # TESTING: admin skip
                choice = job["answer"]
            late = _ms(mt["job_issued"], now) > job["window_ms"] + GRACE_MS
            if not late and choice == job["answer"]:
                t = TIERS[job["tier"]]
                conn.execute("UPDATE market_teams SET points=points+?, coins=coins+?, solved=solved+1, job=NULL, "
                             "job_issued=NULL, last_result=? WHERE team_code=?",
                             (t["points"], t["coins"], json.dumps({"correct": True, "points": t["points"],
                                                                     "coins": t["coins"], "tier": job["tier"],
                                                                     "answer": job["answer"]}), team.code))
                verdict = {"correct": True, "timeout": False, "answer": job["answer"],
                           "points": t["points"], "coins": t["coins"]}
            else:
                verdict = _fail(conn, team.code, job, choice, timeout=late)
            _sync_round(conn, team.code)
            return {**verdict, "state": _state(conn, team.code)}

    @router.post("/api/market/buy")
    def buy(req: BuyReq, team=Depends(current_team)) -> dict:
        if req.item not in ITEMS:
            raise HTTPException(422, "Unknown item")
        name, cost, kind, secs, _ = ITEMS[req.item]
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            mt = _open(conn, team.code)
            now = _clock()
            if mt["coins"] < cost:
                raise HTTPException(409, f"{name} costs {cost} silver. You have {mt['coins']}.")
            if _frozen(conn, team.code, now):
                raise HTTPException(409, "You are FROZEN. The market won't serve you yet.")
            me = team.code
            if kind == "defence":
                if _fx(conn, me)[f"{req.item}_until"] > now:
                    raise HTTPException(409, f"Your {name.lower()} is already up.")
                conn.execute("UPDATE market_teams SET coins=coins-? WHERE team_code=?", (cost, me))
                conn.execute(f"UPDATE market_fx SET {req.item}_until=? WHERE team_code=?", (now + secs, me))
                return {"result": "armed", "message": f"{name} is up for {secs} s.", "state": _state(conn, me)}

            target = (req.target or "").strip().upper()
            if target == me:
                raise HTTPException(422, "Pick a rival team, not yourself")
            tgt = next((t for t in _targets(conn, me, now) if t["code"] == target), None)
            if tgt is None:
                raise HTTPException(409, "You can't target that team")
            if tgt["immune_ms"] > 0:
                raise HTTPException(409, f"{tgt['team_name']} was just hit and is immune for "
                                         f"{tgt['immune_ms'] // 1000 + 1} s more")
            if tgt["cooldown_ms"] > 0:
                raise HTTPException(409, f"You hit {tgt['team_name']} a moment ago. Wait "
                                         f"{tgt['cooldown_ms'] // 1000 + 1} s.")
            if req.item == "steal" and mt["steals"] >= STEAL_MAX:
                raise HTTPException(409, f"You have used both of your steals ({STEAL_MAX} per team).")
            conn.execute("UPDATE market_teams SET coins=coins-?, steals=steals+? WHERE team_code=?",
                         (cost, 1 if req.item == "steal" else 0, me))
            trow = _fx(conn, target)
            tname = tgt["team_name"]
            if trow["mirror_until"] > now:
                conn.execute("UPDATE market_fx SET mirror_until=0 WHERE team_code=?", (target,))
                amount = _apply(conn, me, req.item, now, gainer=target)
                _log(conn, now, me, target, req.item, "reflected", amount)
                msg = f"{tname} had a MIRROR. Your {name.lower()} bounced back at you!"
                result = "reflected"
            elif trow["shield_until"] > now:
                conn.execute("UPDATE market_fx SET shield_until=0, immune_until=? WHERE team_code=?",
                             (now + IMMUNE_S, target))
                _log(conn, now, me, target, req.item, "blocked")
                msg = f"{tname} had a SHIELD. Your {name.lower()} was blocked."
                result = "blocked"
            else:
                amount = _apply(conn, target, req.item, now, gainer=me)
                _log(conn, now, me, target, req.item, "hit", amount)
                msg = (f"You stole {amount} gold coins from {tname}!" if req.item == "steal"
                       else f"{name} hit {tname}!")
                result = "hit"
            return {"result": result, "message": msg, "state": _state(conn, me)}

    @router.get("/api/market/fx")
    def fx(team=Depends(current_team)) -> dict:
        """Effects on this team right now, and the latest attacks on it. Polled by
        every screen of the app, so sabotage lands whatever round a team is in."""
        with closing(db()) as conn:
            now = _clock()
            f = _fx_read(conn, team.code)
            effects = {k: _left(f[f"{k}_until"], now) for k in TIMED if f and _left(f[f"{k}_until"], now) > 0}
            names = {r["code"]: r["name"] for r in conn.execute("SELECT code, name FROM teams")}
            events = [{"id": r["id"], "attacker_name": names.get(r["attacker"], "?"), "item": r["item"],
                       "result": r["result"], "amount": r["amount"], "age_ms": _ms(r["at_mono"], now)}
                      for r in conn.execute("SELECT * FROM market_events WHERE target=? ORDER BY id DESC LIMIT 6",
                                            (team.code,))]
            return {"effects": effects, "events": events}

    # TESTING: admin/admin helpers
    @router.post("/api/market/admin/coins")
    def admin_coins(team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            if not _is_admin(conn, team.code):
                raise HTTPException(403, "Only the admin test account can do this")
            _open(conn, team.code)
            conn.execute("UPDATE market_teams SET coins=coins+20 WHERE team_code=?", (team.code,))
            return _state(conn, team.code)

    @router.post("/api/market/admin/finish")
    def admin_finish(team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            if not _is_admin(conn, team.code):
                raise HTTPException(403, "Only the admin test account can do this")
            _open(conn, team.code)
            conn.execute("UPDATE market_teams SET start_mono=? WHERE team_code=?",
                         (_clock() - DURATION_S - 1, team.code))
            return _state(conn, team.code)

    @router.post("/api/market/admin/restart")
    def admin_restart(team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            if not _is_tester(conn, team.code):
                raise HTTPException(403, "Only test accounts can restart")
            _wipe(conn, team.code)
            _sync_round(conn, team.code)
            return _state(conn, team.code)

    def _wipe(conn, code: str) -> None:
        conn.execute("DELETE FROM market_events WHERE attacker=? OR target=?", (code, code))
        conn.execute("DELETE FROM market_teams WHERE team_code=?", (code,))
        conn.execute("DELETE FROM market_fx WHERE team_code=?", (code,))

    # ------------------------------------------------------------ organisers
    @router.get("/api/admin/market/overview", dependencies=[Depends(require_admin)])
    def overview() -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            now = _clock()
            _sweep(conn, now)
            rows = conn.execute("SELECT t.code, t.name, m.*, r.score AS r7 FROM teams t LEFT JOIN market_teams m "
                                "ON m.team_code=t.code LEFT JOIN team_rounds r ON r.team_code=t.code AND r.round_no=? "
                                "ORDER BY t.created_at", (ROUND_NO,)).fetchall()
            teams = [{"code": r["code"], "team_name": r["name"], "started": r["start_mono"] is not None,
                      "finished": bool(r["finished_at"]), "coins": r["coins"] or 0,
                      "points": r["r7"] or 0, "solved": r["solved"] or 0, "wrong": r["wrong"] or 0,
                      "remaining_ms": 0 if r["start_mono"] is None or r["finished_at"]
                      else max(0, DURATION_S * 1000 - _ms(r["start_mono"], now))} for r in rows]
            return {"round_status": _round_status(conn), "teams": teams, "feed": _feed(conn, now, None, 30)}

    @router.post("/api/admin/market/reset/{code}", dependencies=[Depends(require_admin)])
    def reset(code: str) -> dict:
        code = code.strip().upper()
        with closing(db()) as conn, conn:
            _wipe(conn, code)
            _sync_round(conn, code)
        return {"team": code, "reset": True}

    @router.get("/api/admin/market-console", response_class=HTMLResponse)
    def console() -> str:
        return CONSOLE_HTML

    return router


def tv_feed(conn: sqlite3.Connection) -> list[dict]:
    """Recent attacks for the TV ticker (the hidden admin team left out)."""
    try:
        rows = conn.execute("SELECT * FROM market_events ORDER BY id DESC LIMIT 8").fetchall()
    except sqlite3.Error:
        return []
    names = {r["code"]: r["name"] for r in conn.execute(
        "SELECT code, name FROM teams WHERE LOWER(COALESCE(username,'')) <> 'admin'")}
    now = _clock()
    out = []
    for r in rows:
        age = _ms(r["at_mono"], now)
        if age > FEED_SECONDS * 1000 or r["attacker"] not in names or r["target"] not in names:
            continue
        out.append({"id": r["id"], "attacker_name": names[r["attacker"]], "target_name": names[r["target"]],
                    "item": r["item"], "result": r["result"], "amount": r["amount"], "age_ms": age})
    return out


def progress_rows(conn: sqlite3.Connection) -> list[tuple[str, int]]:
    """(team, minutes gone) for the live progress meters."""
    try:
        rows = conn.execute("SELECT team_code, start_mono, finished_at FROM market_teams").fetchall()
    except sqlite3.Error:
        return []
    now = _clock()
    mins = DURATION_S // 60
    return [(r["team_code"], mins if r["finished_at"] else min(mins, _ms(r["start_mono"], now) // 60000))
            for r in rows]


def init_tables(conn: sqlite3.Connection) -> None:
    conn.executescript(
        """
        CREATE TABLE IF NOT EXISTS market_teams (
            team_code      TEXT PRIMARY KEY REFERENCES teams(code) ON DELETE CASCADE,
            started_at     TEXT NOT NULL,
            start_mono     REAL NOT NULL,
            finished_at    TEXT,
            coins          INTEGER NOT NULL DEFAULT 0,
            points         INTEGER NOT NULL DEFAULT 0,
            solved         INTEGER NOT NULL DEFAULT 0,
            wrong          INTEGER NOT NULL DEFAULT 0,
            job            TEXT,
            job_issued     REAL,
            last_result    TEXT,
            steals         INTEGER NOT NULL DEFAULT 0,
            freeze_until   REAL NOT NULL DEFAULT 0,
            flip_until     REAL NOT NULL DEFAULT 0,
            reverse_until  REAL NOT NULL DEFAULT 0,
            blackout_until REAL NOT NULL DEFAULT 0,
            shield_until   REAL NOT NULL DEFAULT 0,
            mirror_until   REAL NOT NULL DEFAULT 0,
            immune_until   REAL NOT NULL DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS market_fx (
            team_code      TEXT PRIMARY KEY REFERENCES teams(code) ON DELETE CASCADE,
            freeze_until   REAL NOT NULL DEFAULT 0,
            flip_until     REAL NOT NULL DEFAULT 0,
            reverse_until  REAL NOT NULL DEFAULT 0,
            blackout_until REAL NOT NULL DEFAULT 0,
            shield_until   REAL NOT NULL DEFAULT 0,
            mirror_until   REAL NOT NULL DEFAULT 0,
            immune_until   REAL NOT NULL DEFAULT 0,
            steal_net      INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS market_events (
            id        INTEGER PRIMARY KEY AUTOINCREMENT,
            at_mono   REAL NOT NULL,
            at_iso    TEXT NOT NULL,
            attacker  TEXT NOT NULL REFERENCES teams(code) ON DELETE CASCADE,
            target    TEXT NOT NULL REFERENCES teams(code) ON DELETE CASCADE,
            item      TEXT NOT NULL,
            result    TEXT NOT NULL,
            amount    INTEGER NOT NULL DEFAULT 0
        );
        """
    )
    # databases made before Reverse and the steal limit
    for table, col, decl in (("market_teams", "steals", "INTEGER NOT NULL DEFAULT 0"),
                             ("market_fx", "reverse_until", "REAL NOT NULL DEFAULT 0")):
        if col not in {r[1] for r in conn.execute(f"PRAGMA table_info({table})")}:
            conn.execute(f"ALTER TABLE {table} ADD COLUMN {col} {decl}")


CONSOLE_HTML = """<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1">
<title>Black Market - organiser console</title>
<style>
body{font:15px system-ui,sans-serif;background:#0b0f1a;color:#ede6d6;margin:0;padding:24px;max-width:1080px}
h1{font-size:20px;color:#e8b64c;margin:0 0 4px}h2{font-size:15px;color:#e8b64c;margin:22px 0 6px}p{color:#8a93a8;margin:4px 0 16px}
input,button{font:inherit;padding:8px 12px;border-radius:8px;border:1px solid #2a3348;background:#151c2c;color:#ede6d6}
button{cursor:pointer}button.go{background:#e8b64c;color:#0b0f1a;border:0;font-weight:700}
table{width:100%;border-collapse:collapse;margin-top:12px}th,td{padding:8px 10px;border-bottom:1px solid #2a3348;text-align:left}
th{color:#8a93a8;font-weight:600;font-size:12px;letter-spacing:1px;text-transform:uppercase}
.pill{padding:3px 10px;border-radius:99px;font-size:12px;background:#2a3348}.live{background:#1d5b4f;color:#9ff0e2}
.err{color:#e5675b;margin-top:10px}.row{display:flex;gap:10px;align-items:center;flex-wrap:wrap}
.hit{color:#e5675b}.blocked{color:#7fb7ff}.reflected{color:#c79bff}
</style>
<h1>Black Market - Round 7 console</h1><p>Every team that starts gets 10 minutes. Open the round when all teams are ready, so they play at the same time.</p>
<div class=row><input id=key type=password placeholder="Organiser key" size=26>
<button class=go onclick="save()">Connect</button>
<span id=st class=pill>unknown</span>
<button onclick="setRound('live')">Open round 7</button><button onclick="setRound('closed')">Close round 7</button></div>
<div id=err class=err></div>
<table><thead><tr><th>Team</th><th>Code</th><th>Time left</th><th>Jobs</th><th>Silver</th><th>Gold</th><th></th></tr></thead><tbody id=rows></tbody></table>
<h2>Attack log</h2><div id=feed></div>
<script>
const $=id=>document.getElementById(id);
let key=localStorage.getItem('wc_key')||'';$('key').value=key;
function save(){key=$('key').value.trim();localStorage.setItem('wc_key',key);load()}
async function call(path,method='GET',body){
  const r=await fetch(path,{method,headers:{'X-Admin-Key':key,'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined});
  if(!r.ok){let m='Error '+r.status;try{m=(await r.json()).detail||m}catch(e){}throw new Error(m)}
  return r.json();
}
async function setRound(s){try{await call('/api/admin/rounds/7','PUT',{status:s});load()}catch(e){$('err').textContent=e.message}}
async function reset(c){if(!confirm('Reset '+c+' in Round 7?'))return;try{await call('/api/admin/market/reset/'+c,'POST');load()}catch(e){$('err').textContent=e.message}}
function mmss(ms){const s=Math.ceil(ms/1000);return Math.floor(s/60)+':'+String(s%60).padStart(2,'0')}
async function load(){
  if(!key)return;
  try{
    const d=await call('/api/admin/market/overview');$('err').textContent='';
    $('st').textContent='round 7: '+d.round_status;$('st').className='pill '+(d.round_status==='live'?'live':'');
    $('rows').innerHTML=d.teams.map(t=>'<tr><td>'+esc(t.team_name)+'</td><td>'+t.code+'</td><td>'+(!t.started?'not started':t.finished?'finished':mmss(t.remaining_ms))+
      '</td><td>'+t.solved+' right, '+t.wrong+' wrong</td><td>'+t.coins+'</td><td>'+t.points+'</td><td>'+(t.started?'<button onclick="reset(\\''+t.code+'\\')">Reset</button>':'')+'</td></tr>').join('');
    $('feed').innerHTML=d.feed.map(f=>'<div class='+f.result+'>'+esc(f.at.slice(11,19))+'  '+esc(f.attacker_name)+' &rarr; '+esc(f.target_name)+': '+f.item+' ('+f.result+(f.amount?', '+f.amount+' gold':'')+')</div>').join('')||'<p>No attacks yet.</p>';
  }catch(e){$('err').textContent=e.message}
}
function esc(s){return String(s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]))}
load();setInterval(load,4000);
</script>"""
