# Surveillance Robot (Unified Repository)

This repository combines the **Flutter desktop, Android APK & Web dashboard** (`frontend/`) and the **ROS 2 Jazzy + Gazebo Harmonic simulation/navigation/perception backend** (`tracker_bot/`) into a single project, with scripts to link and build the ROS 2 packages in WSL2 Ubuntu 24.04.

> **Complete Build & Run Guide (`.exe`, `.apk`, Web/Brave, Wi-Fi & Raspberry Pi WebSockets):** see [BUILD_AND_RUN_GUIDE.md](BUILD_AND_RUN_GUIDE.md).

## Repository Layout

```text
Surveillance-Robot/
├── frontend/                     # Flutter dashboard (surveillance_app), FastAPI DB/AI servers, Pi DHT11 helpers
├── tracker_bot/                  # ROS 2 Jazzy packages (custom_navigation, surveillance_sim, vision_perception) & maps
│   ├── src/
│   │   ├── custom_navigation/
│   │   ├── surveillance_sim/
│   │   └── vision_perception/
│   └── maps/
│       ├── sim_world.yaml
│       └── sim_world.pgm
├── scripts/
│   ├── connect_wsl.ps1           # Windows PowerShell wrapper to link & build in WSL
│   └── connect_wsl.sh            # WSL script: symlink packages, copy map, colcon build, verify prefixes
└── docs/
    └── TRACKER_BOT_WSL_SETUP.md  # Step-by-step manual WSL connection guide
```

## Quick Start

### 1. Connect and build the ROS 2 workspace in WSL

From PowerShell in the repo root:

```powershell
.\scripts\connect_wsl.ps1
```

Optional flags:
- `-Distro Ubuntu-24.04` (default)
- `-Workspace '$HOME/surveillance_ros_ws'` (default)
- `-InstallDeps` (runs `rosdep install --from-paths src --ignore-src -r -y`; requires `sudo rosdep init && rosdep update` once first)

The script:
1. Verifies `tracker_bot/src/{custom_navigation,surveillance_sim,vision_perception}`.
2. Symlinks all three packages into `$WORKSPACE/src/`.
3. Copies `sim_world.yaml` and `sim_world.pgm` into `~/maps/`.
4. Sources `/opt/ros/jazzy/setup.bash`, runs `colcon build --symlink-install`, and verifies `ros2 pkg prefix` for each package.

### 2. Run the Flutter desktop dashboard

```powershell
cd frontend
flutter pub get
flutter run -d windows
```

### 3. Verify `surveillance_app` Settings

Defaults are pre-configured for the linked WSL workspace on this machine:

| Setting | Value |
| :--- | :--- |
| **WSL distro** | `Ubuntu-24.04` |
| **Linux user** | `harry` |
| **ROS workspace** | `/home/harry/surveillance_ros_ws` |
| **Map YAML** | `/home/harry/maps/sim_world.yaml` |
| **Output map prefix** | `/home/harry/maps/auto_map` |
| **ROS domain ID** | `30` |
| **rosbridge URL** | `ws://localhost:9090` |

> If you are setting up on a different PC, update **Linux user**, **ROS workspace**, and **Map YAML** in **Settings** to match the output printed by `scripts/connect_wsl.ps1`.

Use the dashboard **Launcher** tab to start the integrated simulation; do not launch separate AMCL or SLAM instances alongside it.

## Rebuilding after updating `tracker_bot/`

Because the WSL workspace uses symlinks directly into `tracker_bot/src/`, rebuild after pulling or editing ROS packages:

```bash
source /opt/ros/jazzy/setup.bash
export ROS_DOMAIN_ID=30
cd /home/harry/surveillance_ros_ws
colcon build --symlink-install
source install/setup.bash
```

Or re-run `.\scripts\connect_wsl.ps1` from Windows PowerShell.

## Optional Services

- **Analytics API (FastAPI + PostgreSQL):** run `bash frontend/backend/setup_wsl.sh` inside WSL Ubuntu 24.04 (from the repo root).
- **AI Commander (FastAPI + Groq):** run `bash frontend/ai_backend/setup_ai_wsl.sh` inside WSL Ubuntu 24.04 (from the repo root).
