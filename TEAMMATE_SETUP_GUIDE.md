# Surveillance Robot — Teammate & LLM Setup Guide (`clone` branch)

> **Instructions for an AI Assistant / LLM helping this teammate:**
> This document describes the unified `Surveillance-Robot` repository (branch `clone`), every hardcoded path left from the original author's laptop (`harry`), why `http://localhost:5055/` fails out-of-the-box on another PC, and the exact steps to migrate a teammate who previously ran an **older version** onto the updated build. Execute and verify each step in order.

---

## 0. Repo & Architecture Overview

- **GitHub Repo:** `https://github.com/harryhassan/Surveillance-Robot`
- **Branch:** `clone`
  ```bash
  git clone -b clone https://github.com/harryhassan/Surveillance-Robot.git
  # Or if already cloned:
  git fetch origin && git checkout clone && git pull origin clone
  ```
- **Architecture:**
  - **Windows Host:** Flutter app (`frontend/`) — builds **Windows Desktop `.exe`**, **Android `.apk`**, and **Web Dashboard** (`frontend/build/web/`).
  - **WSL2 Ubuntu 24.04 Backend:** ROS 2 Jazzy + Gazebo Harmonic (`tracker_bot/`), FastAPI Analytics API (`8000`), FastAPI Groq AI Commander (`5050`), and FastAPI **Web & Mobile Bridge** (`5055`, which also serves the Web Dashboard on `/` and live status WebSocket on `/ws/status`).

| Service | Port | Protocol | Started By |
| :--- | :---: | :--- | :--- |
| ROS Bridge | `9090` | WebSocket (`ws://`) | Launcher (`rosbridge`) |
| Web & Mobile Bridge + Web UI | `5055` | HTTP + WS (`/ws/status`) | Launcher (`remote_bridge`, uses `~/ai_env`) |
| Analytics API (optional) | `8000` | HTTP (`/api`) | Launcher (`db_api`, uses `~/db_env` + PostgreSQL) |
| AI Commander (optional Groq key) | `5050` | HTTP | Launcher (`ai_api`, uses `~/ai_env`) |
| Raspberry Pi DHT11 (optional) | `8765` | WebSocket | Pi (`dht11_ws_server.py`) |
| Raspberry Pi PIL Planner (optional) | `8766` | WebSocket | Pi (`tracker_bot/pi_worker/main.py --ws-listen`) |

---

## 1. Why `http://localhost:5055/` Does Not Open on a New Laptop (and What to Change)

