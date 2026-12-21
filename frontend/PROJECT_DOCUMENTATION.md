# Surveillance Robot Dashboard: Project Documentation

## Current integrated robotics status (2026-12-08)

This status corrects older notes below that say AMCL, mapping, or path planning are not integrated.

### Requirements and implementation

The project requires a saved occupancy map, AMCL pose, A* and smoothed paths, map-frame goals, and autonomous following. AMCL localizes against an existing map; it does not build one. First-run SLAM and frontier exploration are an additional capability: they build/save a map, then the manager hands over to AMCL. These modes are mutually exclusive because only one stack should own map → odom. The architecture matches the requirements.

The dashboard starts custom_navigation auto_map_manager. Mode auto localizes on a valid map; otherwise it starts SLAM/exploration when auto_explore_first_run is enabled. Explicit modes: localize_existing and create_map. Existing map default: ~/maps/sim_world.yaml. New map prefix: ~/maps/auto_map. The manager saves and validates a map, stops mapping, then starts map_server + AMCL. The app gates goals until localization is ready and uses /clock for timestamps when available.

custom_navigation implements 8-connected A*, line-of-sight pruning, spline smoothing, and a controller. The manager starts these nodes as children. Separate AMCL and Custom Navigation Launcher entries are hidden because they are manager-owned; A* was not removed. Settings expose mode, map, output prefix, and first-run exploration. Gazebo camera compression relays run independently of its optional rosbridge; the dashboard starts rosbridge.

### Current paths

