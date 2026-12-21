# Flutter Surveillance Dashboard: Requirements & Build Plan

Source documents (in `D:\Study Material\internet of things\Project\`):
`README.md` (Phase 1 README), `HOW_TO_RUN_PHASE1.txt`, `Flutter_ROS_Surveillance_App_Documen.pdf`,
`Software_In_The_Loop.pdf` (Chapter 14 is the dashboard spec), `Model_in_the_Loop…pdf`, `Flutter.pdf`,
`iot_mapping.pdf`, `lab_guide.pdf`, `XiL_Surveillance_Robot_Assignment.docx`.

> **The PDFs target ROS 2 Humble / Ubuntu 22.04 / Gazebo Classic. We run Jazzy / Ubuntu 24.04 / Gazebo Harmonic.**
> Every snippet copied from them needs the fixes in [Section 4](#4-jazzy-corrections-to-apply-when-copying-from-the-pdfs).

---


> **Status note (2026-12-08):** This file preserves extracted requirements and the original build sequence; unchecked boxes and old standalone launcher examples are historical planning notes. Current implementation and runtime paths are in PROJECT_DOCUMENTATION.md; current topics and orchestration are in INTERFACES.md; AMCL/SLAM behavior and manual validation are in AMCL_AND_AUTOMATIC_MAPPING_PLAN.md. Active repositories: D:\surveillance_app and D:\Yolo_detection\Tracker-Bot. WSL workspace remains ~/wahab_ros_work. auto_map_manager owns mutually exclusive AMCL/SLAM and navigation child stacks.
>

## 1. What the finished app must do (requirements extracted)

### 1.1 App structure
| Requirement | Source |
|---|---|
| Windows desktop app (full features); a Chrome build should also work for the rosbridge tabs only | SIL ch.14, App Doc ch.1 |
| Bottom `NavigationBar` with 2 sections: **Database** (analytics) and **ROS2 Control** | SIL 14.2 |
| ROS2 Control section is a `TabBar` with 7 tabs: Launcher, Camera, YOLO, Map, Activity Log, Status, plus **Drive** (the Phase 1 controls) | SIL 14.2 |
| Two independent channels to WSL: **(1) process launcher** via `wsl.exe` + `Process.start`; **(2) rosbridge WebSocket** `ws://localhost:9090` | SIL 14.1 |
| `AppState` singleton keeps logs and activity history alive when you switch tabs | SIL 14.4 |
| Optional: AI Commander floating widget (voice/text → screen navigation) | App Doc ch.5 |

### 1.2 Screens and what each one shows
| Screen | Must show / do |
|---|---|
| **Launcher** | 7 process cards (status dot green/grey, description, Start/Stop). Global **Start All** (in order, 2 s apart), **Stop All**, **Reset scripts**. Console on the right with colour-coded lines (green `[INFO]`, orange `[WARN]`, red `[ERROR]`, blue launcher messages). Bottom tab bar to switch between process consoles. Stdin text field to type into a running process. Logs kept across navigation. |
| **Camera** | Live overhead surveillance camera (compressed JPEG). FPS / frame-count overlay. |
| **YOLO** | Annotated YOLO feed (bounding boxes, labels, grid coords) plus an **activity badge** (Walking / Running / Staying, colour-coded). |
| **Map** | Occupancy grid (white free, black walls, grey unknown), robot pose from AMCL (blue circle and heading arrow), raw A* path (red), smoothed spline path (green). Pinch-zoom and pan. **Tap to send a goal** to `/goal_pose`. |
| **Activity Log** | Every `/person_activity` message with a timestamp, colour-coded by class, counters per class at the top, "Staying" flagged with a warning icon. Kept across navigation. |
| **Status** | Health of ~10 key topics (2 s throttle). Grey dot if a topic has been silent for more than 5 s. |
| **Drive** | Phase 1 manual control (camera, x/y, buttons, STOP), upgraded. |
| **Dashboard (Database)** | 6 metric cards: people by date, activities by date, by video, recent, max-activity day, all. |
| **Activity Records** | Searchable, filterable, paginated `DataTable` from PostgreSQL via FastAPI. |

### 1.3 ROS topics the app uses (Jazzy-correct types)
| Topic | Type | Dir | Screen |
|---|---|---|---|
| `/surveillance_camera/image_raw/compressed` | `sensor_msgs/msg/CompressedImage` | in | Camera |
| `/camera/image_raw/compressed` | `sensor_msgs/msg/CompressedImage` | in | Drive (robot cam) |
| `/yolo/annotated/compressed` | `sensor_msgs/msg/CompressedImage` | in | YOLO |
| `/person_activity` | `std_msgs/msg/String` (`Walking`/`Running`/`Staying`) | in | YOLO, Activity |
| `/map` | `nav_msgs/msg/OccupancyGrid` | in | Map |
| `/amcl_pose` | `geometry_msgs/msg/PoseWithCovarianceStamped` | in | Map |
| `/planned_path` | `nav_msgs/msg/Path` | in | Map (red) |
| `/smoothed_path` | `nav_msgs/msg/Path` | in | Map (green) |
| `/odom` | `nav_msgs/msg/Odometry` | in | Drive, Status |
| `/scan` | `sensor_msgs/msg/LaserScan` | in | Status |
| `/goal_pose` | `geometry_msgs/msg/PoseStamped` (frame `map`) | out | Map (tap) |
| `/initialpose` | `geometry_msgs/msg/PoseWithCovarianceStamped` | out | Map (set AMCL start, replaces RViz) |
| `/cmd_vel` | `geometry_msgs/msg/Twist` | out | Drive |

### 1.4 The 7 managed processes (Launcher)
| Key | Command (Jazzy) | Kill pattern |
|---|---|---|
| `gazebo` | `ros2 launch turtlebot3_gazebo turtlebot3_sim_world.launch.py` (Phase 2 world; use `turtlebot3_world.launch.py` until then) | `gz sim\|parameter_bridge\|robot_state_publisher` |
| `localization` | `ros2 launch nav2_bringup localization_launch.py map:=$HOME/maps/sim_world.yaml use_sim_time:=True` | `localization_launch\|amcl\|map_server` |
| `custom_nav` | `ros2 launch custom_navigation custom_nav.launch.py` | `custom_nav\|planner_node\|smoother_node\|tb3_mpc` |
| `rviz` | `ros2 launch nav2_bringup rviz_launch.py use_sim_time:=True` | `rviz2` |
| `yolo` | `source ~/yolo_env/bin/activate && ros2 run vision_perception yolo_node` (with `YOLO_NO_INTERACTIVE=1`) | `yolo_node` |
| `rosbridge` | `ros2 launch rosbridge_server rosbridge_websocket_launch.xml` | `rosbridge` |
| `cam_compress` | `ros2 run image_transport republish --ros-args -p in_transport:=raw -p out_transport:=compressed -r in:=/surveillance_camera/image_raw -r out/compressed:=/surveillance_camera/image_raw/compressed` | `republish` |

> **Catch:** if the app launches rosbridge, the app can't use rosbridge until it is up. The launcher (channel 1) must work without rosbridge, and the rosbridge tabs should show "waiting for rosbridge" rather than error out.

### 1.5 Non-functional requirements
- Throttle the feeds: camera 100 ms, YOLO 150 ms (about 6 fps), pose 200 ms, map 1000 ms+, status 2000 ms. Use `queue_length: 1`.
- Reconnect automatically (already in `RosBridgeService`).
- No lost state when switching tabs (`AppState`, or `AutomaticKeepAliveClientMixin`).
- Velocity limits from the assignment: v ≤ 1.0 m/s, ω ≤ 2.0 rad/s (the app should clamp to these).
- Decode the large `/map` message off the UI thread (`compute()`), because it is a big JSON array.
- Guard `dart:io` / `Process` behind `kIsWeb` so the Chrome build still compiles.
- Only one thing drives the robot at a time: Drive tab, teleop, or the controller.

---

## 2. Target folder structure

```
lib/
  main.dart                      # app entry, theme, NavigationBar shell
  config/
    app_config.dart              # ws URL, WSL distro, linux user, workspace, map path
    topics.dart                  # every topic name + type (Section 1.3), one place
  services/
    rosbridge_service.dart       # (exists) + unsubscribe, service calls, lastSeen
    wsl_service.dart             # process launcher (channel 1)
    app_state.dart               # persistent logs, activity log, alerts
    api_service.dart             # FastAPI analytics (Phase 8)
    ai_service.dart              # AI commander (optional)
  models/
    activity_entry.dart
    map_info.dart  ros_path.dart  robot_pose.dart
    activity_record.dart         # DB models
  screens/
    dashboard_screen.dart        # Database section, 6 cards
    activity_records_screen.dart
    ros_home_screen.dart         # TabBar with 7 tabs
    ros_launcher_screen.dart
    ros_camera_screen.dart
    ros_yolo_screen.dart
    ros_map_screen.dart
    ros_activity_log_screen.dart
    ros_status_screen.dart
    ros_drive_screen.dart        # Phase 1 RobotScreen moved here
    settings_screen.dart
  widgets/
    dashboard_card.dart  connection_badge.dart  ros_image_view.dart
    activity_badge.dart  console_view.dart  map_painter.dart
  ai_commander/                  # optional
    ai_floating_widget.dart  ai_navigator.dart
assets/app_schema.json           # optional, AI commander
```

### Packages to add (`pubspec.yaml`)
| Package | Why | When |
|---|---|---|
| `web_socket_channel` | rosbridge (already present) | have it |
| `shared_preferences` | persist settings (URL, distro, map path) | Step 2 |
| `intl` | timestamps in logs | Step 6 |
| `http` | FastAPI analytics / AI commander | Step 12 |
| `fl_chart` | charts on the Database dashboard | Step 12 |
| `provider` *(optional)* | only if `ValueNotifier` + singletons get messy (Flutter.pdf ch.10) | any time |

The map image can be built with `dart:ui` `decodeImageFromPixels`, so the `image` package isn't needed.

---

## 3. Sequential build plan

Each step lists what it needs from the ROS side and how to **mock** that input, so Flutter work isn't blocked waiting for Phases 2–6.

### Step 0: Housekeeping (15 min)
- [ ] `git init` and commit the Phase 1 state, so every step can be reverted.
- [ ] Copy the source PDFs/notes into `docs/` (optional, but keeps everything in one place).
- [ ] Replace the default `README.md` with a short project README.

### Step 1: App shell and folder skeleton
- [ ] Create the folders from Section 2.
- [ ] `config/topics.dart`: a constant per topic/type from Section 1.3.
- [ ] `main.dart`: `MaterialApp` with a dark theme, and a `NavigationBar` with **Database | ROS2 Control** (`IndexedStack` so both stay alive).
- [ ] `ros_home_screen.dart`: `DefaultTabController` with 7 tabs (placeholders for now).
- [ ] `widgets/connection_badge.dart`: the green/red "ROS connected" dot in the AppBar (move it out of `main.dart`).
- [ ] Move the Phase 1 `RobotScreen` into `ros_drive_screen.dart` **unchanged**.
- **Done when:** the app launches, all tabs switch, and the Drive tab still drives the robot exactly like Phase 1.

### Step 2: Core services upgrade
- [ ] `RosBridgeService`: add `unsubscribe(topic)` (refcounted, so two screens can share a topic), `callService(name, args)` → `Future` (uses `op: call_service` + `id`), `lastSeen[topic]` timestamps, and a `ValueNotifier<String>` status (connecting / connected / error).
- [ ] Make the URL come from `AppConfig` instead of being hard-coded.
- [ ] `app_state.dart`: singleton with `launcherLogs`, per-key log `StreamController`s, `activityLog`, `activityCounts`, `alerts`.
- [ ] `settings_screen.dart` (gear icon): ws URL, WSL distro (`Ubuntu-24.04`), linux user (`hamza`), workspace (`~/wahab_ros_work`), map yaml path, saved with `shared_preferences`.
- **Done when:** changing the URL in Settings reconnects, and Drive still works.

### Step 3: Drive tab polish (uses what exists today)
- [ ] Hold-to-drive (press and hold) or keyboard **W/A/S/D + Space** (`Focus` + `onKeyEvent`), with STOP always visible.
- [ ] Linear/angular speed sliders, clamped to v ≤ 1.0 and ω ≤ 2.0.
- [ ] Show x, y **and heading (yaw from quaternion)** and the current velocity.
- [ ] Send a zero `Twist` on dispose and on disconnect.
- **Needs:** Phase 1 setup (works now).

### Step 4: WSL process launcher (`wsl_service.dart`) — biggest step
- [ ] Process table from Section 1.4, with the commands kept in `AppConfig`.
- [ ] `ensureScripts()`: write `~/ros2_launcher/<key>.sh` via `wsl -d Ubuntu-24.04 python3 -c "…stdin…"`, then `chmod +x`. Each script sources `/opt/ros/jazzy/setup.bash` and `~/wahab_ros_work/install/setup.bash`, and exports `TURTLEBOT3_MODEL=waffle`, `ROS_DOMAIN_ID=30`, `GALLIUM_DRIVER=d3d12`, `MESA_D3D12_DEFAULT_ADAPTER_NAME=NVIDIA`, `YOLO_NO_INTERACTIVE=1`.
- [ ] `start(key)`: `Process.start('wsl', ['-d', distro, 'bash', '--login', script])`, pipe stdout/stderr through `utf8.decoder` + `LineSplitter` into `AppState.addLog`.
- [ ] `stop(key)`: `pkill -f "<pattern>"` inside WSL, then kill the Windows wrapper.
- [ ] `startAll()` in order with a 2 s gap; `stopAll()` in reverse order; `resetScripts()`.
- [ ] `isRunning` notifier per key (and catch the process exiting by itself).
- [ ] Stdin: `process.stdin.writeln(text)`.
- **Needs:** nothing new; test with `gazebo` + `rosbridge` only.
- **Done when:** the Phase 1 manual steps (Gazebo + rosbridge in two Ubuntu terminals) can be replaced by two clicks.

### Step 5: Launcher screen UI
- [ ] Left: 7 process cards (dot, name, description, Start/Stop).
- [ ] Bottom-left: Start All / Stop All / Reset Scripts.
- [ ] Right: `console_view.dart`, a `ListView.builder` with auto-scroll, colour by `[INFO]/[WARN]/[ERROR]/[LAUNCHER]`, strip ANSI codes.
- [ ] Bottom: tab strip to choose which process console is shown, plus a stdin `TextField`.
- [ ] Logs restored from `AppState` on rebuild.

### Step 6: Activity pipeline (YOLO tab + Activity Log tab)
- [ ] `AppState` subscribes **once** at startup to `/person_activity` and appends `ActivityEntry(time, label)`, so it logs even when the tab isn't open.
- [ ] **YOLO tab:** `ros_image_view.dart` (shared with Camera) on `/yolo/annotated/compressed` at 150 ms, plus `activity_badge.dart` (green Walking / orange Running / red Staying) and per-class counts.
- [ ] **Activity Log tab:** counters at the top, timestamped colour-coded list, ⚠ on Staying, filter chips, Clear button.
- [ ] **Alert:** when Staying is held for 5 s or more (or a `/goal_pose` is seen), show a global red banner/SnackBar: "Intruder staying, robot dispatched".
- **Needs:** Phase 6. **Mock:**
  `ros2 topic pub /person_activity std_msgs/msg/String "{data: Staying}" -r 1`
  and point the YOLO view at `/camera/image_raw/compressed` temporarily.

### Step 7: Camera tab
- [ ] `ros_image_view` on `/surveillance_camera/image_raw/compressed` with an FPS counter, a frame count, and a "no frames for 3 s" overlay.
- [ ] Dropdown to switch the source: surveillance camera / robot camera.
- **Needs:** Phase 2 (overhead camera) + `cam_compress`. **Mock:** robot camera `/camera/image_raw/compressed`.

### Step 8: Map tab — second biggest step
- [ ] `models/map_info.dart`: width, height, resolution, origin; decode `OccupancyGrid.data` in `compute()` into RGBA (−1 grey, 0 white, 100 black, in between shaded), then `decodeImageFromPixels` → `ui.Image`. **Flip Y** (the grid's row 0 is the bottom).
- [ ] `map_painter.dart` (`CustomPainter`): map image, `/planned_path` red polyline, `/smoothed_path` green polyline, robot blue circle + heading arrow from `/amcl_pose` (fall back to `/odom` if there's no AMCL), goal marker.
- [ ] Coordinate helpers (from SIL 14.8 / App Doc 4.3):
  `px = (x − originX)/res`, `py = height − (y − originY)/res`, and the inverse for taps.
- [ ] Zoom/pan with `InteractiveViewer` (or `GestureDetector` scale + offset as in SIL Listing 14.11).
- [ ] **Mode toggle:** *Send Goal* (tap → `/goal_pose` PoseStamped, frame `map`) and *Set Initial Pose* (tap + drag for heading → `/initialpose`), so RViz isn't needed for AMCL.
- [ ] Legend + "Center on robot" button.
- **Needs:** Phase 3 map + Phase 4 AMCL + Phase 5 paths. **Mock now:** serve the practice map from the default world:
  `ros2 run nav2_map_server map_server --ros-args -p yaml_filename:=$HOME/map.yaml` then
  `ros2 lifecycle set /map_server configure && ros2 lifecycle set /map_server activate`;
  fake a path with `ros2 topic pub /planned_path nav_msgs/msg/Path "{header: {frame_id: map}, poses: [{pose: {position: {x: 0.0, y: 0.0}}}, {pose: {position: {x: 1.0, y: 0.5}}}]}"`.
- **Watch out:** `/map` is *transient-local* (latched). If it never arrives through rosbridge, restart rosbridge **after** map_server, or re-subscribe when you open the tab.

### Step 9: Status tab
- [ ] List the ~10 topics (Section 1.3 inputs) with the type, a dot (green if seen within 5 s, else grey), approximate Hz, and the time since the last message.
- [ ] Subscribe with a 2 s throttle (use the `lastSeen` map from Step 2).
- [ ] Optional: "All topics" button calling the `/rosapi/topics` service.
- [ ] Also show the launcher process states and the rosbridge connection here.

### Step 10: Cross-cutting polish
- [ ] One consistent theme (dark), icons, spacing; responsive layout for a small window.
- [ ] Empty/loading states everywhere ("Waiting for rosbridge…", "Start Gazebo in Launcher").
- [ ] Error handling: invalid base64, malformed messages (try/catch in `_onMessage`).
- [ ] Graceful shutdown: on app close, send STOP and offer "Stop all processes?".
- [ ] Check the Chrome build compiles (`flutter run -d chrome`) and the Launcher shows "Windows only".

### Step 11: End-to-end SiL test (assignment Q3b), with screenshots for the report
- [ ] **Scenario 1:** an actor stays more than 5 s. The label goes Walking → Staying, the alert fires only after about 5 s (never for Running), the goal lands near the person on the map, and it appears in the Activity Log (and in the DB, after Step 12).
- [ ] **Scenario 2:** tap a goal. The red A* path and green spline appear without cutting walls, the robot follows them, and the robot pose on the map matches Gazebo.
- [ ] Take the screenshots listed in the App Doc (launcher, console stream, camera + FPS, YOLO with badge, map with paths, activity log, status).

### Step 12: Database section (Phase 8, optional)
- [ ] `api_service.dart` → `http://localhost:8000/api`: `/people/by-date`, `/activities/by-date`, `/activities/by-video`, `/activities/recent`, `/activities/all`, `/activities/max-day`.
- [ ] Models: `ActivityRecord`, `ActivityStat`, etc. with `fromJson`.
- [ ] `dashboard_screen.dart`: 6 `DashboardCard`s, date picker, `fl_chart` bar/pie of activity breakdown.
- [ ] `activity_records_screen.dart`: `DataTable` (Person ID, Building, Activity, Duration) with search, filter, and pagination.
- [ ] Optional bridge: post live `/person_activity` events to the backend, so ROS events land in PostgreSQL.
- **Needs:** FastAPI `backend/main.py` + PostgreSQL (`setup_local_db.py`).

### Step 13: AI Commander (optional extra)
- [ ] `assets/app_schema.json` listing the screens (dashboard, ros_launcher, ros_camera, ros_yolo, ros_map, activity_records).
- [ ] `ai_service.dart`: `POST :5050/ai {query}` and `GET :5050/ai/listen`.
- [ ] `ai_floating_widget.dart`: mic + text field overlay on every screen; `ai_navigator.dart` maps `screen` → tab index.
- [ ] Stretch goal: let it publish goals ("go to the door") as well as switch screens.

---

## 4. Jazzy corrections to apply when copying from the PDFs
| PDF says (Humble) | Use (Jazzy, our setup) |
|---|---|
| `/cmd_vel` `geometry_msgs/Twist` | `geometry_msgs/msg/Twist` with `header` + `twist` |
| `/amcl_pose` "PoseWithCovariance" | `geometry_msgs/msg/PoseWithCovarianceStamped` (pose at `msg.pose.pose`) |
| `wsl -d Ubuntu-22.04`, user `maatif` | `wsl -d Ubuntu-24.04`, user `hamza` |
| `/opt/ros/humble/setup.bash` | `/opt/ros/jazzy/setup.bash` |
| `~/wahab_ros_work2/turtlebot3_ws` | `~/wahab_ros_work` |
| `pkill gzserver\|gzclient` | `pkill -f "gz sim"` (+ `ruby`, `parameter_bridge`) |
| `image_transport republish raw compressed` (positional) | `--ros-args -p in_transport:=raw -p out_transport:=compressed` |
| `ros-humble-rosbridge-suite` | `ros-jazzy-rosbridge-server` (launch with the XML launch file) |
| `pip install` system-wide | `~/yolo_env` venv: the yolo script must `source ~/yolo_env/bin/activate` |
| Missing in PDFs | `export ROS_DOMAIN_ID=30` + NVIDIA `GALLIUM`/`MESA` lines in every launcher script |

## 5. How Flutter steps line up with ROS phases
| ROS phase | Unlocks Flutter step(s) for real (mock before then) |
|---|---|
| 1 ✅ Gazebo + rosbridge | Steps 1–5, 10 |
| 2 Custom world + overhead camera + actors | Step 7 (real), Launcher `gazebo` command |
| 3 Cartographer map | Step 8 map layer |
| 4 AMCL | Step 8 robot pose + initial pose |
| 5 A* → spline → controller | Step 8 paths, goal tapping drives the robot |
| 6 YOLO node | Step 6 (real), Step 11 |
| 7 Full dashboard | Steps 10–11 sign-off |
| 8 PostgreSQL / AI | Steps 12–13 |