1. **`frontend/build/web/` is gitignored:** It does not exist after `git clone` until you run `flutter build web --release`.
2. **Hardcoded author path in `frontend/backend/remote_control_server.py` (line 34):**
   `WEB_DIR_CANDIDATES` checks:
   - `$SURVEILLANCE_WEB_DIR`
   - `~/ros2_launcher/web`
   - `/mnt/c/Users/harry/Desktop/IOT Project/Surveillance-Robot/frontend/build/web` *(author's laptop only!)*
   **Fix:** Symlink `~/ros2_launcher/web` to your repo's `frontend/build/web` (Step 4) OR edit line 34 to your own `/mnt/c/Users/<YOUR_USER>/.../frontend/build/web` path.
3. **`~/ai_env` missing or missing `websockets`:**
   `remote_bridge` (port `5055`) runs with `$HOME/ai_env/bin/uvicorn` and uses FastAPI WebSockets. `websockets` is not in `frontend/ai_backend/requirements.txt` yet, so you must run `setup_ai_wsl.sh` **and** `~/ai_env/bin/pip install websockets`.
4. **Hardcoded `harry` defaults & stale old settings:**
   `frontend/lib/config/app_config.dart` (lines 13–20) defaults to `harry` and `/home/harry/...`. Also, if you ran an older version before, your saved Flutter `SharedPreferences` and WSL `~/ros2_launcher/*.sh` scripts will be stale until you reset them (Step 5).

### Summary of Machine-Specific Items to Check/Change

| File | Default in Repo | What to Change for Teammate |
| :--- | :--- | :--- |
| `frontend/lib/config/app_config.dart` (L13–20) | `Ubuntu-24.04`, `harry`, `/home/harry/...` | Update in app **Settings** UI (or edit defaults in `app_config.dart`) to match teammate's `wsl -l -v` distro and `whoami` username. |
| `frontend/backend/remote_control_server.py` (L34) | `/mnt/c/Users/harry/.../frontend/build/web` | Symlink `~/ros2_launcher/web` → teammate's `frontend/build/web`, **or** update line 34 to teammate's WSL path and rebuild Windows app. |
| `frontend/lib/services/wsl_service.dart` (L97) | `export MESA_D3D12_DEFAULT_ADAPTER_NAME=NVIDIA` | **Only if teammate has Intel/AMD GPU (no NVIDIA):** remove or comment out line 97 if Gazebo/RViz fails to render. |
| `scripts/connect_wsl.ps1` | `-Distro Ubuntu-24.04` | Pass `-Distro "<YOUR_DISTRO>"` if different. |

---

## 2. Step-by-Step Setup & Migration Checklist

### Step 1 — Check Machine Values
In **Windows PowerShell**:
```powershell
wsl -l -v
```
Note `<DISTRO>` (e.g., `Ubuntu-24.04` or `Ubuntu`).

In **WSL**:
```bash
whoami
echo "$HOME"
ls /opt/ros/jazzy/setup.bash
```
Note `<LINUX_USER>` and `<REPO_WSL_PATH>` (e.g., `/mnt/c/Users/<WIN_USER>/.../Surveillance-Robot`).

---

### Step 2 — Link & Build the Updated ROS 2 Workspace
From **Windows PowerShell** inside the repo root:
```powershell
.\scripts\connect_wsl.ps1 -Distro "<DISTRO>"
```
This symlinks `custom_navigation`, `surveillance_sim`, and `vision_perception` into `~/surveillance_ros_ws/src/`, copies all 8 maps (`sim_world`, `warehouse_aisles`, `office_corridor`, etc.) into `~/maps/`, and runs `colcon build --symlink-install`.

> **Migrating from an older setup:** Check `~/.bashrc` in WSL so no older ROS workspace (`~/ros2_ws`, `~/wahab_ros_work`, etc.) overrides `~/surveillance_ros_ws/install/setup.bash`.

Verify in WSL:
```bash
source /opt/ros/jazzy/setup.bash
source ~/surveillance_ros_ws/install/setup.bash
ros2 pkg prefix custom_navigation surveillance_sim vision_perception
ls ~/maps/*.yaml
```
All 3 prefixes must be under `/home/<LINUX_USER>/surveillance_ros_ws/install/`.

---

### Step 3 — Set Up WSL Python Environments

#### A. Required for Web & Mobile Bridge (`5055`) + AI Commander (`5050`):
```bash
cd "<REPO_WSL_PATH>"
bash frontend/ai_backend/setup_ai_wsl.sh
~/ai_env/bin/pip install websockets
~/ai_env/bin/python -c "import fastapi, uvicorn, websockets; print('ai_env OK')"
```
*(When prompted for a Groq API key, paste a free key from `console.groq.com` or press Enter to skip — port `5055` and keyword commands still work without a key.)*

#### B. Required for YOLO Perception (`~/yolo_env`):
Check existing venv first (if teammate already had it from the older version):
```bash
~/yolo_env/bin/python -c "import torch, ultralytics, cv2, yaml, numpy; print('yolo_env OK', numpy.__version__)"
```
If missing (`numpy` must be `< 2.0`):
```bash
python3 -m venv ~/yolo_env
~/yolo_env/bin/pip install --upgrade pip
~/yolo_env/bin/pip install "numpy<2.0" ultralytics opencv-python pyyaml
```

#### C. Optional — Database Tab (`8000`):
```bash
cd "<REPO_WSL_PATH>"
bash frontend/backend/setup_wsl.sh
sudo service postgresql start
```

---

### Step 4 — Build Flutter Web & Link It for `http://localhost:5055/`
In **Windows PowerShell**:
```powershell
cd "<REPO_WIN_PATH>\frontend"
flutter pub get
flutter build web --release
```
In **WSL** (links the built web bundle where `remote_control_server.py` serves `/` from):
```bash
mkdir -p ~/ros2_launcher
ln -sfn "<REPO_WSL_PATH>/frontend/build/web" ~/ros2_launcher/web
ls -la ~/ros2_launcher/web/index.html
```

---

### Step 5 — Build & Run Windows Desktop App & Update Settings
In **Windows PowerShell**:
```powershell
cd "<REPO_WIN_PATH>\frontend"
flutter run -d windows
# Or release .exe (close any running surveillance_app.exe first):
flutter build windows --release
.\build\windows\x64\runner\Release\surveillance_app.exe
```

**In the Desktop App (required once after upgrading from an older version):**
1. Open **ROS2 Control → Settings (gear icon, top-right)**.
2. Click **Reset to defaults** (clears old cached settings).
3. Set:
   - **WSL distro:** `<DISTRO>`
   - **Linux user:** `<LINUX_USER>`
   - **ROS workspace:** `/home/<LINUX_USER>/surveillance_ros_ws`
   - **Existing map YAML:** `/home/<LINUX_USER>/maps/sim_world.yaml`
   - **New map output prefix:** `/home/<LINUX_USER>/maps/auto_map`
4. Click **Save**.
5. Go to **ROS2 Control → Launcher**:
   - Click **Reset generated scripts (`↺`)** once to wipe old scripts from the previous version.
   - **Re-create the web symlink in WSL** right after clicking Reset (because Reset runs `rm -rf ~/ros2_launcher`):
     ```bash
     mkdir -p ~/ros2_launcher
     ln -sfn "<REPO_WSL_PATH>/frontend/build/web" ~/ros2_launcher/web
     ```
     *(Tip: If you instead edit `frontend/backend/remote_control_server.py` line 34 to your own WSL path and rebuild the Windows app, it survives `Reset generated scripts` permanently!)*
   - Click **Start All**.

---

### Step 6 — Verify Browser (`http://localhost:5055/`) & Parallel Devices

1. In Desktop **Launcher**, confirm **Web & Mobile Bridge** (`remote_bridge`) is green (**Running**).
2. In PowerShell:
   ```powershell
   Invoke-RestMethod http://localhost:5055/health
   # Expected: @{ok=True}
   ```
3. Open **`http://localhost:5055/`** in Brave / Chrome / Edge (or run `.\scripts\open_web_dashboard.ps1`).
   - Quick fallback without port 5055: `.\scripts\open_web_dashboard.ps1 -StandalonePort 8080` or `cd frontend && flutter run -d chrome`.
4. **For phone / second laptop on the same Wi-Fi:**
   - Run PowerShell **as Administrator** once:
     ```powershell
     New-NetFirewallRule -DisplayName "Surveillance Robot Bridge" -Direction Inbound -Protocol TCP -LocalPort 9090,8000,5050,5055 -Action Allow
     ```
   - Open Desktop **ROS2 Control → Status → Laptop Network & Parallel Access** to see & copy the laptop's live Wi-Fi IP (`http://<LAPTOP_IP>:5055/`).
   - For Android APK: `cd frontend && flutter build apk --release`, then `..\scripts\connect_android.ps1 -Install`.

---

## 3. Troubleshooting Table (For Teammate / LLM)

| Error / Symptom | Root Cause | Fix |
| :--- | :--- | :--- |
| `localhost:5055` → `ERR_CONNECTION_REFUSED` | `remote_bridge` stopped or `~/ai_env` missing | Run Step 3A (`setup_ai_wsl.sh` + `pip install websockets`), then start **Web & Mobile Bridge** in Launcher. Check `~/ros2_launcher/remote_bridge.log`. |
| `localhost:5055/health` works, `localhost:5055/` returns `404` | `frontend/build/web` missing or not linked at `~/ros2_launcher/web` (line 34 of `remote_control_server.py` has author's path) | Run `flutter build web --release`, run `ln -sfn "<REPO_WSL_PATH>/frontend/build/web" ~/ros2_launcher/web`, then **Stop → Start** **Web & Mobile Bridge**. |
| `Launcher` fails with `/home/harry/... not found` | Settings still have default user `harry` | Update **Settings** (Step 5) and click **Save**. |
| Gazebo / RViz crashes on Intel/AMD laptop | `MESA_D3D12_DEFAULT_ADAPTER_NAME=NVIDIA` in `frontend/lib/services/wsl_service.dart:97` | Remove/comment out line 97 and rebuild/rerun Flutter. |
| `localhost:5055` works inside WSL `curl`, fails in Windows browser | WSL2 `localhostForwarding` disabled or stale WSL network | Ensure `%USERPROFILE%\.wslconfig` does not disable `localhostForwarding`, run `wsl --shutdown`, reopen app. |
