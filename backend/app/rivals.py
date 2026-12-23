"""Round finishes of the other teams, polled by every logged-in team (GET /api/rivals)."""
from __future__ import annotations

import threading
import time

_lock = threading.Lock()
_board: dict | None = None
_built = 0.0


def board(build) -> dict:
    """One snapshot shared by every team for a second, so their polls cost one build."""
    global _board, _built
    with _lock:
        now = time.monotonic()
        if _board is None or now - _built >= 1:
            _board, _built = build(), now
        return _board


def news(board: dict, my_code: str, excluded: set[str]) -> dict:
    """What one team is told. No answers, scores or usernames."""
    last = max(r["number"] for r in board["rounds"])
    my_round, ranks, finishes = None, {}, []
    for t in board["teams"]:
        ranks[t["code"]] = t["rank"]
        access = {r["round"]: r["access"] for r in t["rounds"]}
        if t["code"] == my_code:
            my_round = next((n for n in sorted(access) if access[n] == "playing"), None)
        if t["code"] in excluded:
            continue
        for r in t["rounds"]:
            if r["status"] == "completed":
                n = r["round"]
                finishes.append({
                    "code": t["code"], "name": t["team_name"], "round": n, "place": 0,
                    "at": r["finished_at"] or "",
                    "reached_final": n == last - 1 and access.get(last) in ("open", "playing", "done"),
                    "hunt_done": n == last,
                })
    finishes.sort(key=lambda f: (not f["at"], f["at"]))
    places: dict[int, int] = {}
    for f in finishes:
        places[f["round"]] = f["place"] = places.get(f["round"], 0) + 1
    return {"my_code": my_code, "my_round": my_round, "ranks": ranks, "finishes": finishes,
            "final_call": board.get("final_call")}
