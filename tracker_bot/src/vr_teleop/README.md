# VR Teleoperation Add-On (`vr_teleop`) — Meta Quest 2 WebXR

Add-on ROS 2 package for **Meta Quest 2 WebXR teleoperation** of the TurtleBot3 Waffle without modifying existing topics, Flutter contracts, or requiring an APK install on the headset.

## Status
- **Milestone 1 (Done):** Live robot camera (`640×480 @ 25 FPS`, `queue_length: 1`, single-flight stale-frame dropping) rendered on a WebXR Three.js panel over USB `adb reverse` (`http://localhost:8088/` + `ws://localhost:9090`).
- **Milestone 2 (Done):** Right controller thumbstick driving (`Y` linear, `X` angular, `0.1` deadzone, Waffle limits `±0.26 m/s`, `±1.82 rad/s`), right grip **deadman switch**, in-VR status bar, zero-on-release/exit/disconnect, and wall-clock **0.5 s ROS watchdog** (`vr_cmd_watchdog`).
- **Milestone 3 (Planned):** Camera pan/tilt joints + `JointPositionController` + headset tracking + comfort panel from `/joint_states`.
- **Milestone 4 (Planned):** Latency tuning for Quadro P1000 (4 GB GPU) + final docs.

## Quick Run (Milestones 1 & 2)

### 1. Start Simulation + ROSBridge (WSL2 `Ubuntu-24.04`)
Use the Flutter Dashboard Launcher (**Start All**), or run directly:
```bash
source /opt/ros/jazzy/setup.bash
source ~/surveillance_ros_ws/install/setup.bash
export ROS_DOMAIN_ID=30
ros2 launch surveillance_sim surveillance_world.launch.py bridge_clock:=true robot:=true rosbridge:=true
```

### 2. Start VR Web Server + Safety Watchdog (WSL2)
```bash
source /opt/ros/jazzy/setup.bash
source ~/surveillance_ros_ws/install/setup.bash
export ROS_DOMAIN_ID=30
ros2 launch vr_teleop vr_teleop.launch.py
```
Launch arguments:
- `web_port:=8088` — HTTP port for WebXR client
- `rosbridge:=false` — set `true` only if `rosbridge_websocket` isn't already running
- `watchdog_timeout:=0.5` — seconds without `/vr/cmd_vel` before auto-stop
- `max_linear:=0.26` — TurtleBot3 Waffle linear speed limit (m/s)
- `max_angular:=1.82` — TurtleBot3 Waffle angular speed limit (rad/s)

### 3. Forward Ports to Quest 2 over USB (Windows PowerShell)
```powershell
.\scripts\connect_quest.ps1
```

### 4. Controls
| Mode | Deadman | Move / Turn |
| :--- | :--- | :--- |
| **Meta Quest 2** | Hold **Right Grip** (`buttons[1]`) | **Right Thumbstick** Y = forward/back, X = turn left/right |
| **Desktop Preview** | Hold **Shift** | **WASD** or **Arrow Keys** |

Releasing the grip, losing the controller, exiting VR, hiding the tab, or disconnecting sends an immediate zero `Twist`. If commands stop without an explicit zero, `vr_cmd_watchdog` sends one zero `Twist` to `/cmd_vel` after **0.5 s** (using wall-clock time so it still fires when Gazebo pauses) and then stays silent.
