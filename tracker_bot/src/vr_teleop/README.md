# VR Teleoperation Add-On (`vr_teleop`) — Meta Quest 2 WebXR

Add-on ROS 2 package for **Meta Quest 2 WebXR teleoperation** of the TurtleBot3 Waffle without modifying existing topics, Flutter contracts, or requiring an APK install on the headset.

## Status
- **Milestone 1 (Done):** Live robot camera (`640×480 @ 25 FPS`, `queue_length: 1`, single-flight stale-frame dropping) rendered on a WebXR Three.js panel over USB `adb reverse` (`http://localhost:8088/` + `ws://localhost:9090`).
- **Milestone 2 (Done):** Right controller thumbstick driving (`Y` linear, `X` angular, `0.1` deadzone, Waffle limits `±0.26 m/s`, `±1.82 rad/s`), right grip **deadman switch**, in-VR status bar, zero-on-release/exit/disconnect, and wall-clock **0.5 s ROS watchdog** (`vr_cmd_watchdog`).
- **Milestone 3 (Done):** Revolute `camera_pan_joint` (`±1.57 rad`) & `camera_tilt_joint` (`±0.60 rad`) with Gazebo `JointPositionController`, bridged `/vr/camera_pan_cmd` & `/vr/camera_tilt_cmd`, `/joint_states` feedback, smoothed ≤30 Hz head tracking, **A-button recenter**, and comfort panel tracking actual camera orientation.
- **Milestone 4 (Planned):** Latency tuning for Quadro P1000 (4 GB GPU) + final docs.

## Quick Run (Milestones 1–3)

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

### 3. Forward Ports to Quest 2 over USB (Windows PowerShell)
```powershell
.\scripts\connect_quest.ps1
```

### 4. Controls
| Mode | Deadman | Drive | Camera Pan / Tilt | Recenter |
| :--- | :--- | :--- | :--- | :--- |
| **Meta Quest 2** | Hold **Right Grip** (`buttons[1]`) | **Right Thumbstick** | Move your **headset** (clamped & smoothed, ≤30 Hz) | **A button** (`buttons[4]`) |
| **Desktop Preview** | Hold **Shift** | **WASD** / Arrows | **I / J / K / L** | **R** key or button |

The Three.js video panel rotates inside `panelPivot` using the camera's **actual** `camera_pan_joint` and `camera_tilt_joint` positions from `/joint_states` to reduce motion sickness. Exiting VR automatically sends `(0, 0)` to both `/vr/cmd_vel` and the pan/tilt camera joints.