| Item | Path |
|---|---|
| Dashboard repository | D:\surveillance_app |
| ROS repository | D:\Yolo_detection\Tracker-Bot |
| WSL distro / user | Ubuntu-24.04 / hamza |
| Active WSL workspace | ~/wahab_ros_work |
| Built overlay | ~/wahab_ros_work/install/setup.bash |
| Generated dashboard scripts | ~/ros2_launcher/*.sh |
| Existing map | ~/maps/sim_world.yaml and referenced image |
| New map prefix | ~/maps/auto_map |
| WSL source links | ~/wahab_ros_work/src/{surveillance_sim,custom_navigation,vision_perception} → /mnt/d/Yolo_detection/Tracker-Bot/src/<package> |
| Bridge / domain | ws://localhost:9090 / ROS_DOMAIN_ID=30 |

The workspace has not been renamed to hamza_ros_work. The separate friend flutter_app integration is not the deployed dashboard.

### Verification boundary

Prior component checks/builds are historical evidence, not fresh end-to-end sign-off of the current tree. Manually validate saved-map AMCL, fresh-map SLAM/exploration, mode exclusivity, map save/validation, stop-before-start handover, one map → odom owner, fresh AMCL pose, A* and smoothed paths, goal movement, Drive after navigation, live compressed camera messages, and invalid-map errors. A green process card alone does not prove live topics. Main outstanding work is runtime validation of path following and full handover.

This document is for anyone joining the project. It explains what the app is, how it's built, what every file does, how to run and test it, what has been done so far, and what's left.

---

## Contents
1. [What this project is](#1-what-this-project-is)
2. [Team and responsibilities](#2-team-and-responsibilities)
3. [System architecture](#3-system-architecture)
4. [Environment and versions](#4-environment-and-versions)
5. [How to run](#5-how-to-run)
6. [Project structure](#6-project-structure)
7. [File-by-file reference](#7-file-by-file-reference)
8. [How the main parts work](#8-how-the-main-parts-work)
9. [ROS topics used by the app](#9-ros-topics-used-by-the-app)
10. [Testing](#10-testing)
11. [Development history (what was done, step by step)](#11-development-history)
12. [What's left](#12-whats-left)
13. [Troubleshooting](#13-troubleshooting)
14. [Glossary](#14-glossary)

---

## 1. What this project is

An **IoT surveillance robot**, developed and tested as **Software-in-the-Loop (SiL)**: real software against a simulated robot and world.

1. An **overhead camera** in a Gazebo world watches a restricted area.
2. A **YOLOv8** node labels each person **Walking**, **Running** or **Staying**.
3. If someone is **Staying for 5 s or more**, an alert is raised and their position is sent to the robot as a goal (`/goal_pose`).
4. The robot (**TurtleBot3 Waffle**) localises itself with **AMCL**, plans a path with **A\***, smooths it with a **spline**, follows it with an **MPC controller**, and tells the person to leave.
5. A **Flutter desktop dashboard** (this repository) controls and monitors everything: it starts the ROS processes, shows the cameras, the detections, the map with the planned paths, the activity history and alerts, and can drive the robot by hand.

**This repository is the Flutter dashboard only.** The ROS nodes are built by other team members (see §2).

---

## 2. Team and responsibilities

| Part | Owner | Lives in |
|---|---|---|
| Flutter dashboard (this repo) | App owner | `D:\surveillance_app` (Windows) |
| Path following (A\* → spline → MPC) | Teammate | ROS package `custom_navigation` |
| Localization (AMCL + map) | Teammate | Nav2 `localization_launch.py` + `~/maps/sim_world.yaml` |
| Perception (YOLO activity detection) | Teammate | ROS package `vision_perception`, node `yolo_node` |
| Gazebo surveillance world (Phase 2) | *To be decided* | `turtlebot3_sim_world.launch.py` |

**The integration contract** between the app and the ROS nodes is **[`INTERFACES.md`](INTERFACES.md)**: exact topic names, message types, string values and frames. If a node doesn't match it, the app shows nothing for that data.

---

## 3. System architecture

```
 Windows 11                                        WSL2: Ubuntu-24.04
┌───────────────────────────────────┐            ┌────────────────────────────────────────────┐
│ Flutter app (surveillance_app)     │            │                                            │
│                                    │ Channel 1  │  ~/ros2_launcher/*.sh  (generated scripts) │
│  Launcher tab ── WslService ───────┼─wsl.exe───►│     │ start / stop (process groups)        │
│                                    │ Process    │     ▼                                      │
│                                    │            │  rosbridge_server :9090   Gazebo Harmonic  │
│  Camera / YOLO / Map / Activity /  │ Channel 2  │  AMCL (Nav2)              custom_navigation│
│  Status / Drive tabs               │◄─WebSocket─┼─►rosbridge ◄── ROS 2 topics (DDS) ──►     │
│      RosBridgeService ─────────────┼─JSON──────►│                           vision_perception│
│                                    │            │                           mock_ros.py      │
│  Database section                  │ Channel 3  │                                            │
│      ApiService ───────────────────┼─HTTP──────►│  Analytics API :8000 (FastAPI) ─► PostgreSQL│
│      ActivityUploader (live → DB)  │            │                                     :5432  │
│  AI Commander panel (mic + text)   │ Channel 4  │                                            │
│      AiService ────────────────────┼─HTTP──────►│  AI Commander :5050 (FastAPI) ─► Groq API  │
│      AiActionRunner (runs actions) │            │     (Whisper speech-to-text + LLM)         │
└───────────────────────────────────┘            └────────────────────────────────────────────┘
```

The app talks to WSL through **two independent channels**:

| Channel | Used for | How | Needs rosbridge? |
|---|---|---|---|
| **1. Process launcher** | Start/stop ROS processes, read their console output, send stdin | `wsl.exe -d Ubuntu-24.04 …` via Dart `Process.start` | No |
| **2. rosbridge WebSocket** | Live data (camera, activity, map, pose, paths) and commands (`/cmd_vel`, `/goal_pose`) | JSON over `ws://localhost:9090` (`web_socket_channel`) | Yes |
| **3. Analytics API** | Activity history: dashboard cards, charts, records table; live episodes are saved here | REST/JSON over `http://localhost:8000/api` (`http`) | No |
| **4. AI Commander** | Text and voice commands → actions the app runs (switch screens, start/stop processes, send a goal, stop the robot, answer questions) | REST/JSON + multipart WAV over `http://localhost:5050` (`http`); the server calls the Groq cloud API | No |

**Why rosbridge?** ROS 2 talks over DDS, which Flutter/Dart can't speak. `rosbridge_server` translates between ROS topics and JSON over a WebSocket.

**Inside the app:**

```
main.dart
 ├─ AppConfig.load()               settings from disk
 ├─ RosBridgeService.connect()     WebSocket, auto-reconnect
 ├─ ActivityMonitor.start()        listens to YOLO for the whole session → AppState + alerts
 ├─ ActivityUploader.start()       finished activity episodes → Analytics API → PostgreSQL
 └─ AppShell
     ├─ AlertBanner                app-wide alerts (intruder, dispatch, contract problems)
     ├─ AiCommanderPanel           floating AI panel over every screen (when open)
     └─ NavigationBar: Database | ROS2 Control   + AI Commander button
          (section and tabs follow AppNavigation, so the AI can switch them)
          ├─ DashboardScreen       Database: Overview (6 cards + charts) · Activity Records
          └─ RosHomeScreen: 7 tabs
               Launcher · Camera · YOLO · Map · Activity · Status · Drive
```

**State that must survive tab switches** (logs, activity history, alerts, which tab is open) lives in singletons (`AppState`, `WslService`, `RosBridgeService`, `AppNavigation`, `AiCommanderController`), not in widgets. Flutter destroys a tab's widget state when you leave the tab.

---

## 4. Environment and versions

| Component | Value |
|---|---|
| OS | Windows 11 + WSL2 |
| WSL distro | **`Ubuntu-24.04`** (note: the *default* distro on this PC is `Ubuntu`, so the app always passes `-d Ubuntu-24.04`) |
| Linux user | `hamza` |
| ROS 2 | **Jazzy** (`/opt/ros/jazzy`) |
| Simulator | Gazebo **Harmonic** + `ros_gz` |
| ROS workspace | `~/wahab_ros_work` (TurtleBot3 packages built) |
| Robot | TurtleBot3 `waffle` |
| `ROS_DOMAIN_ID` | `30` |
| YOLO Python env | `~/yolo_env` (venv with `--system-site-packages`) |
| Flutter | stable, Dart SDK `^3.13.5`, Windows desktop target |
| Windows requirements | Visual Studio "Desktop development with C++", **Developer Mode ON** (needed for plugins) |
| Flutter packages | `web_socket_channel` (rosbridge), `shared_preferences` (settings) |

> ⚠ The project PDFs were written for **ROS 2 Humble / Ubuntu 22.04**. On Jazzy, `/cmd_vel` uses **`geometry_msgs/msg/Twist`** (not `Twist`), and Gazebo has no `gzserver`/`gzclient`. [`FLUTTER_DASHBOARD_PLAN.md` §4](FLUTTER_DASHBOARD_PLAN.md) lists all the corrections.

---

## 5. How to run

### 5.1 Run the app
```powershell
cd D:\surveillance_app
flutter pub get
flutter run -d windows
```
You no longer need Ubuntu terminals: the **Launcher** tab starts the ROS processes.

### 5.2 Typical session
1. **ROS2 Control → Launcher → Start All.** This starts rosbridge, Gazebo with camera compression relays, the AMCL/SLAM Auto Map manager, and independent services such as YOLO, Analytics API, and AI Commander.
   - Processes whose package or map doesn't exist yet fail with a clear message, e.g. *"custom_navigation not found (built in Phase 5)"*. That's expected until teammates deliver.
2. The top-right dot turns 🟢 once rosbridge is up.
3. **Drive** tab: hold **W/A/S/D** (or the on-screen pad). Space = STOP.
4. **Close the window.** If ROS processes are still running, the app asks: **Stop all and exit** (recommended), **Leave running** (they keep running in WSL; next time the Launcher shows them as 🔵 "started outside app"), or **Cancel**.

### 5.3 Test without the teammates' nodes (mock data)
Launcher → start **ROS Bridge**, then **Mock Data (testing)**. The mock fakes YOLO, the map, AMCL and the paths (see §8.6). The **YOLO** and **Activity** tabs come alive, and the alert banner fires about 13 s in.

### 5.4 Settings
⚙ in the ROS2 Control bar: rosbridge URL, WSL distro, Linux user, workspace, Gazebo launch file, map YAML, `ROS_DOMAIN_ID`, **Analytics API URL** and **Save live activity to the database** (on by default), **AI server URL**. Settings are saved on disk. Changing the URL reconnects immediately.

### 5.5 Database section (Step 12)
1. **Once per PC**, in an Ubuntu terminal (asks for the Ubuntu password):
   ```bash
   bash /mnt/d/surveillance_app/backend/setup_wsl.sh
   ```
   It installs PostgreSQL (auto-starts with WSL from then on), creates the database `surveillance` (user `surveillance`, password `surveillance`), creates the Python env `~/db_env` (FastAPI, uvicorn, psycopg2) and the tables.
2. **Launcher → Analytics API → Start** (it's also in Start All). API docs: http://localhost:8000/docs
3. **Database** (bottom bar) → **Overview**. An empty database offers **Load demo data** (7 days of recorded-video data); the 🧪 menu loads or removes it again (live data is kept).
4. **Live data:** while YOLO or Mock Data publishes `/person_activity`, every finished episode is saved automatically. The **Live → DB** chip in the app bar shows how many were saved, or how many are waiting while the API is offline (they're retried every 10 s).
5. Backend smoke test (in WSL): `python3 /mnt/d/surveillance_app/backend/test_api.py` (reloads and removes demo data; keeps live data).

### 5.6 AI Commander (Step 13)
1. **Once per PC**, in an Ubuntu terminal (no sudo):
   ```bash
   bash /mnt/d/surveillance_app/ai_backend/setup_ai_wsl.sh
   ```
   It creates `~/ai_env` (FastAPI, Groq SDK), asks for your **Groq API key** (input hidden; free key at console.groq.com → API Keys), saves it to `~/.config/surveillance/groq_api_key` (readable only by you) and checks it with Groq. Run it again to replace the key.
2. **Launcher → AI Commander → Start** (also in Start All).
3. Click **AI Commander** at the right of the bottom bar. **Type** a command and press Enter, tap an example, or tap 🎤, **speak**, and tap ■ (it stops by itself after 10 s). Esc closes the panel.
4. What it can do: open any screen (*"show the activity records"*), start/stop processes (*"start gazebo"*, *"stop everything"*), send a goal with coordinates (*"go to 1.5, -0.5"*; refused if it's a wall; the Map opens), stop the robot (*"stop the robot"*), and answer questions from the app's state (*"is YOLO running?"*, *"where is the robot?"*).
5. Each answer shows what was understood, the reply, ✓/✗ per action, and which engine answered (**Groq · model** or **keyword matching**). Without a key, or if Groq fails, typed commands fall back to keyword matching; voice needs the key.
6. Windows must allow microphone access for desktop apps (Settings → Privacy & security → Microphone).

### 5.7 Publishing to GitHub
Nothing secret is in the repo: the Groq key lives only in WSL (`~/.config/surveillance/`), the database password is a local demo default, and `build/`, `.dart_tool/` and `__pycache__/` are git-ignored.
1. On github.com → **New repository** → name (e.g. `surveillance-robot-dashboard`), Private or Public, **don't** add a README/.gitignore/licence (the repo already has them).
2. In PowerShell:
   ```powershell
   cd D:\surveillance_app
   git status                      # must be clean (commit first)
   git branch -M main              # name the branch main
   git remote add origin https://github.com/<user>/<repo>.git
   git push -u origin main
   ```
   The first push opens a browser window to sign in to GitHub (Git Credential Manager).
3. Later changes: `git add .` → `git commit -m "..."` → `git push`.
4. Teammates: `git clone https://github.com/<user>/<repo>.git` (for `INTERFACES.md` and `ros_tools/mock_ros.py`). To let them push, add them under **Settings → Collaborators**.

---

## 6. Project structure

### 6.1 Repository (top level)
```
D:\surveillance_app\
├── lib/                          ← all app source code (Dart)
├── test/                         ← automated tests
├── ros_tools/
│   └── mock_ros.py               ← fake ROS publisher (bundled into the app)
├── backend/                      ← Analytics API (Step 12), runs inside WSL
│   ├── main.py                   ← FastAPI app, port 8000 (bundled into the app)
│   ├── setup_local_db.py         ← schema, demo data, maintenance CLI (bundled)
│   ├── setup_wsl.sh              ← one-time setup: PostgreSQL + ~/db_env
│   ├── requirements.txt          ← fastapi, uvicorn, psycopg2-binary
│   └── test_api.py               ← smoke test against a running API (stdlib only)
├── ai_backend/                   ← AI Commander server (Step 13), runs inside WSL
│   ├── ai_server.py              ← FastAPI app, port 5050: Groq Whisper + LLM (bundled)
│   ├── app_schema.json           ← screens, processes and actions the AI may use (bundled)
│   ├── setup_ai_wsl.sh           ← one-time setup: ~/ai_env + Groq API key
│   ├── requirements.txt          ← fastapi, uvicorn, groq, python-multipart
│   └── test_ai_server.py         ← unit tests with a fake Groq client (no key needed)
├── INTERFACES.md                 ← contract with the ROS teammates (topics/types/values)
├── FLUTTER_DASHBOARD_PLAN.md     ← the step-by-step build plan (Steps 0–13)
├── PROJECT_DOCUMENTATION.md      ← this file
├── README.md                     ← short intro + links
├── pubspec.yaml / pubspec.lock   ← dependencies and assets
├── analysis_options.yaml         ← lint rules (flutter_lints)
├── .gitattributes                ← keeps .sh/.py files LF (they run in Linux)
├── windows/ linux/ macos/ web/ android/ ios/   ← platform runners generated by Flutter
│                                    (only windows/ is used; don't edit by hand)
└── build/ .dart_tool/            ← generated build output (git-ignored)
```

### 6.2 App source (`lib/`)
```
lib/
├── main.dart                     entry point, theme, bottom navigation, alert banner, AI panel
├── ai_commander/                 AI Commander (Step 13)
│   ├── ai_service.dart           HTTP client for the AI server: text, voice, health
│   ├── ai_actions.dart           runs the AI's actions in the app; builds the app-state context
│   ├── ai_commander_controller.dart  panel state: history, busy, recording, voice flow
│   ├── ai_floating_widget.dart   the bottom-bar button and the floating panel
│   └── voice_recorder.dart       microphone → 16 kHz mono WAV (record package)
├── config/                       constants and settings (no UI)
│   ├── topics.dart               every ROS topic name + message type
│   ├── app_config.dart           user settings, saved with shared_preferences
│   ├── drive_limits.dart         manual-drive speed limits
│   └── ros_processes.dart        the 10 processes the Launcher manages
├── models/
│   └── analytics.dart            JSON models for the Analytics API
├── services/                     logic and connections (singletons, no UI)
│   ├── rosbridge_service.dart    WebSocket to rosbridge: subscribe/publish/services
│   ├── wsl_service.dart          starts/stops processes inside WSL
│   ├── app_state.dart            app-lifetime store: logs, activity episodes, alerts
│   ├── activity_monitor.dart     listens to YOLO all session; raises alerts
│   ├── map_data.dart             map, robot pose, paths, goal for the Map tab; sends goals
│   ├── topic_monitor.dart        topic health, rates, publishers, contract check (Status tab)
│   ├── api_service.dart          HTTP client for the Analytics API (FastAPI)
│   ├── activity_uploader.dart    saves finished activity episodes to the database
│   ├── app_navigation.dart       which section/tab is open (the AI can switch it)
│   └── drive_controller.dart     manual-drive logic (hold-to-drive, safety stops)
├── screens/                      full pages / tabs
│   ├── ros_home_screen.dart      the 7-tab ROS2 Control section
│   ├── ros_launcher_screen.dart  Launcher tab
│   ├── ros_camera_screen.dart    Camera tab
│   ├── ros_map_screen.dart       Map tab
│   ├── ros_status_screen.dart    Status tab
│   ├── ros_yolo_screen.dart      YOLO tab
│   ├── ros_activity_log_screen.dart  Activity tab
│   ├── ros_drive_screen.dart     Drive tab
│   ├── settings_screen.dart      Settings page
│   ├── dashboard_screen.dart     Database section: tabs + Overview (6 cards, charts)
│   └── activity_records_screen.dart  Activity Records table (search, filters, pages)
├── widgets/                      reusable UI pieces
│   ├── alert_banner.dart         app-wide alert bar
│   ├── exit_guard.dart           "Stop the ROS processes?" prompt on window close
│   ├── activity_badge.dart       "DETECTED: STAYING" badge + 5 s progress bar
│   ├── ros_image_view.dart       live JPEG stream with FPS counter
│   ├── console_view.dart         terminal-style log viewer
│   ├── map_painter.dart          draws map, paths, robot, goal
│   ├── start_process_hint.dart   "nothing here yet" panel with Start buttons
│   ├── connection_badge.dart     🟢/🟡/🔴 rosbridge status
│   ├── hold_button.dart          press-and-hold drive button
│   ├── api_widgets.dart          API error view, Live → DB chip, dashboard card, big number
│   └── activity_charts.dart      fl_chart bar + donut charts per activity
└── utils/                        small pure helpers
    ├── activity_style.dart       colours/icons per activity, time formatting
    ├── log_line.dart             log level detection, ANSI stripping
    ├── map_math.dart             map ↔ world coordinates, free-space check, map image
    ├── proc_state_style.dart     colour + label per launcher process state
    └── ros_math.dart             quaternion → yaw, rad → deg
```

### 6.3 Tests (`test/`)
```
test/
├── widget_test.dart              app shell smoke tests
├── rosbridge_service_test.dart   rosbridge client vs a fake WebSocket server; AppConfig; AppState
├── drive_controller_test.dart    driving logic and safety rules
├── log_line_test.dart            log classification, ANSI, console widget
├── activity_test.dart            activity episodes, alert rules, Activity Log screen
├── camera_screen_test.dart       Camera tab: empty state, source switch, split view
├── map_test.dart                 map maths, MapData messages, clicking the map
├── layout_test.dart              every screen at 4 window sizes: no overflow/errors
├── exit_guard_test.dart          close-window prompt: cancel / leave / stop all
├── analytics_test.dart           Step 12: models, API client, uploader, Database screens
├── api_live_test.dart            REAL Analytics API + PostgreSQL (opt-in)
├── ai_commander_test.dart        Step 13: AI client, action runner, controller, panel
├── ai_live_test.dart             REAL AI Commander server (opt-in)
├── flutter_test_config.dart      runs before every test file: resets shared navigation/AI state
├── topic_monitor_test.dart       topic health rules, rates, contract check, Status tab
├── wsl_integration_test.dart     REAL WSL tests of the launcher (opt-in)
└── e2e_live_test.dart            REAL rosbridge + mock end-to-end (opt-in)
```

### 6.4 Files the app creates inside WSL
```
/home/hamza/ros2_launcher/        generated by WslService (rewritten when settings change)
├── <key>.sh                      start script per process (env setup + preflight + exec)
├── <key>.stop.sh                 stop script per process (SIGINT group → SIGKILL → pkill)
├── <key>.pid                     process-group ID of a running process
├── status.sh                     prints key=1/0 for every process (detects external ones)
├── mock_ros.py                   copy of ros_tools/mock_ros.py (bundled asset)
├── main.py                       copy of backend/main.py (bundled asset)
├── setup_local_db.py             copy of backend/setup_local_db.py (bundled asset)
├── ai_server.py                  copy of ai_backend/ai_server.py (bundled asset)
└── app_schema.json               copy of ai_backend/app_schema.json (bundled asset)
/home/hamza/db_env/               Python venv for the Analytics API (made by setup_wsl.sh)
/home/hamza/ai_env/               Python venv for the AI Commander (made by setup_ai_wsl.sh)
/home/hamza/.config/surveillance/groq_api_key   the Groq key (mode 600, never in the repo)
PostgreSQL 16 (system service)    database `surveillance`, user `surveillance`
```
`<key>` is one of `rosbridge gazebo cam_compress localization custom_nav yolo db_api ai_api rviz mock`.

---

## 7. File-by-file reference

### 7.1 Entry point

**`lib/main.dart`**: starts the app.
- `main()` loads `AppConfig`, connects `RosBridgeService`, starts `ActivityMonitor` and `ActivityUploader`, runs the app.
- `DashboardScreen(active: index == 0)`: the Database section loads nothing until it is first opened, and auto-refreshes only while visible.
- `SurveillanceApp`: `MaterialApp`, dark theme (teal seed colour).
- `AppShell`: `AlertBanner` on top, then an `IndexedStack` with **Database** and **ROS2 Control** (`IndexedStack` keeps both alive) with the floating `AiCommanderPanel` stacked above it. The bottom bar is the `NavigationBar` plus the **AI Commander** button. The selected section comes from `AppNavigation`, so the AI can switch it.
- The shell is wrapped in `ExitGuard`, which asks to stop running ROS processes when the window is closed.

### 7.2 `lib/config/`: constants and settings

**`topics.dart`**: `RosTopic(name, type)` and the `Topics` class listing **every topic the app uses**, with Jazzy types (e.g. `Topics.cmdVel` = `/cmd_vel` `Twist`). Screens never hard-code topic strings. If a teammate renames a topic, change it here once.

**`app_config.dart`**: `AppConfig` singleton (`ChangeNotifier`) for user settings, stored with `shared_preferences`.

| Key | Default | Used by |
|---|---|---|
| `rosbridge_url` | `ws://localhost:9090` | `RosBridgeService` |
| `wsl_distro` | `Ubuntu-24.04` | `WslService` |
| `linux_user` | `hamza` | *(stored; not currently used, since scripts use `$HOME`)* |
| `ros_workspace` | `~/wahab_ros_work` | launcher scripts |
| `map_yaml` | `~/maps/sim_world.yaml` | `localization` process |
| `ros_domain_id` | `30` | launcher scripts |
| `gazebo_launch` | `turtlebot3_world.launch.py` | `gazebo` process (switch to `turtlebot3_sim_world.launch.py` in Phase 2) |
| `api_url` | `http://localhost:8000/api` | `ApiService` (Database section, uploader) |
| `upload_live_activity` | `true` | `ActivityUploader` |
| `ai_url` | `http://localhost:5050` | `AiService` (AI Commander) |

It also provides `load()`, `save(...)`, `resetToDefaults()`, `validateWsUrl()` (only `ws://`/`wss://` with a host) and `validateHttpUrl()` (only `http://`/`https://` with a host).

**`drive_limits.dart`**: `DriveLimits`. Hard caps from the assignment are **v ≤ 1.0 m/s and ω ≤ 2.0 rad/s**. Slider minimums are 0.05 and 0.1, the start-up speeds 0.2 and 0.8 (as in Phase 1), and the real Waffle limits (0.26 / 1.82) are shown as a hint.

**`ros_processes.dart`**: `RosProcessDef` (one manageable process) and `buildRosProcesses(config)` (the list, in Start All order). `bashPath()` turns `~/x` into `$HOME/x`.

| # | key | Command | Preflight check | Start All |
|---|---|---|---|---|
| 1 | `rosbridge` | `ros2 launch rosbridge_server rosbridge_websocket_launch.xml` | pkg `rosbridge_server` | ✅ wait 2 s |
| 2 | `gazebo` | `ros2 launch turtlebot3_gazebo <gazebo_launch>` | pkg `turtlebot3_gazebo` | ✅ wait 15 s |
| 3 | `cam_compress` | `ros2 run image_transport republish …` (raw → JPEG for `/surveillance_camera`) | pkg `image_transport` | ✅ |
| 4 | `localization` | `ros2 launch nav2_bringup localization_launch.py map:=… use_sim_time:=True` | pkg + map file | ✅ wait 5 s |
| 5 | `custom_nav` | `ros2 launch custom_navigation custom_nav.launch.py` | pkg (Phase 5) | ✅ |
| 6 | `yolo` | `ros2 run vision_perception yolo_node` (with `~/yolo_env` on `PYTHONPATH`) | pkg (Phase 6) | ✅ |
| 7 | `db_api` | `~/db_env/bin/uvicorn --app-dir {launcher_dir} main:app --host 0.0.0.0 --port 8000` (bundled `main.py` + `setup_local_db.py`) | file `~/db_env/bin/uvicorn` + PostgreSQL answering on 5432 (`pg_isready`) | ✅ wait 1 s |
| 8 | `ai_api` | `~/ai_env/bin/uvicorn --app-dir {launcher_dir} ai_server:app --host 0.0.0.0 --port 5050` (bundled `ai_server.py` + `app_schema.json`) | file `~/ai_env/bin/uvicorn` | ✅ wait 1 s |
| 9 | `rviz` | `ros2 launch nav2_bringup rviz_launch.py use_sim_time:=True` | pkg | ❌ (heavy) |
| 10 | `mock` | `python3 {launcher_dir}/mock_ros.py` (bundled asset) | — | ❌ (testing only) |

Each definition also has a `killPattern`, used to clean up leftovers and to detect copies started outside the app, and `bundledAssets` (app files copied next to the scripts in WSL).

### 7.3 `lib/services/`: logic and connections

**`rosbridge_service.dart`**: `RosBridgeService.instance`, the WebSocket client for rosbridge.
- **Connection:** `connect()`, `reconnect()` (after a URL change), `disconnect()`. It retries every **2 s** and re-subscribes active topics after reconnecting. A *generation counter* ignores callbacks from an old connection.
- **State:** `status` (`connecting / connected / disconnected`), `connected` (bool), `lastError`, `url` (from `AppConfig`, or `urlOverride` in tests).
- **`subscribe(topic, type, throttleMs)`** returns a stream; **each call is one subscriber with its own rate**. rosbridge gets **one** subscription per topic (fixed id `sub:<topic>`) at the **fastest rate any live subscriber wants**. When a subscriber cancels, the rate **relaxes** back to the fastest remaining one, and the last one to cancel unsubscribes. So a screen that needs every message (e.g. Status measuring `/odom`) costs nothing after you leave it. `effectiveThrottle(topic)` shows the current rate.
- **`publish(topic, type, msg)`** advertises once per connection, then publishes. It does nothing while disconnected.
- **`callService(name, args)`** → `Future<Map>` (5 s timeout). Pending calls fail cleanly on disconnect.
- **`lastSeen[topic]`, `messageCount[topic]`**: for the future Status tab.
- Malformed frames are ignored instead of crashing.

**`wsl_service.dart`**: `WslService.instance`, the process launcher (channel 1). See [§8.2](#82-process-launcher-wslservice) for how it works.
- `start(key)`, `stop(key)`, `startAll()`, `stopAll()`, `refreshExternal()`, `resetScripts()`, `sendInput(key, text)`.
- `state(key)` → `ValueNotifier<ProcState>`, where `ProcState` is `stopped / starting / running / stopping / failed / external`.
- `isSupported` is true only on the Windows desktop build.
- `debugNoProcesses` (tests only): shows the Launcher UI but never runs `wsl.exe`, so tests can't touch the real WSL.
- Constructor parameters (`definitions`, `distroOverride`, `scriptDirName`) exist so tests can use dummy processes and a separate folder.

**`app_state.dart`**: `AppState.instance`, the app-lifetime store.
- **Launcher logs:** `launcherLogs[key]` (capped at **3000** lines per process), `logStream(key)`, `addLog()` (strips ANSI colour codes), `clearLog()`, `errorCount(key)` / `warningCount(key)` (tab badges).
- **Activity:** `activity`, an `ActivityLog` of **episodes**. An `ActivityEntry` has a label, start, end, message count and `alerted` flag. Consecutive identical labels merge; a gap over **2 s** ends an episode. `counts` = episodes per label. `current(now)` is the ongoing episode, or `null`. Capped at 2000 episodes.
- **Alerts:** `alerts` (capped at 500), `latestAlert` (`ValueNotifier`), `raiseAlert(msg, level)`. `AlertLevel` is `info / warning / danger`.
- **Current target:** `lastGoal` (`ValueNotifier<DispatchGoal?>`: x, y in map metres + time), the latest valid `/goal_pose`, shown on the YOLO tab.
- `kActivityLabels = ['Walking', 'Running', 'Staying']`, the contract values.

**`activity_monitor.dart`**: `ActivityMonitor.instance`, started in `main()`, so it records **even when the YOLO/Activity tabs are closed**.
- It subscribes to `/person_activity` (100 ms throttle) and `/goal_pose`, and ticks every 1 s so "person gone" is noticed.
- **Alert rules:**
  - Staying ≥ **5 s** → one **danger** alert per episode ("Intruder alert…").
  - `/goal_pose` in frame `map` → **warning** alert ("Robot dispatched to (x, y)") and `AppState.lastGoal` is updated.
  - An unknown label, or a goal in the wrong frame → **info** alert naming the contract problem (each reported once).
- It takes an injectable `clock` and `state` so the alert rules can be unit-tested with fake time.

**`map_data.dart`**: `MapData.instance`, the data behind the Map tab.
- Subscribed only while a Map tab is open (`attach()` / `detach()`), but the **last values stay cached**, so the map shows instantly when you come back.
- **`/map`**: the cells are turned into an image **in a background isolate** (`compute(occupancyToRgba)`), because real maps are large. A newer map arriving mid-decode wins. `reloadMap()` re-subscribes, so rosbridge re-sends the latched map (e.g. after map_server restarts).
- **Robot pose:** `/amcl_pose`; if AMCL is silent for 3 s it falls back to `/odom` (`poseSource` says which).
- **Paths:** `/planned_path` and `/smoothed_path` → lists of world points. **Goal:** `/goal_pose` (frame `map` only, from YOLO or the app). Also `/nav_status`.
- **Commands:** `sendGoal(x, y, yaw?)` and `sendInitialPose(x, y, yaw)`; both refuse when rosbridge isn't connected. `goalMessage()` / `initialPoseMessage()` build the exact contract messages.

**`topic_monitor.dart`**: `TopicMonitor`, the logic behind the Status tab.
- `statusTopics`: the 13 contract topics, each with an **owner** and a **kind**: `stream` (continuous: silence = broken), `event` (only when something happens) or `latched` (sent once). Images are marked `heavy` and sampled at 1 Hz; everything else is received in full, so rates are real.
- `TopicStats`: last message time, count, and rate over a sliding 5 s window.
- `health(topic)` → `live / stale / idle / latched / never`; `hz()`, `age()`.
- **ROS graph via rosapi** (started by rosbridge's launch file), every 5 s: `/rosapi/topics` (all topics and their types) and `/rosapi/publishers` (who publishes each contract topic). `issue(topic)` reports type mismatches; `otherTopics()` lists non-contract topics; `isMock(node)` spots `mock_ros.py`.
- Takes an injectable `clock` and `ros` for tests. It doesn't notify on every message (odom is 30 Hz); a 1 s ticker refreshes the view.

**`drive_controller.dart`**: `DriveController`, the manual-drive logic with no UI.
- `computeCommand(dirs, maxLin, maxAng)`: combines held directions (Forward+Left = arc; opposite keys cancel).
- **Hold-to-drive:** sends immediately on press, repeats every 100 ms while held, and sends **one** zero on release.
- **Never publishes while idle**, so it doesn't fight the navigation controller.
- If the connection drops while moving, a **STOP is sent on reconnect** (Gazebo keeps the last velocity).
- `stop()` always publishes zero. `dispose()` sends STOP if it was the last one driving.
- `setLimits()` clamps speeds to `DriveLimits`.

### 7.4 `lib/screens/`: pages and tabs

**`ros_home_screen.dart`**: the ROS2 Control section. A `TabController` with 7 tabs, opening on **Drive**; the tab follows `AppNavigation.rosTab` (so the AI Commander can switch it) and reports the user's choice back. Swiping between tabs is disabled so dragging on the future map won't switch tabs. AppBar: ⚙ Settings + `ConnectionBadge`. All 7 tabs are built.

**`ros_launcher_screen.dart`**: Launcher tab.
- **Left:** a card per process with a status dot (🟢 running, 🟡 starting/stopping, 🔴 failed, 🔵 started outside the app, ⚪ stopped), its description, and Start/Stop.
- **Bottom-left:** Start All, Stop All, Refresh (detect external processes), Reset scripts.
- **Right:** a `ConsoleView` for the selected process.
- **Bottom:** a tab strip to switch consoles, each tab with a status dot and **red error / orange warning count badges**.

**`ros_camera_screen.dart`**: Camera tab.
- **Sources** (`CameraSource`): the overhead camera (`/surveillance_camera/image_raw/compressed`) and the robot camera (`/camera/image_raw/compressed`).
- **Single** view with a source dropdown, or **Split** view showing both side by side. The choice is remembered across tab switches.
- **Empty state:** explains why there are no frames (e.g. "needs the Phase 2 world and Camera Compress") and shows **Start** buttons for the launcher processes that provide that camera (Gazebo, Camera Compress, Mock Data), each with live running status.
- **Snapshot:** saves the current frame(s) as JPEG to `%USERPROFILE%\Pictures\SurveillanceSnapshots\<source>_<yyyyMMdd_HHmmss>.jpg` (for the report).

**`ros_map_screen.dart`**: Map tab.
- **Map view** (`InteractiveViewer` + `MapPainter`): drag to pan, scroll or ± buttons to zoom, **Fit map**, **Center on robot**. The map fits the view automatically when it first arrives or changes size.
- **Modes** (chips in the side panel):
  - **Pan**: default.
  - **Send goal**: click = goal at that spot; click-and-drag = goal plus arrival heading. Publishes `/goal_pose` (frame `map`).
  - **Set start pose**: click-and-drag = robot position plus heading for AMCL. Publishes `/initialpose` with RViz's covariance, then returns to Pan. This replaces RViz's "2D Pose Estimate".
- **Clicks on walls, unknown space or outside the map are refused** with a message (goals must be in free space, per the contract). Clicks are read with a raw `Listener`, so they never fight the pan/zoom gestures.
- **Side panel:** pose source (AMCL, or `/odom` before AMCL runs, shown in orange), robot position and heading, `/nav_status`, goal (target, heading, time), path sizes, map size/resolution/origin, **live cursor coordinates with the cell's state** (free / occupied / unknown), Reload map, Clear paths, legend.
- **No map yet:** a `StartProcessHint` with Start buttons for ROS Bridge, Localization and Mock Data.

**`ros_status_screen.dart`**: Status tab, the integration dashboard.
- **Summary chips:** "N / 13 live", streams that stopped, contract problems, when the ROS graph was last checked, and a refresh button.
- **One row per contract topic:** health light, name, type, **owner** (Gazebo / YOLO / Localization / Path following / app), **publishing nodes** (purple **MOCK** = fake data, teal **app** = published by this app through rosbridge, otherwise the node name), state, **rate in Hz** (images show "sampled"), and time since the last message. A **type mismatch** shows in red under the topic.
- **Health lights:** 🟢 live (message in the last 5 s) or latched (the map, received once); 🟠 *stopped* (a continuous stream such as `/odom` or a camera went silent, i.e. something broke); blue-grey *idle* (event topics such as `/goal_pose`, quiet is normal); grey *never seen*.
- **rosbridge card** (URL, state, last error, number of topics in the graph) and **launcher processes card**.
- **"Other topics in the ROS graph":** topics that exist but aren't in the contract (ROS infrastructure hidden), to catch typos like `/activity`.
- Its `TopicMonitor` is created when the tab opens and disposed when you leave, so its full-rate subscriptions only exist while you're looking.

**`ros_yolo_screen.dart`**: YOLO tab.
- **Left:** `RosImageView` on `/yolo/annotated/compressed` (150 ms throttle ≈ 6 fps).
- **Right:** `ActivityBadge`, a **Current target** card (`TargetCard`: where the robot was last sent and when; the App Doc's "active target details panel"), episode counters per label, and the 6 most recent episodes (⚠ marks alerted ones).
- Stacks vertically on narrow windows.

**`ros_activity_log_screen.dart`**: Activity tab.
- Counters per label plus an alert count.
- Filter chips (All / Walking / Running / Staying).
- A list of episodes, newest first: label, start → end, number of messages, duration, a LIVE tag on the ongoing one, ⚠ on alerted ones, and a grey ⚠ on non-contract labels.
- **Copy as CSV** (for the report) and **Clear**.

**`ros_drive_screen.dart`**: Drive tab.
- Robot camera (`/camera/image_raw/compressed`).
- **Odometry card:** position, heading in degrees, measured v/ω from `/odom`, commanded v/ω.
- Hold-to-drive pad around a big STOP, and **W/A/S/D / arrow keys** (Space = STOP).
- Speed sliders, and a red banner if rosbridge drops.
- Stops the robot when you leave the tab or close the window (`AppLifecycleListener`).

**`settings_screen.dart`**: a form for `AppConfig`, with validation (URL format, domain ID 0–232), Save (reconnects if the URL changed) and Reset to defaults.

**`dashboard_screen.dart`**: the Database section (Step 12). `DashboardScreen` = app bar with the **Live → DB** chip + tabs **Overview | Activity Records** (the tab follows `AppNavigation.dbTab`). `AnalyticsOverview`:
- Date bar (‹ date › / picker / Today), refresh, 🧪 demo-data menu (load / remove).
- **6 cards** (one per doc endpoint), 3/2/1 columns by width: **People on date**; **Activities on date** (bar chart); **Activities by video** (dropdown + donut); **Recent activity**; **Busiest day** (with *Show this day*); **All records** (total, live/demo chips, *Open Activity Records*).
- Starts on the newest day with data. Refreshes itself (debounced) when the uploader saves a live episode.
- API down → `ApiErrorView` (Start button for *Analytics API*, setup command, auto-retry every 5 s). Empty database → *Load demo data*. A failed refresh keeps the old data and shows an orange bar.

**`activity_records_screen.dart`**: every activity row as a `DataTable` (ID, Person ID, Activity, Building, Date, Start, Duration, Video/source, Alert). Search (person ID, building or video; debounced), activity chips, *Alerts only*, date filter, server-side pagination (25/50/100 rows). *Start* is the clock time for live rows and the offset into the video (`+m:ss`) for recorded videos. Page 1 refreshes when new live rows arrive.

### 7.5 `lib/widgets/`: reusable UI

| File | What it is |
|---|---|
| `alert_banner.dart` | Coloured bar under the window title, on every screen, showing the latest alert. Danger alerts stay 15 s, others 8 s, and a danger alert isn't replaced by a lesser one while showing. Has a dismiss button. |
| `exit_guard.dart` | Wraps the app. On window close (`AppLifecycleListener.onExitRequested`), if any launcher process is running/starting/external, shows a dialog listing them: **Stop all and exit** (progress dialog while `stopAll()` runs, then exit), **Leave running**, or **Cancel**. Exits immediately when nothing runs, and always on the web build. |
| `activity_badge.dart` | "DETECTED: STAYING · for 6.2 s" badge in the label's colour. For Staying, a bar fills towards the 5 s alert. Shows "No person detected" when idle. |
| `ros_image_view.dart` | Subscribes to a `CompressedImage` topic, decodes base64 JPEG, shows it, and overlays **fps · frame count**. Shows "No new frames for 3+ s" when the stream stalls. Optional `placeholder` (custom empty state) and `onFrame` (latest JPEG, used for snapshots). Used by the Camera and YOLO tabs. |
| `console_view.dart` | Terminal view of one process's log: colour by level, All / Warn+ / Errors filter, search, follow mode (auto-scroll that pauses when you scroll up), copy all, clear, and a stdin input box. It uses a *reversed* list so following stays exact with wrapped lines. The header is one row when wide; below 720 px the filter and search move to a second row. |
| `map_painter.dart` | `CustomPainter` for the Map tab, in map-cell units: the map image (crisp cells), green smoothed path under the red raw path with waypoint dots, the goal ring with an optional heading arrow, the robot at its real size (0.22 m radius, minimum 7 px) with a heading arrow, and the drag preview arrow. Line widths are divided by the zoom so they stay constant on screen. `MapColors` holds the shared colours. |
| `start_process_hint.dart` | "Nothing here yet" panel: icon, title, topic, explanation, **Start** buttons (with live running status) for the launcher processes that provide the data, and an optional `footer` (e.g. Retry). Scrolls on short windows. Used by every data screen's empty state: Camera, YOLO feed, Map, Activity list, Drive camera and the Database section. |
| `connection_badge.dart` | 🟢 connected / 🟡 connecting / 🔴 disconnected. The tooltip shows the URL and last error. |
| `hold_button.dart` | Button that reports press/release (for hold-to-drive). It lights up when the matching key is held and never takes keyboard focus. |
| `api_widgets.dart` | `ApiErrorView` (API offline / PostgreSQL down / other error, with Start + Retry), `UploadStatusChip` (**Live → DB: N saved / N waiting**, tooltip with the last error), `DashboardCard`, `BigStat`. |
| `activity_charts.dart` | `ActivityBarChart` (count per label, tooltip with minutes) and `ActivityPieChart` (donut + legend), both `fl_chart`, coloured with `ActivityStyle`. |

### 7.6 `lib/utils/`: helpers

| File | Contents |
|---|---|
| `log_line.dart` | `stripAnsi()`. `classifyLine()` → `LogLevel`, which understands ROS `[INFO]/[WARN]/[ERROR]/[FATAL]/[DEBUG]` (also after a `[node-1]` prefix), Gazebo `[Msg]/[Wrn]/[Err]/[Dbg]`, `[LAUNCHER]` lines, `> ` stdin echo, and Python `Traceback` / `…Error:` lines. |
| `activity_style.dart` | `ActivityStyle.of(label)`: Walking green 🚶, Running orange 🏃, Staying red 🧍, unknown grey. Also `formatTime()` and `formatDuration()`. |
| `ros_math.dart` | `yawFromQuaternion(q)`, `radToDeg()`. |
| `proc_state_style.dart` | `procStateStyle(state)` → dot colour and label for a launcher process (🟢 running, 🟡 starting/stopping, 🔴 failed, 🔵 external, ⚪ stopped). Used by the Launcher and Status tabs. |
| `map_math.dart` | `MapInfo`; `worldToScene` / `sceneToWorld` (the scene's y points down, ROS's points up; the origin is the map's bottom-left corner); `cellAt` (correct ROS row order); `isFreeCell` (known and < 50); `sceneDragYaw`; `quaternionFromYaw`; `occupancyToRgba` (flips rows: unknown grey, free near-white, wall near-black). |

### 7.6b `lib/ai_commander/` and `lib/services/app_navigation.dart` (Step 13)

**`app_navigation.dart`**: `AppNavigation.instance`: `section` (Database / ROS2 Control), `dbTab`, `rosTab`, and the screen keys in tab order (`dashboard`, `activity_records`, `ros_launcher` … `ros_drive`, the same keys as `app_schema.json`). `open(screen)` switches section + tab; `currentScreen` is sent to the AI. `AppShell`, `RosHomeScreen` and `DashboardScreen` follow it and report user clicks back.

| File | What it does |
|---|---|
| `ai_service.dart` | `AiService.instance`: `command(query, context)` → `POST /ai`; `voice(wav, context)` → multipart `POST /ai/voice`; `health(check)`. Models `AiResult` (query/transcript, engine, model, `say`, actions, warning), `AiAction`, `AiHealth`. Errors are `ApiException` (offline → "Start it in the Launcher"; server `detail` otherwise). 30 s timeout. |
| `ai_actions.dart` | `AiActionRunner.run(actions)` → one `ActionOutcome` (✓/✗ + message) each. **Re-checks every action**: known screen / process only; the Launcher only on Windows; `send_goal` refused on walls when the map is loaded, needs rosbridge, and opens the Map afterwards; `stop_robot` publishes a zero `Twist`. `buildAiContext()` = current screen, rosbridge connected, process states, current activity, robot pose + source, map loaded, time (no images, no secrets). |
| `ai_commander_controller.dart` | `AiCommanderController.instance` (`ChangeNotifier`): `open`, `busy`, `recording`, `level`, `history` (last 20 `AiExchange`s). `sendText`, `toggleRecording` (start → stop + send; auto-stop at **10 s**; recordings under 2 KB are "didn't catch that"), `cancelRecording` (closing the panel cancels). The microphone is created only on first use. |
| `ai_floating_widget.dart` | `AiCommanderButton` (bottom bar, filled while open) and `AiCommanderPanel` (bottom-right card, up to 420×480): example chips when empty, chat-style history (your text / transcript, reply, ✓/✗ per action, warning, engine), progress bar, mic button that pulses with loudness, text field (Enter sends), **Start AI Commander** button when the server is unreachable, Esc / ✕ closes. |
| `voice_recorder.dart` | `VoiceRecorder` interface (tests use a fake) and `MicVoiceRecorder` (`record` package): 16 kHz mono **WAV** to a temp file, read and deleted after stop; microphone-permission message; loudness 0..1 from dBFS. Not available on the web build. |

### 7.7 `ros_tools/mock_ros.py`: fake ROS publisher

A ROS 2 Python node (`surveillance_mock`) that publishes **every app-facing topic** with the contract's exact types and values. See [§8.6](#86-mock-publisher-mock_rospy). It's listed under `assets:` in `pubspec.yaml`, so it's bundled into the app and copied to WSL by the launcher. Teammates can also run it directly: `python3 mock_ros.py --only yolo,nav`.

### 7.7b `ai_backend/`: AI Commander server

**`ai_server.py`** (FastAPI, :5050). `GET /ai/health[?check=true]`, `GET /ai/schema`, `POST /ai {query, context}`, `POST /ai/voice` (multipart `audio` + `context`). Answer: `{success, query, engine, model, say, actions[], screen, fields, warning}` (the doc's `screen`/`fields` are kept for compatibility).
- **Groq:** key from `$GROQ_API_KEY` or `~/.config/surveillance/groq_api_key`, read on every request (no restart after adding it). Chat model: `$GROQ_MODEL` if set (when running the server by hand), else the first of `llama-3.3-70b-versatile`, `openai/gpt-oss-120b`, `openai/gpt-oss-20b`, `llama-3.1-8b-instant` that the key can use (Groq retires models often), else any chat model. Speech: `whisper-large-v3-turbo`, then `whisper-large-v3`.
- **Prompt:** the schema (actions, screens, processes) + rules (only listed keys, never invent coordinates, "stop" about the robot = `stop_robot`) + the app state; JSON mode (retried without it if a model rejects it).
- **`sanitize()`** keeps at most 3 well-formed actions with known keys and finite coordinates.
- **`keyword_agent()`** offline fallback (no key, or Groq failed): stop/start all, goals with two numbers, stop the robot, start/stop a process by alias, open a screen by alias (longest alias wins).

**`app_schema.json`**: the doc's screen list extended to all 9 screens, plus the processes and actions, each with aliases for the keyword fallback. **`setup_ai_wsl.sh`**, **`requirements.txt`**, **`test_ai_server.py`** (13 unit tests with a fake Groq client).

### 7.8 Documentation files

| File | Purpose |
|---|---|
| `INTERFACES.md` | **The contract and guide for the ROS teammates (v2.1).** Shared settings and one-time setup; exactly how the app starts/stops their node (environment, no stdin, SIGINT, name patterns); who publishes what; step-by-step guides and current integration status; testing next to the mock; terminal checks; integration procedure and checklists. |
| `FLUTTER_DASHBOARD_PLAN.md` | Requirements extracted from the project PDFs, the target structure, the sequential Steps 0–13 with done-criteria, and the Humble → Jazzy corrections. |
| `PROJECT_DOCUMENTATION.md` | This file. |
| `README.md` | Short intro and links. |

### 7.9 Config files

| File | Notes |
|---|---|
| `pubspec.yaml` | Dependencies `web_socket_channel`, `shared_preferences`, `http`, `fl_chart`, `record` (microphone). Assets `ros_tools/mock_ros.py`, `backend/main.py`, `backend/setup_local_db.py`, `ai_backend/ai_server.py`, `ai_backend/app_schema.json`. |
| `.gitattributes` | `*.sh` and `*.py` always LF. Needed because `core.autocrlf=true` would otherwise turn `setup_wsl.sh` into CRLF, which bash can't run. |
| `analysis_options.yaml` | `flutter_lints` rules; `flutter analyze` must report no issues. |
| `windows/runner/main.cpp` | Window title **"Surveillance Robot Dashboard"**, default size **1440×900** (the only hand edit in the platform folders). |
| `.gitignore` | Flutter default (ignores `build/`, `.dart_tool/`, `.idea/`) + Python `__pycache__/`. |

---

## 8. How the main parts work

### 8.1 rosbridge protocol in brief
The app sends JSON such as:
```json
{"op":"subscribe","id":"sub:/odom","topic":"/odom","type":"nav_msgs/msg/Odometry","throttle_rate":100,"queue_length":1}
{"op":"advertise","topic":"/cmd_vel","type":"geometry_msgs/msg/Twist"}
{"op":"publish","topic":"/cmd_vel","msg":{"header":{"frame_id":"base_link"},"twist":{...}}}
{"op":"call_service","id":"call:1","service":"/rosapi/topics","args":{}}
```
rosbridge replies with `{"op":"publish","topic":…,"msg":…}` and `{"op":"service_response",…}`. Images arrive as `CompressedImage` with `data` = **base64 JPEG**, decoded with `base64Decode` and shown with `Image.memory(gaplessPlayback: true)`.

### 8.2 Process launcher (`WslService`)
1. **Writing scripts.** On the first start, and after any settings change, *one* `wsl -d Ubuntu-24.04 -e bash -s` call receives a generated installer: a bash script with heredocs that writes all `~/ros2_launcher/*.sh` files plus bundled assets.
2. **Start scripts** source `/opt/ros/jazzy/setup.bash` and the workspace **explicitly**. `~/.bashrc` returns early in non-interactive shells, so it can't be relied on. The scripts then export `TURTLEBOT3_MODEL`, `ROS_DOMAIN_ID`, the NVIDIA rendering variables, `YOLO_NO_INTERACTIVE=1`, `PYTHONUNBUFFERED=1` and `RCUTILS_COLORIZED_OUTPUT=0`; run the **preflight** check (package / file exists, else exit 3 with a clear message); and `exec` the command.
3. **Starting.** `wsl … bash -c 'exec setsid -w bash ~/ros2_launcher/<key>.sh'`. `setsid` makes the script the leader of a **new process group**, and its PID (saved to `<key>.pid`) is the group ID. stdout/stderr are decoded line by line into `AppState.addLog`.
4. **Stopping.** `<key>.stop.sh` sends **SIGINT** to the whole group (a clean `ros2 launch` shutdown, the same as Ctrl+C), waits up to 6 s, then sends **SIGKILL**, then `pkill`s anything still matching `killPattern`. The patterns live *inside* the script file, so `pkill` can't match its own command line.
5. **External processes.** `status.sh` runs `pgrep` for each pattern. Anything running that the app didn't start is shown 🔵 *external* and can still be stopped.
6. **Start All** goes in order, waits `startAllWait` after each start, and skips the wait if a process fails its preflight.
7. **Encoding.** `WSL_UTF8=1` is set, and NUL bytes are stripped, because `wsl.exe`'s own messages can be UTF-16.

### 8.3 Manual driving safety
See `DriveController` (§7.3). The key points:
- hold-to-drive;
- **silent when idle** (so it never interferes with autonomous navigation);
- one zero command on release;
- STOP on reconnect, on leaving the tab, and on closing the window;
- speed caps from the assignment.

### 8.4 Activity episodes and alerts
`/person_activity` → `ActivityMonitor.onActivity` → `ActivityLog.record`, which merges identical labels into episodes. When a Staying episode reaches 5 s, it raises one danger alert. `AlertBanner` shows it on every screen, and the YOLO and Activity tabs show the history. The tabs' history is in memory; **`ActivityUploader`** also saves every finished episode to PostgreSQL (see §8.7).

### 8.5 Logs in the console
`AppState.addLog` strips ANSI codes and counts errors/warnings. `ConsoleView` classifies each line for colour and filtering, and batches redraws (at most 10 per second) so heavy Gazebo output doesn't freeze the UI.

### 8.6 Mock publisher (`mock_ros.py`)
| Group | Topics | Behaviour |
|---|---|---|
| `yolo` | `/person_activity`, `/yolo/annotated/compressed`, `/goal_pose` | A 30 s person cycle: Walking 0–8 s → Staying 8–17 s (goal published at 5 s of Staying) → Running 17–21 s → absent. Annotated top-down frames at 5 fps. |
| `camera` | `/surveillance_camera/image_raw/compressed` | The same view without boxes. |
| `loc` | `/map` (latched, republished every 10 s), `/amcl_pose` (5 Hz) | A 10 × 8 m floor plan: two rooms, a doorway, a box, a table, an unknown corner. Accepts `/initialpose`. |
| `nav` | `/planned_path`, `/smoothed_path`, `/nav_status` | On `/goal_pose` (frame `map` only; other frames are rejected with an error), runs **A\*** on an inflated 0.1 m grid, line-of-sight pruning (red path), Chaikin smoothing to 200 points (green path), and moves the fake robot along it at 0.35 m/s. |

- **Auto-yield:** each group pauses while another node publishes its key topic, and resumes when that node stops.
- It never publishes `/cmd_vel` or `/odom`.
- It handles SIGINT/SIGTERM explicitly, so stopping it never prints a traceback (even as a background job).

### 8.7 Database pipeline (Step 12)
```
/person_activity ─► ActivityMonitor ─► ActivityLog (episodes)
                                          │ finished? (label changed, or 2 s silence)
                                          ▼
                    ActivityUploader ── POST /api/activities/live ──► FastAPI (WSL :8000) ──► PostgreSQL
                       queue + retry 10 s                                  ▲
 Database section ── ApiService ── GET /api/... (cards, charts, table) ─────┘
```
- **Episode → row:** `activity_date` = local date, `start/end_time_sec` = seconds since local midnight, `alerted` = the Staying ≥ 5 s alert fired.
- **Visit → person:** consecutive episodes without a gap > 2 s are one visit and share `tracker_id` (the visit's start time), so Walking → Staying → Running by one person counts as **one** person. Live rows go into a per-day video `live_YYYY-MM-DD` (`source = 'live'`) in building *Restricted Area*.
- **Demo data** (`source = 'demo'`): 7 days of recorded-video style rows (1–2 cameras/day, 4 buildings), replaced on every load and removable without touching live data.
- **Failure handling:** API unreachable → the app queues and retries; PostgreSQL down → the API answers 503 and the screens say so; a row the API rejects (422) is dropped and counted.

### 8.8 AI Commander pipeline (Step 13)
```
 typed text ─────────────────────► POST /ai {query, context} ─┐
 🎤 → MicVoiceRecorder (WAV) ─────► POST /ai/voice ─► Whisper ─┤   (Groq cloud)
                                                              ▼
                               LLM(schema + rules + app state) → JSON → sanitize()
                               (no key / Groq error → keyword_agent)
                                                              │
 AiCommanderPanel ◄── {say, actions, engine} ◄────────────────┘
        │
        └─► AiActionRunner: re-check each action → AppNavigation.open / WslService.start|stop
                            / MapData.sendGoal (free-space check) / zero /cmd_vel
```
- **Two checks:** the server keeps only valid actions with known keys; the app checks them again before running anything.
- **Context, not tools:** the app sends a small state snapshot with each request, so questions are answered from it without giving the AI direct access to ROS or the database.
- **Example:** *"start gazebo and show me the camera"* → `[start_process gazebo, navigate ros_camera]` → "✓ Starting Gazebo Simulation · ✓ Opened Camera".

---

## 9. ROS topics used by the app

The full rules are in [`INTERFACES.md`](INTERFACES.md). Summary:

| Topic | Type | Dir | Used by | Status |
|---|---|---|---|---|
| `/camera/image_raw/compressed` | `sensor_msgs/msg/CompressedImage` | in | Drive, Camera | ✅ works now |
| `/odom` | `nav_msgs/msg/Odometry` | in | Drive, Map (fallback), Status | ✅ |
| `/cmd_vel` | `geometry_msgs/msg/Twist` | out | Drive | ✅ |
| `/person_activity` | `std_msgs/msg/String` | in | YOLO, Activity, alerts | ✅ (mock now, YOLO later) |
| `/yolo/annotated/compressed` | `sensor_msgs/msg/CompressedImage` | in | YOLO | ✅ (mock now) |
| `/goal_pose` | `geometry_msgs/msg/PoseStamped` | in + out | dispatch alert, Map (click to send) | ✅ |
| `/surveillance_camera/image_raw/compressed` | `sensor_msgs/msg/CompressedImage` | in | Camera | ✅ (mock now, Phase 2 world later) |
| `/map` | `nav_msgs/msg/OccupancyGrid` | in | Map | ✅ (mock now) |
| `/amcl_pose` | `geometry_msgs/msg/PoseWithCovarianceStamped` | in | Map | ✅ (mock now) |
| `/planned_path`, `/smoothed_path` | `nav_msgs/msg/Path` | in | Map | ✅ (mock now) |
| `/initialpose` | `geometry_msgs/msg/PoseWithCovarianceStamped` | out | Map | ✅ |
| `/nav_status` | `std_msgs/msg/String` | in | Map | ✅ (optional) |
| `/scan` | `sensor_msgs/msg/LaserScan` | in | Status | ✅ |

The **Status** tab watches all 13 of these topics (including `/cmd_vel`, to see who's driving).

---

## 10. Testing

```powershell
flutter analyze                         # must say: No issues found!
flutter test                            # unit + widget tests (opt-in suites are skipped)

$env:RUN_WSL_TESTS=1;  flutter test test/wsl_integration_test.dart   # real WSL launcher tests
$env:RUN_LIVE_TESTS=1; flutter test test/e2e_live_test.dart          # needs ROS Bridge + Mock Data running
$env:RUN_API_TESTS=1;  flutter test test/api_live_test.dart          # needs the Analytics API running (reloads demo data)
$env:RUN_AI_TESTS=1;   flutter test test/ai_live_test.dart           # needs the AI Commander running (read-only)
# in WSL:  cd /mnt/d/surveillance_app/ai_backend && ~/ai_env/bin/python -m unittest test_ai_server
```

| Test file | Covers |
|---|---|
| `widget_test.dart` | ROS2 Control shows the 7 tabs; the Database section shows its two tabs. |
| `rosbridge_service_test.dart` | Against a **fake rosbridge WebSocket server**: shared subscriptions (one subscribe, unsubscribe after the last listener), throttle tightening **and relaxing** when the fast subscriber leaves, every subscriber receiving every message, message routing + `lastSeen`, service calls, re-subscribe after a dropped connection, advertise once. Also `AppConfig` validation and save/load, and the `AppState` log cap. |
| `drive_controller_test.dart` | Combining and cancelling directions; hold sends immediately and release sends one zero; idle never publishes; keys + buttons merge; limit clamping; STOP always publishes; STOP on reconnect; STOP on dispose; quaternion → yaw. |
| `log_line_test.dart` | ROS/Gazebo/launcher/Python line classification; ANSI stripping; error/warning counters; `ConsoleView` filter and search. |
| `activity_test.dart` | Episode merging, gaps, `current()`, unknown labels; alert rules with fake time (≥ 5 s → one alert, 4.5 s → none, Running → none, unknown label, goal frames, the latest goal stored as the current target, wrong-frame goals ignored); Activity Log screen filter; YOLO tab **Current target** card. |
| `camera_screen_test.dart` | Snapshot file naming; empty state text per source; switching source; split view shows both cameras. |
| `topic_monitor_test.dart` | 13 topics with owners; health rules with fake time (stream → stopped, event → idle, map → latched); 5 s rate window; type-mismatch detection (e.g. `Twist` instead of `Twist`); "other topics" filtering; mock detection; Status tab lists every topic and explains a missing rosbridge. |
| `map_test.dart` | World ↔ scene round trips, ROS row order, free-space rule, drag → heading, map image colours and row flip; path/goal/pose parsing, frame filtering, AMCL vs odom source, outgoing message formats; **clicking the map**: a wall click is refused and a free-space click passes the check and tries to send. |
| `layout_test.dart` | Opens **every tab, Settings, the Database section (both tabs) and the AI Commander panel** at 800×600, 1024×700, 1366×768 and 1920×1080; any overflow or build error fails. (It found and drove fixes for the Launcher console header, the Camera help panel and the Activity filter chips.) |
| `exit_guard_test.dart` | Simulates the window close button: nothing running → exits at once; running → dialog lists the processes; Cancel keeps the app open; Leave running exits without stopping; Stop all shows progress, then exits. |
| `analytics_test.dart` | **Step 12** with a fake HTTP API: date/JSON models (live start = seconds since midnight); every `ApiService` endpoint and query; offline / 503 / 422 errors; **uploader**: only finished episodes, one visit = one tracker id, never sent twice, offline queue + retry in order, 4xx dropped, unknown labels skipped, disabled setting; **screens**: 6 cards with data, cards + table fit at all 4 window sizes, nothing loaded while hidden, empty DB offers demo data, offline view → auto-recovers, records paging + filter resets to page 1. |
| `api_live_test.dart` *(opt-in)* | **Real API + PostgreSQL:** every read endpoint parses demo data, pages don't overlap, filters work; the real uploader posts a Walking → Staying visit that lands as **one person** with the alert flag and the right clock time; a bad label gets 422. |
| `ai_commander_test.dart` | **Step 13** with a fake AI server and microphone: text request body, voice multipart (WAV + context), offline / 503 errors, junk actions ignored; **runner**: navigate switches section + tab, unknown screens/processes/actions refused, start/stop through the launcher, Launcher refused on web, goal refused on a wall and without rosbridge, zero-velocity stop message; **controller**: text runs actions, offline flagged, voice record → transcript → action, **auto-stop at 10 s**, too-short / no-permission / web messages, closing cancels recording; **panel**: open → example chip → reply + ✓/✗ + engine → Esc closes; Enter sends; offline error shown. |
| `ai_live_test.dart` *(opt-in)* | **Real AI server:** health; "open the map", "show me the activity records", "start gazebo", "stop the robot" and a goal with coordinates produce the right actions (with keyword matching or Groq); voice gives 503 without a key and a transcript with one. |
| `flutter_test_config.dart` | Not a test: resets `AppNavigation` and the AI controller before every test, so one test's tab switch can't leak into the next (this happened when the tabs became shared state). |
| `wsl_integration_test.dart` *(opt-in)* | **Real WSL:** start → output → stdin → stop kills the whole process group; external processes detected and stopped; all generated scripts (2 per process + status) pass `bash -n`; the bundled mock, **API and AI server files** are copied, and the mock runs; clear messages for unbuilt packages and a missing map. |
| `e2e_live_test.dart` *(opt-in)* | **Real rosbridge + mock:** YOLO and overhead-camera frames are valid JPEG; within one person cycle all 3 labels, a staying alert and a dispatch alert appear, with no contract warnings; **Map loop:** the real `/map` decodes (200×160), AMCL pose arrives, a goal sent like a map click comes back as a path ending at it (200 smoothed points), and the robot moves *(this test publishes one goal)*; **Status:** the real ROS graph has **no contract problems**, AMCL's rate is measured correctly (~5 Hz) and the mock is identified as its publisher. |

**Last results (2026-11-19, final review):** `flutter analyze` clean; `flutter test` **105 passed**, 21 skipped (opt-in suites); **live E2E 5/5** against real rosbridge + mock (re-run in the final review); WSL suite **6/6**; AI live suite **7/7** (keyword engine: no Groq key yet); AI server unit tests **13/13**; API live suite **3/3** and backend `test_api.py` all passed (Step 12 run); **builds:** `flutter build windows` (release) ✅ and `flutter build web` ✅.

Backend checks by hand in WSL: the Launcher's exact uvicorn commands serve both APIs; each kill pattern finds only its own server (`main:app` vs `ai_server:app`); with PostgreSQL stopped the analytics API answers **503** and recovers by itself.

**Not yet verified with real hardware/cloud:** a real Groq key (chat + Whisper) and the Windows microphone. Both are covered by fakes in the tests; check them once the key is set up (§5.6).

Backend checks by hand in WSL: the Launcher's exact uvicorn command serves the API and its kill pattern finds and stops it; with PostgreSQL stopped the API answers **503** (the app shows "PostgreSQL is not running") and recovers by itself when it's back.

The mock was also checked by hand in WSL: topic types, 5 Hz rates, goal planning, wrong-frame rejection, initial pose, auto-yield, and clean SIGINT shutdown.

---

## 11. Development history

| Commit | Step | What was done | Files |
|---|---|---|---|
| `f18a885` | Phase 1 / Step 0 | Original Phase 1 app: camera, x/y, drive buttons via rosbridge. Baseline commit. | `lib/main.dart`, `lib/services/rosbridge_service.dart` |
| `1897a39` | **Step 1: App shell** | Folder structure; topic constants; Phase 1 screen moved to the Drive tab; 7 tabs; Database / ROS2 Control navigation; dark theme. Fixed a Phase 1 bug (`setState` during dispose). Replaced the broken template test. | new: `config/topics.dart`, `screens/ros_drive_screen.dart`, `screens/ros_home_screen.dart`, `screens/dashboard_screen.dart`, `widgets/connection_badge.dart`, `widgets/placeholder_tab.dart`; changed: `main.dart`, `test/widget_test.dart` |
| `c386284` | **Step 2: Core services** | Saved settings + Settings screen; rosbridge client rewrite (shared subscriptions, throttle, service calls, lastSeen, clean reconnect, 3-state badge); `AppState` store. Required Windows **Developer Mode** (plugin symlinks). | new: `config/app_config.dart`, `services/app_state.dart`, `screens/settings_screen.dart`, `test/rosbridge_service_test.dart`; changed: `services/rosbridge_service.dart`, `widgets/connection_badge.dart`, `screens/ros_home_screen.dart`, `main.dart`, `pubspec.yaml` |
| `7ddcea2` | **Step 3: Drive tab** | Hold-to-drive, W/A/S/D + Space, speed sliders with caps, heading/measured/commanded readout, safety stops (release, disconnect, tab change, window close), responsive layout. | new: `config/drive_limits.dart`, `utils/ros_math.dart`, `services/drive_controller.dart`, `widgets/hold_button.dart`, `test/drive_controller_test.dart`; rewritten: `screens/ros_drive_screen.dart` |
| `c13b1e1` | **Step 4: Process launcher** | `WslService` (generated scripts, `setsid` process groups, SIGINT → SIGKILL stop, preflight checks, external detection, Start/Stop All); the 7 process definitions; a working Launcher tab; Gazebo launch file setting. | new: `config/ros_processes.dart`, `services/wsl_service.dart`, `screens/ros_launcher_screen.dart`, `test/wsl_integration_test.dart`; changed: `config/app_config.dart`, `screens/settings_screen.dart`, `screens/ros_home_screen.dart`, `test/rosbridge_service_test.dart` |
| `5fda0ef` | **Step 5: Launcher console** | Colour-coded log levels, Warn/Error filter, search, follow mode, copy/clear, stdin box, bottom tab strip with error/warning badges, ANSI stripping. Fixed a crash in `WslService.state()` for unknown keys. | new: `utils/log_line.dart`, `widgets/console_view.dart`, `test/log_line_test.dart`; changed: `screens/ros_launcher_screen.dart`, `services/app_state.dart`, `services/wsl_service.dart` |
| `46fc3f3` | **Contract + mock** | `INTERFACES.md` for teammates; `mock_ros.py` (tested in WSL; fixed SIGINT traceback and ignored-SIGINT bugs); mock bundled as an asset and added as Launcher process 8. | new: `INTERFACES.md`, `ros_tools/mock_ros.py`; changed: `pubspec.yaml`, `config/ros_processes.dart`, `services/wsl_service.dart`, `test/wsl_integration_test.dart` |
| `1ce594f` | **Step 6: YOLO + Activity + alerts** | Session-long `ActivityMonitor`; activity **episodes**; Staying ≥ 5 s danger alert, dispatch alert, contract-violation alerts; app-wide `AlertBanner`; YOLO tab (annotated feed, badge with 5 s bar, counters, recent); Activity tab (counters, filter, LIVE, CSV export); reusable `RosImageView`. Verified end-to-end against live rosbridge + mock. | new: `services/activity_monitor.dart`, `utils/activity_style.dart`, `widgets/ros_image_view.dart`, `widgets/activity_badge.dart`, `widgets/alert_banner.dart`, `screens/ros_yolo_screen.dart`, `screens/ros_activity_log_screen.dart`, `test/activity_test.dart`, `test/e2e_live_test.dart`; changed: `services/app_state.dart`, `main.dart`, `screens/ros_home_screen.dart`, `test/rosbridge_service_test.dart` |
| `2106084` | **Step 7: Camera tab** | Overhead / robot camera with single or split view; actionable empty state with Start buttons for the providing processes; JPEG snapshots to Pictures; `RosImageView` gained `placeholder` and `onFrame`. Verified live against rosbridge + mock. | new: `screens/ros_camera_screen.dart`, `test/camera_screen_test.dart`; changed: `widgets/ros_image_view.dart`, `screens/ros_home_screen.dart`, `test/e2e_live_test.dart` |
| `d801ac5` | **Step 8: Map tab** | `MapData` service (cached, background map decoding, AMCL→odom fallback, goal/initial-pose publishing); `MapPainter`; Map tab with Pan / Send goal / Set start pose modes, free-space check, zoom/fit/center, side panel with live cursor coordinates and legend; shared `StartProcessHint` (the Camera tab now uses it); `/nav_status` added to `Topics`. Tests found and fixed two UI bugs: the legend overflowed the narrow panel, and new messages queued behind old ones. Verified live: goal → path → robot moves. | new: `services/map_data.dart`, `utils/map_math.dart`, `widgets/map_painter.dart`, `widgets/start_process_hint.dart`, `screens/ros_map_screen.dart`, `test/map_test.dart`; changed: `config/topics.dart`, `screens/ros_camera_screen.dart`, `screens/ros_home_screen.dart`, `test/e2e_live_test.dart` |
| `df86c5b` | **Step 9: Status tab** | `TopicMonitor` (13 topics with owner and kind, health rules, real rates, rosapi graph check: publishers, type mismatches, non-contract topics); Status tab (summary, topic rows with MOCK/app publisher chips, rosbridge and process cards, other topics). **rosbridge client:** subscriptions now relax back when a fast subscriber leaves (removed the "throttle only tightens" limitation). Shared `procStateStyle`. Verified live: no contract problems in the real graph. | new: `services/topic_monitor.dart`, `screens/ros_status_screen.dart`, `utils/proc_state_style.dart`, `test/topic_monitor_test.dart`; changed: `services/rosbridge_service.dart`, `screens/ros_launcher_screen.dart`, `screens/ros_home_screen.dart`, `test/rosbridge_service_test.dart`, `test/e2e_live_test.dart` |
| `3a55169` | **Step 10: Polish** | **Close-window prompt** (`ExitGuard`: stop all / leave running / cancel); **layout test** of every screen at 4 window sizes, which found and drove fixes for 3 overflows (Launcher console header → two rows below 720 px, slimmer process list below 1000 px; Camera/Map help panel now scrolls; Activity filter chips wrap); **consistent empty states** (YOLO feed, Drive camera and Activity list use `StartProcessHint`; Camera hints include ROS Bridge); window title and 1440×900 default size; `WslService.debugNoProcesses` for tests; verified Windows release and web builds. | new: `widgets/exit_guard.dart`, `test/layout_test.dart`, `test/exit_guard_test.dart`; changed: `main.dart`, `services/wsl_service.dart`, `widgets/console_view.dart`, `widgets/start_process_hint.dart`, `screens/ros_launcher_screen.dart`, `screens/ros_activity_log_screen.dart`, `screens/ros_yolo_screen.dart`, `screens/ros_drive_screen.dart`, `screens/ros_camera_screen.dart`, `windows/runner/main.cpp` |
| `e57797b` | **Step 12: Database section** | **Backend** (`backend/`): FastAPI analytics API on :8000 with the doc's 6 read endpoints plus health, videos, live ingest and demo-data admin; PostgreSQL schema from the doc (videos → persons → activities ← buildings) plus `source`/`alerted`; `setup_wsl.sh` one-time setup; stdlib smoke test. Runs in WSL as Launcher process **`db_api`** (`bundledAsset` → `bundledAssets` list). **App:** `ApiService` + models; **Overview** with 6 cards, date navigation, `fl_chart` bar + donut charts, demo-data load/remove; **Activity Records** table with search, filters and server-side paging; **`ActivityUploader`** saves every finished `/person_activity` episode (visits → one person, offline queue + retry); **Live → DB** chip; API URL + upload switch in Settings; Database loads only when opened. Tests found and fixed an offstage spinner that animated forever. Added `.gitattributes` (LF for `.sh`/`.py`). Removed the unused `placeholder_tab.dart`. | new: `backend/*`, `models/analytics.dart`, `services/api_service.dart`, `services/activity_uploader.dart`, `screens/activity_records_screen.dart`, `widgets/api_widgets.dart`, `widgets/activity_charts.dart`, `test/analytics_test.dart`, `test/api_live_test.dart`, `.gitattributes`; rewritten: `screens/dashboard_screen.dart`; changed: `main.dart`, `config/app_config.dart`, `config/ros_processes.dart`, `services/wsl_service.dart`, `screens/settings_screen.dart`, `widgets/start_process_hint.dart`, `pubspec.yaml`, `.gitignore`, `test/widget_test.dart`, `test/layout_test.dart`, `test/wsl_integration_test.dart`; removed: `widgets/placeholder_tab.dart` |
| `9f8fa4f` | **Step 13: AI Commander** | **Server** (`ai_backend/`): FastAPI on :5050, Groq Whisper (voice) + Groq LLM (picks an available model), schema-driven prompt with the app state, strict `sanitize()`, keyword fallback without a key; unit tests with a fake Groq client; one-time `setup_ai_wsl.sh` (venv + hidden key prompt, mode-600 key file). Launcher process **`ai_api`**. **App:** shared `AppNavigation` (section/tabs the AI can switch; `RosHomeScreen` and `DashboardScreen` now use a synced `TabController`); `AiService`; `AiActionRunner` (navigate, start/stop process, start/stop all, goal with wall check, stop robot) + app-state context; `AiCommanderController`; floating panel + bottom-bar button; push-to-talk voice (`record`, 16 kHz WAV, 10 s auto-stop); AI server URL in Settings. Tests: `flutter_test_config.dart` resets shared state per test (the shared tabs made tests leak into each other). Verified against the real server in WSL. | new: `ai_backend/*`, `ai_commander/*` (5 files), `services/app_navigation.dart`, `test/ai_commander_test.dart`, `test/ai_live_test.dart`, `test/flutter_test_config.dart`; changed: `main.dart`, `config/app_config.dart`, `config/ros_processes.dart`, `screens/ros_home_screen.dart`, `screens/dashboard_screen.dart`, `screens/settings_screen.dart`, `pubspec.yaml`, `test/layout_test.dart`, `test/wsl_integration_test.dart`, generated plugin registrants |
| *(uncommitted)* | **Final review** | Checked the app against every requirement of the project documents ([§12.1](#121-compliance-with-the-project-documents)). Added the YOLO tab's **Current target** card (App Doc fig. 21 "active target details"; `AppState.lastGoal` set by `ActivityMonitor`). Rewrote **`INTERFACES.md` as v2.0** with step-by-step guides per teammate. Re-ran every suite incl. live E2E. Documented why the mock stays and how to publish to GitHub. | changed: `services/app_state.dart`, `services/activity_monitor.dart`, `screens/ros_yolo_screen.dart`, `test/activity_test.dart`, `INTERFACES.md`, `PROJECT_DOCUMENTATION.md`, `README.md` |

---

### 11.1 Surveillance App ↔ Tracker-Bot integration (Steps 1–6, 2026-11-30)

These are the six integration milestones from the Codex handoff, not the Flutter feature steps listed above.

| Step | Work completed | Verification / notes |
|---|---|---|
| **1. WSL workspace and environments** | Symlinked `surveillance_sim` and `vision_perception` into `~/wahab_ros_work/src`; prepared the YOLO and database environments. | `colcon build --symlink-install --packages-select surveillance_sim vision_perception` succeeded; Tracker-Bot pytest suite had 39 passing tests. |
| **2. App launcher integration** | Set the Gazebo launch setting to the `surveillance_sim` package; added launch-spec parsing and launcher cleanup matching. | Flutter tests and analysis passed at the time. App commit: `1d7b464`. |
| **3. Live YOLO feeds** | Added the corner annotated topic and Overhead/Corner selector in the YOLO tab. | WSL showed activity and annotated output from the real `yolo_node`; CPU inference is expected on this machine. App commit: `fb26d42`. |
| **4. Map, goal, and database environment** | Generated `~/maps/sim_world.pgm` (360×360, 0.05 m/cell) and its YAML with origin `[-9, -9, 0]`; confirmed `/map` and a YOLO `/goal_pose` event; prepared PostgreSQL and `~/db_env`. | Map and goal generation were verified. This does not by itself mean AMCL is active in every run; check `/amcl_pose` and the Map pose source. |
| **5. Combined world and Waffle launch** | Added `turtlebot3_sim_world.launch.py` to the Tracker-Bot `surveillance_sim` source tree. It includes the world, model resource path, Waffle spawn at `(6.2, 6.0)`, robot bridges/camera, and robot state publisher. Changed the app default to this launch. | Rebuilt `surveillance_sim` in WSL after the launch-file-not-found error; installed share now links to the launch file. App commit: `79e7bc2`. **Tracker-Bot is a separate groupmate repo; the launch file is not committed here.** |
| **6. Integration regression and manual checks** | Ran Flutter analysis/tests and Tracker-Bot pytest. User manually confirmed the alert and goal on the app map. | `flutter analyze --no-pub`: no issues; `flutter test --no-pub`: 106 passed; Tracker-Bot `pytest -q`: 39 passed. The provided map screenshot showed pose source `/odom (no AMCL yet)` and no path overlays, so AMCL runtime and autonomous path following remain to be confirmed. No app code change was needed for this step. |

`yolov8n.pt` is a local YOLO model weight (about 6.5 MB), not app source. Keep it available locally while the current YOLO setup may resolve the default model from its working directory, but do not add the binary to the app commit. The app `.gitignore` excludes this local file; confirm the YOLO node can load its configured model before deleting or moving it.

---

## 12. What's left

### 12.1 Requirement alignment

The project requires saved-map AMCL localization, map-frame goals, A* planning, smoothing, and robot path following. First-run SLAM/frontier exploration is a separate added mode. The manager selects a mode, saves maps, and performs handover. See AMCL_AND_AUTOMATIC_MAPPING_PLAN.md and INTERFACES.md.

### 12.2 Remaining work

AMCL, SLAM, frontier exploration, A*, smoother, controller, settings, state topics, and handover are implemented. The outstanding task is manual end-to-end validation on the target WSL machine, especially path following and fresh-map handover. Use the checklist near the top of this document and fix any failures found.

## 13. Troubleshooting

| Problem | Fix |
|---|---|
| `Building with plugins requires symlink support` | Turn on Windows **Developer Mode** (`start ms-settings:developers`), then `flutter clean; flutter pub get`. |
| Dot stays 🟡/🔴 | Start **ROS Bridge** in the Launcher. Hover the badge to see the error. Try `ws://127.0.0.1:9090` in Settings. |
| A Launcher card is 🔴 Failed | Read its console. "package … not found (Phase N)" means a teammate's node isn't built yet. "file … not found" means the map is missing. |
| Robot doesn't move | Gazebo paused? Another controller (teleop/script) running? `ros2 topic info /cmd_vel -v` must show `Twist`. |
| Process still running after Stop | Press 🔄 Refresh. It shows 🔵 if still running, then press Stop again. As a last resort, in Ubuntu: `pkill -9 -f "gz sim"; pkill -9 -f parameter_bridge; pkill -9 -f robot_state_publisher`. |
| YOLO/Activity tabs empty | Is anything publishing `/person_activity`? Start **Mock Data**, or check the YOLO console. An *info* banner appears if the values break the contract. |
| No camera image | `echo $TURTLEBOT3_MODEL` must be `waffle` (burger has no camera). |
| Gazebo slow | `glxinfo -B | grep renderer` should show NVIDIA. Plug in the charger. |
| Analytics API 🔴: "file ~/db_env/bin/uvicorn not found" | One-time setup not done: in Ubuntu `bash /mnt/d/surveillance_app/backend/setup_wsl.sh`. |
| Analytics API 🔴: "PostgreSQL is not running on port 5432" | In Ubuntu: `sudo service postgresql start` (setup enables auto-start, so this is rare). |
| Database shows "Analytics API not reachable" | Start **Analytics API** in the Launcher; check **Settings → API base URL**; open http://localhost:8000/docs in a browser. |
| Live → DB chip shows "N waiting" | The API is down; episodes are retried every 10 s. Hover the chip for the last error. |
| AI Commander 🔴: "file ~/ai_env/bin/uvicorn not found" | One-time setup not done: in Ubuntu `bash /mnt/d/surveillance_app/ai_backend/setup_ai_wsl.sh`. |
| AI answers say "keyword matching" / "No Groq API key" | No key saved: run `setup_ai_wsl.sh` again and paste the key. "AI model failed …" = the key is wrong or Groq is down/rate-limited; the message says which. |
| "Voice needs a Groq API key" | Voice can't fall back to keywords; set the key (above). Typing still works. |
| "No microphone access" | Windows Settings → Privacy & security → Microphone: turn on microphone access **and** "Let desktop apps access your microphone". |
| A Groq model was retired | Nothing to do usually: the server picks the next available model. To choose one yourself: put its name first in `PREFERRED_MODELS` in `ai_backend/ai_server.py` then re-run the app (`flutter run -d windows`: the file is bundled into the app at build time and copied to WSL on the first start), and start **AI Commander** again. Groq's model list: console.groq.com/docs/models. |

---

## 14. Glossary

| Term | Meaning |
|---|---|
| **ROS 2** | Robot Operating System: programs (*nodes*) exchange data on named channels (*topics*). |
| **Topic / message type** | A named data channel (e.g. `/odom`) and the structure of its data (e.g. `nav_msgs/msg/Odometry`). |
| **rosbridge** | ROS package that exposes topics as JSON over a WebSocket, so non-ROS apps (like Flutter) can use them. |
| **WSL2** | Windows Subsystem for Linux: runs Ubuntu inside Windows. ROS and Gazebo run there. |
| **Gazebo** | 3D robot simulator (Harmonic version). |
| **TurtleBot3 Waffle** | The simulated robot (has a camera; the Burger model doesn't). |
| **AMCL** | Adaptive Monte Carlo Localization: estimates the robot's position on a known map. |
| **Occupancy grid** | Map as a grid of cells: −1 unknown, 0 free, 100 wall. |
| **A\*** | Shortest-path search on the grid. |
| **Spline smoothing** | Turns A\*'s jagged path into a smooth curve the robot can follow. |
| **MPC** | Model Predictive Control: computes velocity commands to follow the path. |
| **YOLOv8** | Neural network that detects people in camera frames. |
| **`/cmd_vel`** | Velocity command topic. On Jazzy it's `Twist`. |
| **SiL / XiL** | Software-in-the-Loop / X-in-the-Loop: testing real software against simulated parts. |
| **Mock** | A fake publisher (`mock_ros.py`) that stands in for real nodes during development. |
| **Episode** | One continuous run of the same activity label (e.g. "Staying, 9.2 s"). |
| **Groq** | Cloud service that runs open AI models very fast; used for Whisper (speech → text) and the LLM (text → actions). |
| **Whisper** | OpenAI's speech-recognition model (here `whisper-large-v3-turbo` on Groq). |
| **LLM** | Large language model; here it turns a request + the app schema into JSON actions. |
