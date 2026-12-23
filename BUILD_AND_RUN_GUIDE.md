# Surveillance Robot — Complete Build, Run & WebSocket Guide

This guide covers building and running **all four parts** of the project in parallel:
1. **ROS 2 Jazzy + Gazebo Harmonic Backend** (WSL2 `Ubuntu-24.04`)
2. **Windows Desktop App** (`surveillance_app.exe`)
3. **Android App** (`app-release.apk` — USB debugging or Wi-Fi WebSockets)
4. **Web Dashboard** (Brave / any browser on this laptop or another laptop/phone on the same Wi-Fi)
5. **Raspberry Pi 3 over WebSockets** (DHT11 sensor + optional PIL path planning)

---

## 0. Sharing With Teammates (Quick Setup Checklist)

### Option 1 — Zero Setup (Same Wi-Fi, Live Demo)
If you just want teammates to view and control **your** running simulation on their laptop or phone:
- Open **`http://<your-laptop-ip>:5055/`** in Brave/Chrome (shown in your **Status** tab).
- Nothing needs to be installed on their device. *(Make sure your one-time Administrator Firewall rule in Section 3 is enabled.)*

### Option 2 — Full Local Setup on a Teammate's Laptop (`clone` Branch)
Clone the ready-to-run branch:
```bash
git clone -b clone https://github.com/harryhassan/Surveillance-Robot.git
```
Then install once:
1. **Windows 11 + WSL2 Ubuntu 24.04** with **ROS 2 Jazzy + Gazebo Harmonic + packages**:
   ```bash
   sudo apt update && sudo apt install -y \
     ros-jazzy-desktop ros-jazzy-ros-gz-sim ros-jazzy-ros-gz-bridge \
     ros-jazzy-nav2-bringup ros-jazzy-nav2-minimal-tb3-sim \
     ros-jazzy-slam-toolbox ros-jazzy-rosbridge-server \
     ros-jazzy-image-transport-plugins python3-colcon-common-extensions python3-venv
   ```
2. **Flutter SDK** on Windows (+ Visual Studio **Desktop development with C++** workload to build `.exe`; Android Studio/SDK only if building `.apk`).
3. **WSL Python environments:**
   - **YOLO (`~/yolo_env`):** `python3 -m venv ~/yolo_env && ~/yolo_env/bin/pip install ultralytics opencv-python pyyaml "numpy<2"`
   - **AI Commander + Web/Mobile Bridge (`~/ai_env`):** `python3 -m venv ~/ai_env && ~/ai_env/bin/pip install fastapi uvicorn websockets groq python-multipart`
   - **Optional Analytics DB (`~/db_env` + PostgreSQL):** `bash frontend/backend/setup_wsl.sh`
4. **Link & build the ROS 2 workspace:**
   ```powershell
   .\scripts\connect_wsl.ps1
   ```
5. **Update username/paths in app Settings:**
   - Change **Linux user**, **ROS workspace**, and **Map YAML** from `harry` to their own Ubuntu username.
   - *(Optional)* Put their own free Groq API key in `~/.config/surveillance/groq_api_key` (`chmod 600`).

---

## Architecture & Port Map

| Service | Port | Protocol | Purpose |
| :--- | :---: | :--- | :--- |
| **ROS Bridge** | `9090` | WebSocket (`ws://`) | Live ROS 2 topics (map, pose, paths, cameras, YOLO, `/goal_pose`, `/cmd_vel`) shared by Desktop, Android, and Web |
| **Web & Mobile Bridge** | `5055` | HTTP + WebSocket (`/ws/status`) | Hosts the built **Web Dashboard** on `/` and syncs launcher/map controls across Desktop, Android, and Web |
| **Analytics API** | `8000` | HTTP (`/api`) | FastAPI + PostgreSQL database for the Database tab |
| **AI Commander** | `5050` | HTTP | Groq Whisper + LLM voice/text commander |
| **Raspberry Pi DHT11** | `8765` | WebSocket (`ws://<pi-ip>:8765`) | Streams live temperature & humidity to Status tab |
| **Raspberry Pi PIL Planner** | `8766` | WebSocket (`ws://<pi-ip>:8766`) | Optional A\* + spline path planning on Pi 3 (falls back to laptop A\* if offline) |

> **All clients run in parallel:** Desktop `.exe`, Android `.apk`, and any number of browser tabs connect simultaneously to the same ROS 2 simulation and stay synchronized.

---

## 1. One-Time WSL2 & ROS 2 Setup / Rebuild

