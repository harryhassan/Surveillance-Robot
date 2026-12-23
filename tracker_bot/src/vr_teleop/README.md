# VR Teleoperation Add-On (`vr_teleop`) — Meta Quest 2 WebXR

Add-on ROS 2 package for **Meta Quest 2 WebXR teleoperation** of the TurtleBot3 Waffle without modifying existing topics, Flutter contracts, or requiring an APK install on the headset.

## Status
- **Milestone 1 (Done):** Live robot camera (`640×480 @ 25 FPS`, `queue_length: 1`, single-flight stale-frame dropping) rendered on a WebXR Three.js panel over USB `adb reverse` (`http://localhost:8088/` + `ws://localhost:9090`).
- **Milestone 2 (Next):** Right thumbstick driving with grip deadman switch + 0.5 s ROS-side watchdog.
- **Milestone 3 (Planned):** Camera pan/tilt joints + `JointPositionController` + headset tracking + comfort panel from `/joint_states`.
- **Milestone 4 (Planned):** Latency tuning for Quadro P1000 (4 GB GPU) + final docs.

## Quick Run (Milestone 1)

### 1. Start Simulation + ROSBridge (WSL2 `Ubuntu-24.04`)
Use the Flutter Dashboard Launcher (**Start All**), or run directly:
```bash
source /opt/ros/jazzy/setup.bash
source ~/surveillance_ros_ws/install/setup.bash
export ROS_DOMAIN_ID=30
ros2 launch surveillance_sim surveillance_world.launch.py bridge_clock:=true robot:=true rosbridge:=true
```

### 2. Start VR Web Server (WSL2)
```bash
source /opt/ros/jazzy/setup.bash
source ~/surveillance_ros_ws/install/setup.bash
export ROS_DOMAIN_ID=30
ros2 launch vr_teleop vr_teleop.launch.py
```
*(Pass `rosbridge:=true` only if `rosbridge_websocket` is not already running on port 9090.)*

### 3. Forward Ports to Quest 2 over USB (Windows PowerShell)
```powershell
.\scripts\connect_quest.ps1
```
This runs `adb reverse tcp:8088 tcp:8088` and `adb reverse tcp:9090 tcp:9090` and verifies Windows ↔ WSL2 mirrored `localhost` reachability.

### 4. Open in Meta Quest Browser
Navigate to:
```text
http://localhost:8088/
```
`localhost` counts as a secure WebXR context in Meta Quest Browser. Tap **Enter VR** to view the live robot camera on the comfort panel.

### Desktop Preview
You can also open `http://localhost:8088/` in Brave/Chrome on Windows to verify live FPS, dropped frames, decode latency, and topic switching (`/tb3_camera/image_raw/compressed` or `/camera/image_raw/compressed`).
