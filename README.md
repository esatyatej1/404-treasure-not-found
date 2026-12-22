# 4̶0̶4̶ : TREASURE NOT FOUND

**An online treasure hunt game for the office, made for events and festival seasons.**

Teams of five log in, crack ten rounds of puzzles one after another, sabotage each other, run around the office scanning QR codes, and finally try to talk a password out of five AI guards. A live leaderboard runs on the TV, and the winner gets an animated treasure-chest reveal.

Use it for Diwali, Christmas, New Year, annual days, team outings or any day the office needs some fun.

## At a glance

| | |
|---|---|
| **Players** | Up to 10 teams, exactly 5 people each (leader + 4 members) |
| **Rounds** | 10, opened in sequence for each team |
| **Teams play on** | One laptop with a browser, plus phones for Rounds 8 and 9 |
| **Organisers need** | One host PC, and a TV or projector for the leaderboard |
| **Winner** | Most total points. Level teams share the place |

## The ten rounds

| # | Round | What teams do |
|---|---|---|
| 1 | **Whisper Chain** | Decode words from Morse code audio |
| 2 | **Hidden Clue Images** | Spot differences, reveal a faint message, count shapes |
| 3 | **Code Breaker** | Climb a ladder of ciphers, then open a four-lock vault |
| 4 | **Shifting Maze** | Escape three mazes whose tiles keep turning |
| 5 | **Rapid Fire Gauntlet** | Answer 20 quick questions against the clock |
| 6 | **Shadow Lab** | Solve 12 timed 3D block puzzles |
| 7 | **Black Market** | Earn coins and spend them on sabotaging other teams |
| 8 | **Ghost Signal** | Hunt for real QR stickers hidden around the office |
| 9 | **Five Keys** | Co-op: four phones and a laptop each show part of the answer |
| 10 | **The Guardian** | Talk five AI guards into giving up their passwords |

## How it is built

```
Browser / phones ──> share_server.py (8081) ──> FastAPI backend (8000) ──> SQLite
                     serves the Flutter app      game logic and scoring
```

| Folder or file | Contents |
|---|---|
| `frontend/` | Flutter web app |
| `backend/` | FastAPI backend, one Python module per round, plus puzzle data |
| `share_server.py` | Serves the built app and forwards `/api` to the backend |
| `START_ALL.bat` | One-click start on the original event PC |
| `DEV_FRONTEND.bat` | Runs the app in Chrome with hot reload |
| `cloudflare_tunnel/` | Config for the optional public address (credentials not included) |
| `whisper_chain/`, `spot_hunt/`, `ghost_signal/` | Puzzle builders and tests |
| Other round folders, `hunt_sequence/` | Tests for the remaining rounds, round order and winner |

## Setup

### 1. Install

- [Flutter](https://docs.flutter.dev/get-started/install) with Dart 3.12.2 or newer
- Python 3 on the host PC
- On Windows: WSL with **Ubuntu-22.04**, including `python3-venv` (the backend runs there)

### 2. Set your own logins

Do this **before the first start**. In `backend/app/main.py`, change:

- the `ADMIN_KEY` default, or set the `ADMIN_KEY` environment variable
- the passwords of the `admin` and `test1` to `test4` accounts in `init_db()`

These accounts are created with the database, so later edits do not change them. The `admin` account has full organiser powers and can see every answer.

### 3. Start the backend

In a WSL, Linux or macOS terminal, from the repo folder:

```bash
bash backend/run.sh
```

The first run creates a virtual environment and installs the packages. Check that <http://localhost:8000/api/health> answers.

### 4. Build and serve the app

In a second terminal on the host PC, from the repo folder:

```bash
cd frontend
flutter pub get
flutter build web --dart-define=API_BASE=same-origin
cd ..
python share_server.py 8081
```

Open <http://localhost:8081>. Others on the same network can use `http://<host-pc-ip>:8081`; allow port 8081 through the firewall if they cannot connect.

### 5. Turn on the AI guards (optional)

Round 10 uses Claude Haiku through the Anthropic API. Set `ANTHROPIC_API_KEY` before starting the backend, or put the key in `backend/data/anthropic_key.txt` (ignored by git). If the key is not tied to a single workspace, also set `ANTHROPIC_WORKSPACE_ID`.

Without a key the round still works, using scripted guard replies.

### 6. Public address (optional)

Phones that are not on the office Wi-Fi need a public address. Create your own Cloudflare Tunnel to `http://127.0.0.1:8081` and update `cloudflare_tunnel/config.yml`. Also replace `https://treasurehunt.xarvis.online` in `frontend/lib/keys_screen.dart` and `frontend/lib/round_console_screen.dart`, then rebuild the app. QR codes use this address.

### One-click start on Windows

`START_ALL.bat` builds the app and starts the backend, app and tunnel. It is written for the original event PC: it expects the backend at `~/treasure-hunt-2026/backend` in WSL `Ubuntu-22.04`, plus the Cloudflare credentials. Adjust those paths and the address before using it elsewhere.

## Running the event

**Before the day**

1. Edit `ghost_signal/locations.json` with places in your own office, then install it: `python3 ghost_signal/build_ghost.py --backend backend`.
2. Log in as `admin`, open **ORGANISER**, then the Round 8 console. Enter your final address, download the sticker PDF, and print it.
3. Put up the stickers and scan a few with a phone.
4. Play through with a test account, then reset all progress from the organiser page.

**On the day**

1. Open the dashboard on the TV.
2. Register the teams. Each team's username and password are **shown only once**, so note them down.
3. In the organiser page, start the hunt. Rounds then unlock one by one for each team.
4. If a team gets stuck, open that round's console and use **Let them move on**.
5. The winner reveal plays when every team finishes, or when you end the hunt.

## Good to know

- This repo contains **all puzzle answers**. Keep it private from players.
- Game data lives in `backend/data/hunt.db`. Organiser resets save a backup in `backend/data/backups/` first.
- The tests register teams and change scores. Run them only against a throwaway copy of the backend. Usage is at the top of each test file, and their organiser key must match yours.
- The puzzle builders contain paths from the original PC. Update them before regenerating puzzles.