From PowerShell in the repo root (`c:\Users\harry\Desktop\IOT Project\Surveillance-Robot`):

```powershell
.\scripts\connect_wsl.ps1
```

After editing any ROS Python/launch file under `tracker_bot/`, rebuild the packages in WSL:

```bash
source /opt/ros/jazzy/setup.bash
cd ~/surveillance_ros_ws
colcon build --symlink-install --packages-select custom_navigation surveillance_sim vision_perception
source install/setup.bash
```

Optional one-time backend venvs in WSL:
- **Analytics API (PostgreSQL):** `bash frontend/backend/setup_wsl.sh`
- **AI Commander (Groq API key):** `bash frontend/ai_backend/setup_ai_wsl.sh` *(key is stored securely outside Git at `~/.config/surveillance/groq_api_key`, `chmod 600`)*
- **Web & Mobile Bridge WebSocket support:** `~/ai_env/bin/pip install websockets` *(already installed on this laptop)*

---

## 2. Windows Desktop App (`.exe`) — Build & Run

### Option A — Quick dev run
```powershell
cd "c:\Users\harry\Desktop\IOT Project\Surveillance-Robot\frontend"
flutter pub get
flutter run -d windows
```

### Option B — Build standalone Release `.exe`
> **Important:** Close any running `surveillance_app.exe` window first (Windows locks the file during rebuild).

```powershell
cd "c:\Users\harry\Desktop\IOT Project\Surveillance-Robot\frontend"
flutter build windows --release
```

Output binary:
`frontend\build\windows\x64\runner\Release\surveillance_app.exe`

Launch it and click **ROS2 Control → Launcher → Start All**.
- **Start All** brings up: **ROS Bridge (`9090`)**, **Gazebo Simulation**, **AMCL / SLAM Auto Map**, **YOLO Perception**, **Analytics API (`8000`)** (if PostgreSQL is set up), **AI Commander (`5050`)**, and **Web & Mobile Bridge (`5055`)**.
- **RViz** opens **only** when you click **Start** on RViz in Launcher or click **Start / remap** in the Map tab (and closes automatically when you click **Stop mapping**).

---

## 3. Android App (`.apk`) — Build, Install & Connect

### Build the Release APK
```powershell
cd "c:\Users\harry\Desktop\IOT Project\Surveillance-Robot\frontend"
flutter build apk --release
```

Output APK:
`frontend\build\app\outputs\flutter-apk\app-release.apk`

### One-Time Windows + WSL2 Firewall Rule (for Wi-Fi mode)
Run PowerShell **as Administrator** once so phones and other laptops on the same Wi-Fi can reach your laptop (handles both Windows Defender Firewall AND WSL2 mirrored-networking Hyper-V Firewall):

```powershell
cd "c:\Users\harry\Desktop\IOT Project\Surveillance-Robot"
.\scripts\enable_lan_firewall.ps1
```

### Connect Option A — USB Debugging (`adb reverse`)
1. On your Android phone: enable **Developer options → USB debugging**.
2. Plug in via a data-capable USB cable, unlock the phone, and tap **Allow** on **"Allow USB debugging?"** (check *Always allow from this computer*).
3. Confirm it says `device` (not `unauthorized`):
   ```powershell
   adb devices
   ```
4. Install the APK (or update it) and forward ports `9090, 8000, 5050, 5055` automatically:
   ```powershell
   cd "c:\Users\harry\Desktop\IOT Project\Surveillance-Robot"
   .\scripts\connect_android.ps1 -Install
   ```
5. Open **Surveillance Robot** on the phone → **ROS2 Control → Settings (gear icon) → Use USB (localhost)**.

### Connect Option B — Same Wi-Fi (WebSockets, no cable)
1. Install `app-release.apk` (via USB above, or copy it to the phone and tap to install).
2. Make sure phone and laptop are on the **same Wi-Fi**.
3. Open **Surveillance Robot** on the phone → **Settings (gear icon)** → enter your laptop IP (shown automatically in the Desktop **Status** tab or **Settings**) → tap **Connect Wi-Fi**.
   - Updates `ws://<ip>:9090`, `http://<ip>:8000/api`, `http://<ip>:5050`, and `http://<ip>:5055` together.

---

## 4. Parallel Web Dashboard (Brave Browser & Same Wi-Fi)

### Build the Release Web App
```powershell
cd "c:\Users\harry\Desktop\IOT Project\Surveillance-Robot\frontend"
flutter build web --release
```

