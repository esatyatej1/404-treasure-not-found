"""Install Ghost Signal (Round 8) locations into the backend.

Checks locations.json, gives every sticker a 4-letter code (kept in codes.json,
so codes never change once stickers are printed), then copies both files to
the backend's data/ghost/ folder. The backend reloads them on its next request.

Run in WSL:
  python3 build_ghost.py                 # keep existing codes, add any missing
  python3 build_ghost.py --new-codes     # new codes for every sticker (reprint all!)
  python3 build_ghost.py --backend /path/to/backend   # install into another backend copy
"""
from __future__ import annotations

import json
import secrets
import shutil
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
BACKEND = Path("/home/satya/treasure-hunt-2026/backend")
N_BEACONS, N_DECOYS = 20, 4
ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"  # no 0/O/1/I


def fail(msg: str) -> None:
    print("ERROR:", msg)
    sys.exit(1)


def main() -> None:
    args = sys.argv[1:]
    backend = BACKEND
    if "--backend" in args:
        backend = Path(args[args.index("--backend") + 1])
    loc = json.loads((HERE / "locations.json").read_text(encoding="utf-8"))

    beacons, decoys, ghost = loc.get("beacons", []), loc.get("decoys", []), loc.get("ghost_room")
    if len(beacons) != N_BEACONS:
        fail(f"need exactly {N_BEACONS} beacons, found {len(beacons)}")
    if len(decoys) != N_DECOYS:
        fail(f"need exactly {N_DECOYS} decoys, found {len(decoys)}")
    if not ghost:
        fail("ghost_room is missing")
    for i, b in enumerate(beacons, 1):
        for key in ("name", "riddle", "spot"):
            if not str(b.get(key, "")).strip():
                fail(f"beacon {i} has no {key}")
        letters = sum(ch.isalpha() for ch in b["riddle"])
        if letters < 20:
            fail(f"beacon {i} ({b['name']}): riddle is too short")
        if letters > 90:
            print(f"warning: beacon {i} ({b['name']}) riddle is long ({letters} letters); "
                  "number ciphers will make it very long on a phone")
    for key in ("name", "riddle", "spot"):
        if not str(ghost.get(key, "")).strip():
            fail(f"ghost_room has no {key}")
    names = [b["name"] for b in beacons] + [d["name"] for d in decoys] + [ghost["name"]]
    if len({n.lower() for n in names}) != len(names):
        fail("two places have the same name")

    ids = [f"B{i}" for i in range(1, N_BEACONS + 1)] + [f"D{i}" for i in range(1, N_DECOYS + 1)] + ["G"]
    codes_path = HERE / "codes.json"
    codes: dict[str, str] = {}
    if codes_path.exists() and "--new-codes" not in args:
        codes = {k: v for k, v in json.loads(codes_path.read_text()).items() if k in ids}
    used = set(codes.values())
    for sid in ids:
        if sid not in codes:
            while True:
                c = "".join(secrets.choice(ALPHABET) for _ in range(4))
                if c not in used:
                    break
            codes[sid] = c
            used.add(c)
    codes_path.write_text(json.dumps(codes, indent=2) + "\n")

    target = backend / "data" / "ghost"
    target.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(HERE / "locations.json", target / "locations.json")
    shutil.copyfile(codes_path, target / "codes.json")
    print(f"installed {N_BEACONS} beacons, {N_DECOYS} decoys and the ghost room into {target}")
    for sid, name in zip(ids, names):
        print(f"  {sid:>3}  {codes[sid]}  {name}")


if __name__ == "__main__":
    main()
