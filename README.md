<div align="center">

<img src="docs/images/banner.svg" alt="404: Treasure Not Found. An old treasure map with a turning compass and a ship sailing to a red X." width="100%">

# 🏴‍☠️ 4̶0̶4̶ : TREASURE NOT FOUND

### The online treasure hunt game for your office 🎉

**Made for events and festival seasons.** Ten rounds of ciphers, mazes, sabotage and QR hunting,<br>with a live leaderboard on the TV and one treasure chest at the end.

![Rounds](https://img.shields.io/badge/🗺️_Rounds-10-8F2C1A?style=for-the-badge)
![Teams](https://img.shields.io/badge/👥_Teams-10_×_5-7A5A2E?style=for-the-badge)
![Flutter](https://img.shields.io/badge/Flutter-Web-02569B?style=for-the-badge&logo=flutter&logoColor=white)
![FastAPI](https://img.shields.io/badge/FastAPI-Backend-009688?style=for-the-badge&logo=fastapi&logoColor=white)

[🎮 The game](#-the-game) · [🧭 Rounds](#-the-ten-rounds) · [📸 Screens](#-see-it-in-action) · [🚀 Setup](#-setup) · [🎪 Run the event](#-run-the-event) · [🆘 Help](#-troubleshooting)

</div>

---

## 🎮 The game

Teams of five log in and work through ten sealed rounds. Finishing one reveals the next. They decode, race, sabotage their rivals, run around the office scanning QR codes, and finally try to talk five AI guards out of their passwords.

**Finish every round, then most gold wins** 🏆 Crews that finish rank above crews that don't, and level crews are split by playing time. Then the TV opens the chest:

<div align="center">
<img src="docs/images/winner-reveal.gif" alt="The winner reveal: third place, second place, then a treasure chest bursts open and names the winning team" width="640">
</div>

### 🪔 When to play

🪔 Diwali · 🎄 Christmas · 🎆 New Year · 🎂 Company anniversary · 🏖️ Team outing · 😎 Any Friday that needs saving

### 🎒 What you need

| | |
|---|---|
| 👥 **Players** | Up to 10 teams of exactly 5 (a leader and 4 members) |
| 💻 **Each team** | One laptop with a browser, plus 4 phones for Round 9. Any phone can scan the stickers in Round 8 |
| 🖥️ **Organisers** | One host PC, and a TV or projector for the leaderboard |
| 🖨️ **Round 8** | Printed QR stickers and a few good hiding places |

## 🧭 The ten rounds

| | Round | The challenge |
|:-:|---|---|
| 1 | 🎧 **Whisper Chain** | Decode secret words from Morse code audio |
| 2 | 🔍 **Hidden Clue Images** | Spot the differences, reveal a faint message, count the shapes |
| 3 | 🔐 **Code Breaker** | Climb a ladder of ciphers, then crack a four-lock vault |
| 4 | 🌀 **Shifting Maze** | Escape three mazes whose tiles keep turning |
| 5 | ⚡ **Rapid Fire Gauntlet** | 20 questions, 6 seconds each |
| 6 | 🧊 **Shadow Lab** | Solve 12 timed 3D block puzzles |
| 7 | 💰 **Black Market** | Earn silver, then freeze, flip, black out or rob your rivals |
| 8 | 👻 **Ghost Signal** | Hunt real QR stickers around the office, and avoid the decoys |
| 9 | 🗝️ **Five Keys** | Four phones and a laptop each show only part of the answer |
| 10 | 🤖 **The Guardian** | Charm, trick or out-riddle five AI guards |

> [!TIP]
> 😈 Black Market attacks can hit **any** team, whichever round it is playing.

## 📸 See it in action

<table>
<tr>
<td width="50%" align="center"><img src="docs/images/entrance.png" alt="Entrance screen with team login on a treasure map"><br>🚪 <b>The entrance</b></td>
<td width="50%" align="center"><img src="docs/images/leaderboard.png" alt="Live leaderboard with six demo teams and their round scores"><br>📺 <b>Live TV leaderboard</b></td>
</tr>
<tr>
<td align="center"><img src="docs/images/team-map.png" alt="A team's list of rounds, with later rounds still sealed"><br>🗺️ <b>A team's map</b></td>
<td align="center"><img src="docs/images/shifting-maze.png" alt="A maze with turning teal tiles"><br>🌀 <b>Shifting Maze</b></td>
</tr>
<tr>
<td align="center"><img src="docs/images/shadow-lab.png" alt="A 3D block puzzle asking how many blocks make up the solid"><br>🧊 <b>Shadow Lab</b></td>
<td align="center"><img src="docs/images/black-market.png" alt="Jobs to earn coins and a shop of attacks"><br>💰 <b>Black Market</b></td>
</tr>
<tr>
<td colspan="2" align="center"><img src="docs/images/the-guardian.png" alt="Chatting with an AI guard, with the password hidden" width="60%"><br>🤖 <b>The Guardian</b></td>
</tr>
</table>

<div align="center"><sub>Teams and scores shown are demo data.</sub></div>

## 🚀 Setup

### 1️⃣ Install

- 💙 [Flutter](https://docs.flutter.dev/get-started/install) with Dart 3.12.2 or newer
- 🐍 Python 3
- 🐧 On Windows: WSL with **Ubuntu-22.04** and `python3-venv`, for the backend

### 2️⃣ Set your own passwords

> [!WARNING]
> Do this **before the first start**. The `admin` account controls the whole game and can see every answer.

In `backend/app/main.py`, change:

- the default `ADMIN_KEY`, or set the `ADMIN_KEY` environment variable
- the passwords for `admin` and `test1` to `test4` in `init_db()`

These accounts are saved in the database on the first start, so changing the file later does not update them.

### 3️⃣ Start the backend

In a WSL, Linux or macOS terminal, from the repo folder:

```bash
bash backend/run.sh
```

The first run installs what it needs. When <http://localhost:8000/api/health> shows `"status":"ok"`, you're ready. ✅

### 4️⃣ Build and open the game

In a second terminal on the host PC, from the repo folder:

```bash
cd frontend
flutter pub get
flutter build web --dart-define=API_BASE=same-origin
cd ..
python share_server.py 8081
```

🎉 Open <http://localhost:8081>. Everyone on the same network can use `http://<host-pc-ip>:8081`.

### ✨ Optional extras

<details>
<summary><b>🤖 Turn on the live AI guards (Round 10)</b></summary>

<br>

Round 10 uses Claude Haiku through the Anthropic API. Either:

- set `ANTHROPIC_API_KEY` before starting the backend, or
- put the key in `backend/data/anthropic_key.txt`, which git ignores.

If the key is not tied to one workspace, also set `ANTHROPIC_WORKSPACE_ID`.

No key? The round still works, with scripted guard replies.

</details>

<details>
<summary><b>🌍 Give the game a public address</b></summary>

<br>

Phones that are not on the office Wi-Fi need one.

1. Create your own Cloudflare Tunnel to `http://127.0.0.1:8081`.
2. Update `cloudflare_tunnel/config.yml` with your tunnel.
3. Replace `https://treasurehunt.xarvis.online` in `frontend/lib/keys_screen.dart` and `frontend/lib/round_console_screen.dart`. QR codes use this address.
4. Build the app again.

</details>

<details>
<summary><b>🖱️ One-click start on Windows</b></summary>

<br>

`START_ALL.bat` builds the app, then starts the backend, app and tunnel.

It is written for the original event PC. It expects the backend at `~/treasure-hunt-2026/backend` in WSL `Ubuntu-22.04`, and the Cloudflare credentials. Change those paths and the address to use it elsewhere.

</details>

## 🎪 Run the event

### 📅 Before the day

- [ ] 📍 Put places from your own office in `ghost_signal/locations.json`, then install them:
  ```bash
  python3 ghost_signal/build_ghost.py --backend backend
  ```
- [ ] 🖨️ Log in as `admin`, open **Organiser**, then the Round 8 console. Enter your final address and print the sticker PDF
- [ ] 📱 Put up the stickers and scan a few with a phone
- [ ] 🧪 Play a full rehearsal with a test account
- [ ] 🧹 Use **Reset all progress** on the organiser page

### 🎬 On the day

1. 📺 Open **Live leaderboard** on the TV.
2. ✍️ Register the teams. Each password is **shown only once**, so note it down.
3. 🏁 On the organiser page, choose **Start the hunt**.
4. ⏸️ Need everyone's attention? As `admin`, choose **Pause the game** or **Send announcement**, on your home page or the organiser page. Both cover every screen and stop every clock until you choose **Resume**.
5. 🛟 Is a team stuck? Open that round's console and choose **Let them move on**.
6. 🏆 The winner reveal plays on the TV once every team finishes, or when you end the hunt. It also plays by itself if no other team reaches Round 10 within 10 minutes of the first team finishing it: the hunt ends and that team wins. Every screen shows the countdown, and **Cancel the countdown** on the organiser page stops it. Teams only see the place they finished in and their gold. It ends with **an award for every team**, such as fastest decoder, best saboteur and funniest Guardian chat (that one needs the Claude key).
7. 🚫 A team broke the rules? On the organiser page, choose **Terminate** beside it. It is stopped at once in any round and leaves the leaderboard. **Bring back** undoes it.

## 🏗️ How it works

```mermaid
flowchart LR
    A["💻 Team laptops"] --> S
    B["📱 Phones"] --> S
    C["📺 TV leaderboard"] --> S
    S["🚪 share_server.py<br/>port 8081"] --> F["🎨 Flutter web app"]
    S -->|/api| K["⚙️ FastAPI backend<br/>port 8000"]
    K --> D[("🗃️ SQLite")]
    K -.->|Round 10, optional| H["🤖 Claude Haiku"]
```

<details>
<summary><b>📁 What's in each folder</b></summary>

<br>

| Path | Contents |
|---|---|
| 🎨 `frontend/` | Flutter web app |
| ⚙️ `backend/` | FastAPI backend, one module per round, and the puzzle data |
| 🚪 `share_server.py` | Serves the app and forwards `/api` to the backend |
| 🖱️ `START_ALL.bat` | One-click start for the event PC |
| 🔧 `DEV_FRONTEND.bat` | Runs the app in Chrome with hot reload |
| 🌍 `cloudflare_tunnel/` | Public address config, without credentials |
| 🧩 `whisper_chain/`, `spot_hunt/`, `ghost_signal/` | Puzzle builders and tests |
| 🧪 Other round folders, `hunt_sequence/` | Tests for the other rounds, round order and winner |
| 🖼️ `docs/images/` | Pictures used on this page |

</details>

## 🆘 Troubleshooting

| Problem | Try this |
|---|---|
| 🔴 The game says the server is offline | Check that the backend terminal is still running and <http://localhost:8000/api/health> answers |
| 📵 Other devices can't open the game | Use the host PC's IP address, join the same network, and allow port 8081 through the firewall |
| 👻 A sticker opens the wrong site | It was printed with another address. Enter the right one in the Round 8 console and print again |
| 🤖 The guards sound scripted | The API key is missing or the request failed. The game switches to backup replies by itself |
| 🔑 `admin` still has the old password | The account was created before you changed it. See step 2️⃣ |

## 🔒 Good to know

> [!CAUTION]
> 🤫 This repo contains **every puzzle answer**. Keep it private, and don't share it with players.

- 💾 Game data lives in `backend/data/hunt.db`. Organiser resets save a backup in `backend/data/backups/` first.
- 🧪 The tests register teams and change scores. Run them only against a throwaway copy of the backend, using the same organiser key. Each test file explains how.
- 🧩 The puzzle builders contain paths from the original PC. Update them before making new puzzles.

---

<div align="center">

### 🧭 Crack the code, find the treasure. 💰

**Good luck, crew!** 🏴‍☠️

</div>