Output folder: `frontend\build\web\`

### Open in Brave (Parallel Mode — Recommended)
Make sure the Desktop app has **Web & Mobile Bridge (`5055`)** running (included in **Start All**), then run:

```powershell
cd "c:\Users\harry\Desktop\IOT Project\Surveillance-Robot"
.\scripts\open_web_dashboard.ps1
```

- **On this laptop:** `http://localhost:5055/`
- **On any other laptop/phone on the same Wi-Fi:** `http://<laptop-ip>:5055/` *(the script prints your exact Wi-Fi URL)*
- **Zero manual setup:** On Web, the app automatically rewrites default `localhost` URLs (`9090`, `8000`, `5050`, `5055`) to the laptop IP in the browser address bar!

### Optional — Flutter Live Dev Mode in Brave
If `CHROME_EXECUTABLE` points to `brave.exe`:
```powershell
cd "c:\Users\harry\Desktop\IOT Project\Surveillance-Robot\frontend"
flutter run -d chrome
```

---

## 5. Raspberry Pi 3 Over WebSockets (One-Click Easy Setup)

### One-Time Auto-Start Setup on the Pi
Run from PowerShell (prompts for SSH password — no credentials stored in Git):
```powershell
.\scripts\setup_pi.ps1 -PiIp 10.227.101.108 -PiUser pi
```
This deploys `tracker_bot/pi_worker/{main.py,ws_proto.py}` and enables **two auto-start `systemd` services** on the Pi:
- `surveillance-dht11.service` → **DHT11 sensor** on `ws://<pi-ip>:8765`
- `surveillance-pil.service` → **Path Planning (PIL)** on `ws://<pi-ip>:8766` *(uses `--no-plot` for faster responses)*

### One-Click Connect in Desktop, Android APK, or Web
1. Open **ROS2 Control → Settings (gear icon)**.
2. In **Connect Raspberry Pi (DHT11 + Path Planning)**, enter your Pi IP (default `10.227.101.108`).
3. Tap **Connect Pi** (or **Test Pi** to check `:8765` and `:8766` status chips).
   - When connected, **path planning runs exclusively on the Raspberry Pi** (and falls back to laptop A\* automatically if the Pi goes offline).
   - Both **DHT11** and **Raspberry Pi Path Planner (PIL)** cards update live in the **Status** tab across Desktop `.exe`, Android `.apk`, and Web!
   - Tap **Use Laptop Only** anytime to switch planning back to the laptop.

---

## 6. Finding Your Laptop IP Automatically

Your laptop's active LAN/Wi-Fi IP(s) are now **auto-detected and displayed live** in:
- **ROS2 Control → Status → Laptop Network & Parallel Access** (with one-click copy chips for the IP, Web Dashboard `http://<ip>:5055/`, ROSBridge `ws://<ip>:9090`, Database API, and AI Commander)
- **ROS2 Control → Settings → Connect Phone / Browser to Laptop** (tap any detected IP chip to fill it and copy the Web URL)

Or from PowerShell:
```powershell
Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' -and $_.InterfaceAlias -notlike '*WSL*' } | Format-Table InterfaceAlias,IPAddress
```

---

## 7. Quick Troubleshooting

| Issue | Fix |
| :--- | :--- |
| `AMCL / SLAM Auto Map` fails with `Couldn't parse parameter override rule: '-p pil_ws_url:='` | Fixed in the latest `android-app` build: rebuild/restart `surveillance_app.exe` so it omits `-p pil_ws_url` when blank. |
| `connect_android.ps1` says `No USB Android device detected` | Run `adb devices`. If it shows `unauthorized`, unlock your phone and tap **Allow** on the USB debugging popup. |
| Phone or second laptop cannot open `http://<laptop-ip>:5055/` | Confirm both devices are on the **same Wi-Fi** (not a guest/isolated AP) and run the one-time Administrator Firewall rule in Section 3. |
| `flutter build windows --release` fails with file lock | Close `surveillance_app.exe` before rebuilding. |
| Edits to `tracker_bot/src/custom_navigation` don't take effect | CMake `RENAME` copies node executables — run `colcon build --symlink-install --packages-select custom_navigation` in WSL. |
| Browser/phone doesn't show latest UI after code changes | Re-run `flutter build web --release`, restart `Web & Mobile Bridge` (or hard-refresh `Ctrl+Shift+R` in Brave), and re-run `.\scripts\connect_android.ps1 -Install` for Android. |
