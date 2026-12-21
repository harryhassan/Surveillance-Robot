# Interface Contract & Teammate Guide: Surveillance App ↔ ROS Nodes

**Version 2.2 · 2026-12-08**

This is the active app-to-ROS topic contract. The dashboard source is D:\surveillance_app; ROS packages are in D:\Yolo_detection\Tracker-Bot. Runtime is Ubuntu-24.04 / ROS Jazzy in WSL at ~/wahab_ros_work, domain 30.

The dashboard starts rosbridge, Gazebo, and custom_navigation auto_map_manager. The manager chooses saved-map AMCL or first-run SLAM/frontier exploration and owns navigation child nodes, including A*. AMCL and SLAM must not run together. Hidden standalone AMCL/Custom Navigation buttons do not mean those nodes or A* were removed.

Current paths: existing map ~/maps/sim_world.yaml; generated map prefix ~/maps/auto_map; workspace overlay ~/wahab_ros_work/install/setup.bash; generated app scripts ~/ros2_launcher/*.sh. See PROJECT_DOCUMENTATION.md and AMCL_AND_AUTOMATIC_MAPPING_PLAN.md for implementation and manual validation status.

## 1. Shared settings (everyone)

| Setting | Value |
|---|---|
| ROS distro | **Jazzy** (Ubuntu **24.04** in WSL2, Gazebo **Harmonic**) |
| `ROS_DOMAIN_ID` | **30** |
| Robot | TurtleBot3 **waffle** (`TURTLEBOT3_MODEL=waffle`; burger has no camera) |
| Sim time | `use_sim_time:=True` on every node |
| Frames | `map` (global), `odom`, `base_link` |
| Units | SI: metres, seconds, radians; orientation as a quaternion |
| Integration workspace | `~/wahab_ros_work` (your package goes in `~/wahab_ros_work/src/<your_package>`) |
| App ↔ ROS | rosbridge on `ws://localhost:9090` (the app starts it) |

> This project uses geometry_msgs/msg/Twist for /cmd_vel according to its TurtleBot3 bridge configuration. Check the active interface contract before applying examples copied from the PDFs.

> ⚠ The project's app document names the paths `/plan` and `/smooth_path`; the SIL guide names them `/planned_path` and `/smoothed_path`. **Use `/planned_path` and `/smoothed_path`** (this contract).

### 1.1 One-time setup on your own PC (everyone)
1. Ubuntu 24.04 in WSL2 with ROS 2 Jazzy desktop and the TurtleBot3 packages (as in the Phase 1 README).
2. Add to the end of `~/.bashrc` (so your terminals match the app):
   ```bash
   source /opt/ros/jazzy/setup.bash
   export ROS_DOMAIN_ID=30
   export TURTLEBOT3_MODEL=waffle
   [ -f ~/wahab_ros_work/install/setup.bash ] && source ~/wahab_ros_work/install/setup.bash
   ```
3. Create the workspace if it doesn't exist: `mkdir -p ~/wahab_ros_work/src`.
4. Get the app repo (for the mock publisher and this file): `git clone <repo-url>` anywhere, e.g. `~/surveillance_app`.
5. Build after every change: `cd ~/wahab_ros_work && colcon build --symlink-install && source install/setup.bash`.

---

## 2. How the app starts and stops your node (read this, it avoids most integration bugs)

The app's **Launcher** tab writes a script per process into `~/ros2_launcher/` and runs it **without a terminal**:

```bash
source /opt/ros/jazzy/setup.bash
source ~/wahab_ros_work/install/setup.bash      # your package must be built here
export TURTLEBOT3_MODEL=waffle ROS_DOMAIN_ID=30
export YOLO_NO_INTERACTIVE=1 PYTHONUNBUFFERED=1 RCUTILS_COLORIZED_OUTPUT=0
# preflight: "ros2 pkg prefix <your_package>" must succeed, else the card says "not found"
exec <your command>                              # see your section
```

What this means for you:
- **No keyboard input.** stdin is a pipe, not a terminal. Any `input()` blocks forever. Load saved files (calibration, parameters) automatically.
- **Your output is the app's console.** Print/log useful lines (`self.get_logger().info(...)`); `[WARN]`/`[ERROR]` are coloured and counted in the app.
- **Stopping = Ctrl+C.** The app sends **SIGINT** to your whole process group, waits **6 s**, then SIGKILL. Shut down cleanly on SIGINT (the default `rclpy.spin` + `try/except KeyboardInterrupt` is fine). If your controller is moving the robot, publish a zero `/cmd_vel` when shutting down.
- **Leftover cleanup** uses these name patterns. Keep your executable/node names matching them, or tell the app owner:

| Launcher card | Command the app runs | Process names it cleans up |
|---|---|---|
| YOLO Perception | `ros2 run vision_perception yolo_node` | `yolo_node` |
| AMCL Localization | `ros2 launch nav2_bringup localization_launch.py map:="$HOME/maps/sim_world.yaml" use_sim_time:=True` | `localization_launch`, `nav2_amcl/amcl`, `nav2_map_server/map_server`, `lifecycle_manager_localization` |
| Custom Navigation | `ros2 launch custom_navigation custom_nav.launch.py` | `custom_nav.launch`, `planner_node`, `smoother_node`, `tb3_mpc_controller` |
| Gazebo Simulation | `ros2 launch surveillance_sim turtlebot3_sim_world.launch.py` (app default) | `gz sim`, `parameter_bridge`, `robot_state_publisher`, `turtlebot3_gazebo`, `surveillance_sim` |

The map path and the Gazebo launch file are **settings in the app** (⚙), so they can change without code changes. Everything else above is fixed.

---

## 3. Who publishes what (summary)

| Topic | Type | Publisher | Shown in the app |
|---|---|---|---|
| `/surveillance_camera/image_raw` | `sensor_msgs/msg/Image` | Gazebo world (Phase 2) | via the compressor |
| `/surveillance_camera/image_raw/compressed` | `sensor_msgs/msg/CompressedImage` | `image_transport republish` (the app starts it) | Camera tab |
| `/person_activity` | `std_msgs/msg/String` | **YOLO** | YOLO + Activity tabs, alerts, database |
| `/yolo/annotated/compressed` | `sensor_msgs/msg/CompressedImage` | **YOLO** | YOLO tab |
| `/yolo/corner/annotated/compressed` | `sensor_msgs/msg/CompressedImage` | **YOLO** | YOLO tab, Corner camera selection |
| `/goal_pose` | `geometry_msgs/msg/PoseStamped` | **YOLO** *and* the app (map click, AI Commander) | Map tab (goal), YOLO tab (current target), alert |
| `/map` | `nav_msgs/msg/OccupancyGrid` | **Localization** (map_server) | Map tab |
| `/amcl_pose` | `geometry_msgs/msg/PoseWithCovarianceStamped` | **Localization** (AMCL) | Map tab (robot) |
| `/initialpose` | `geometry_msgs/msg/PoseWithCovarianceStamped` | the app (Map → Set start pose) | consumed by AMCL |
| `/planned_path` | `nav_msgs/msg/Path` | **Path following** | Map tab (red) |
| `/smoothed_path` | `nav_msgs/msg/Path` | **Path following** | Map tab (green) |
| `/cmd_vel` | `geometry_msgs/msg/Twist` | **Path following** *and* the app (Drive tab) | — |
| `/nav_status` *(optional)* | `std_msgs/msg/String` | **Path following** | Map tab |
| `/odom`, `/scan`, `/camera/image_raw/compressed` | standard | Gazebo / TurtleBot3 | Drive + Status tabs; robot camera |

---

## 4. YOLO teammate: step by step

**You deliver:** package **`vision_perception`** with executable **`yolo_node`**, in `~/wahab_ros_work/src/vision_perception`.

| Topic | Dir | Type | Rules |
|---|---|---|---|
| `/surveillance_camera/image_raw` | sub | `sensor_msgs/msg/Image` | Overhead camera from the Gazebo world. |
| `/person_activity` | pub | `std_msgs/msg/String` | `data` is **exactly** `Walking`, `Running` or `Staying` (case-sensitive, no extra text). Publish **1–10 Hz while a person is visible**; publish **nothing** when nobody is visible. Several people → the most serious label (Staying > Running > Walking). |
| `/yolo/annotated/compressed` | pub | `sensor_msgs/msg/CompressedImage` | `format: "jpeg"`; the frame with boxes, label and grid coordinate drawn. **≤ 10 fps, ≤ 640×480, JPEG quality ~70** (bigger frames lag over the WebSocket). |
| `/yolo/corner/annotated/compressed` | pub | `sensor_msgs/msg/CompressedImage` | Annotated corner-camera feed, `format: "jpeg"`; shown by selecting **Corner** in the YOLO tab. |
| `/goal_pose` | pub | `geometry_msgs/msg/PoseStamped` | `header.frame_id: "map"`; the person's **foot position in map metres** (homography, SIL ch. 9); `z = 0`; quaternion `w = 1.0`. Publish **once** per event, when the same person has been **Staying ≥ 5 s**. **Cooldown ≥ 15 s** before the next goal. The point must be in **free space** on the map. |

**Steps**
1. **Create the package:**
   ```bash
   cd ~/wahab_ros_work/src
   ros2 pkg create --build-type ament_python vision_perception \
     --dependencies rclpy sensor_msgs std_msgs geometry_msgs cv_bridge
   ```
2. **Register the executable** in `setup.py`:
   ```python
   entry_points={'console_scripts': ['yolo_node = vision_perception.yolo_node:main']},
   ```
3. **Python environment.** The app activates `~/yolo_env` and puts its `site-packages` first on `PYTHONPATH`:
   ```bash
   python3 -m venv ~/yolo_env
   ~/yolo_env/bin/pip install ultralytics opencv-python "numpy<2"
   ```
   `numpy<2` matters: Jazzy's `cv_bridge` is built against NumPy 1.x and fails to import with NumPy 2.
4. **Write `vision_perception/yolo_node.py`** with a `main()`. The publishing parts:
   ```python
   import os, sys, cv2, rclpy
   from rclpy.node import Node
   from std_msgs.msg import String
   from sensor_msgs.msg import Image, CompressedImage
   from geometry_msgs.msg import PoseStamped
   from cv_bridge import CvBridge

   class YoloNode(Node):
       def __init__(self):
           super().__init__('yolo_node')
           self.activity_pub = self.create_publisher(String, '/person_activity', 10)
           self.image_pub = self.create_publisher(CompressedImage, '/yolo/annotated/compressed', 10)
           self.goal_pub = self.create_publisher(PoseStamped, '/goal_pose', 10)
           self.create_subscription(Image, '/surveillance_camera/image_raw', self.on_image, 10)
           self.bridge = CvBridge()

       def publish_activity(self, label):            # 'Walking' | 'Running' | 'Staying'
           self.activity_pub.publish(String(data=label))

       def publish_annotated(self, frame_bgr):       # resize to <= 640x480 first
           ok, jpg = cv2.imencode('.jpg', frame_bgr, [cv2.IMWRITE_JPEG_QUALITY, 70])
           if ok:
               msg = CompressedImage(format='jpeg', data=jpg.tobytes())
               msg.header.stamp = self.get_clock().now().to_msg()
               self.image_pub.publish(msg)

       def publish_goal(self, x, y):                 # map metres; once per event
           g = PoseStamped()
           g.header.frame_id = 'map'
           g.header.stamp = self.get_clock().now().to_msg()
           g.pose.position.x, g.pose.position.y = float(x), float(y)
           g.pose.orientation.w = 1.0
           self.goal_pub.publish(g)
   ```
   Throttle the annotated image to ≤ 10 fps (e.g. publish every 3rd frame of a 30 fps camera).
5. **No prompt when started from the app** (SIL §14.10):
   ```python
   if os.path.exists(CALIB_FILE) and (not sys.stdin.isatty()
                                      or os.environ.get('YOLO_NO_INTERACTIVE') == '1'):
       use_existing = True   # load saved calibration, never call input()
   ```
   Save the calibration file once by running the node in a normal terminal.
6. **Build:** `cd ~/wahab_ros_work && colcon build --symlink-install --packages-select vision_perception && source install/setup.bash`.
7. **Check from a terminal** (Gazebo with the Phase 2 world running): `ros2 run vision_perception yolo_node`, then the commands in [§10](#10-check-your-node-from-a-terminal).
8. **Check in the app:**
   - Launcher → **YOLO Perception** → Start. Its console shows your log lines; no red errors.
   - **YOLO** tab: your annotated video; the badge shows the label; "DETECTED: STAYING" with a bar filling to 5 s; **Current target** shows your goal.
   - **Activity** tab: episodes appear; a Staying ≥ 5 s episode gets the ⚠ alert icon.
   - **Status** tab: `/person_activity`, `/yolo/annotated/compressed` and `/goal_pose` are green and list **your node** as publisher (not MOCK); no type warnings.
   - An "Unexpected /person_activity value" banner means your strings don't match exactly.

---

## 5. Localization teammate: step by step

**Current setup:** `~/maps/sim_world.yaml` and `~/maps/sim_world.pgm` have been generated and the map renders in the app. AMCL uses Nav2's `localization_launch.py`; the latest shared screenshot showed `/odom` as the pose source, so confirm AMCL is running and initialize its pose before testing autonomous navigation. No custom package is needed for localization.

| Topic | Dir | Type | Rules |
|---|---|---|---|
| `/map` | pub | `nav_msgs/msg/OccupancyGrid` | `frame_id: "map"`, **transient-local** QoS (map_server default). Values −1 unknown, 0 free, 100 occupied. Origin **without rotation** (yaw 0, the default). |
| `/amcl_pose` | pub | `geometry_msgs/msg/PoseWithCovarianceStamped` | `frame_id: "map"`. |
| `/initialpose` | sub | `geometry_msgs/msg/PoseWithCovarianceStamped` | The app sends it from **Map → Set start pose** (RViz isn't needed). |
| TF | pub | `map → odom` | Standard AMCL. |

**Steps**
1. **Install Nav2** if needed: `sudo apt install ros-jazzy-navigation2 ros-jazzy-nav2-bringup`.
2. **Make the map** of the Phase 2 world with Cartographer (SIL ch. 6), drive around until it's complete, then save it:
   ```bash
   mkdir -p ~/maps
   ros2 run nav2_map_server map_saver_cli -f ~/maps/sim_world
   ```
   This writes `sim_world.yaml` and `sim_world.pgm`. Check that `image: sim_world.pgm` in the yaml is a relative path (or a correct absolute one).
3. **Check from a terminal:**
   ```bash
   ros2 launch nav2_bringup localization_launch.py map:=$HOME/maps/sim_world.yaml use_sim_time:=True
   ros2 topic echo /map --once --field info     # resolution, width, height, origin
   ros2 topic echo /amcl_pose --once            # after an initial pose is set
   ```
4. **Check in the app:**
   - Launcher → **Gazebo Simulation**, then **AMCL Localization** → Start (it fails with "file … not found" if the map path is wrong; the path is in ⚙ Settings → Map YAML).
   - **Map** tab: the map appears (white free, black walls, grey unknown).
   - Choose **Set start pose**, drag from the robot's position in the robot's direction. The robot marker appears; the side panel says the pose source is **AMCL**.
   - Drive a little in the **Drive** tab and check the marker follows the robot in Gazebo.
   - **Status** tab: `/map` (latched) and `/amcl_pose` green, publisher is AMCL / map_server, not MOCK.
5. **Hand over:** copy `sim_world.yaml` + `sim_world.pgm` to `~/maps/` on the integration PC.

---

## 6. Path-following teammate: step by step

**You deliver:** package **`custom_navigation`** with launch file **`custom_nav.launch.py`** starting your nodes (recommended names: `planner_node`, `smoother_node`, `tb3_mpc_controller`).

| Topic | Dir | Type | Rules |
|---|---|---|---|
| `/goal_pose` | sub | `geometry_msgs/msg/PoseStamped` | From YOLO **or** the app (map click / AI Commander). Ignore goals whose `frame_id` isn't `map`. **A new goal replaces the current one.** |
| `/amcl_pose` | sub | `geometry_msgs/msg/PoseWithCovarianceStamped` | Robot pose in `map`. |
| `/map` | sub | `nav_msgs/msg/OccupancyGrid` | For A* (subscribe with transient-local QoS or you never get it). |
| `/planned_path` | pub | `nav_msgs/msg/Path` | `frame_id: "map"`; the raw A* waypoints; publish when a plan is made. Transient-local recommended. |
| `/smoothed_path` | pub | `nav_msgs/msg/Path` | `frame_id: "map"`; the spline the controller follows (~200 points). Transient-local recommended. |
| `/cmd_vel` | pub | **`geometry_msgs/msg/Twist`** | `header.frame_id: "base_link"`. Limits **\|v\| ≤ 1.0 m/s, \|ω\| ≤ 2.0 rad/s** (real waffle 0.26 / 1.82). Stop about **0.5 m** from the person. |
| `/nav_status` *(optional)* | pub | `std_msgs/msg/String` | One of `idle`, `planning`, `following`, `reached`, `failed`. Shown on the Map tab. |

**Steps**
1. **Create the package** (Python example):
   ```bash
   cd ~/wahab_ros_work/src
   ros2 pkg create --build-type ament_python custom_navigation \
     --dependencies rclpy nav_msgs geometry_msgs std_msgs
   mkdir -p custom_navigation/launch
   ```
2. **Install the launch file** — add to `data_files` in `setup.py`:
   ```python
   ('share/' + package_name + '/launch', ['launch/custom_nav.launch.py']),
   ```
   and register your executables in `entry_points` (`planner_node = custom_navigation.planner_node:main`, …).
3. **`launch/custom_nav.launch.py`:**
   ```python
   from launch import LaunchDescription
   from launch_ros.actions import Node

   def generate_launch_description():
       p = {'use_sim_time': True}
       return LaunchDescription([
           Node(package='custom_navigation', executable='planner_node', parameters=[p]),
           Node(package='custom_navigation', executable='smoother_node', parameters=[p]),
           Node(package='custom_navigation', executable='tb3_mpc_controller', parameters=[p]),
       ])
   ```
4. **Velocity commands are `Twist` on Jazzy:**
   ```python
   from geometry_msgs.msg import Twist
   self.cmd_pub = self.create_publisher(Twist, '/cmd_vel', 10)

   def send(self, v, w):
       msg = Twist()
       msg.header.stamp = self.get_clock().now().to_msg()
       msg.header.frame_id = 'base_link'
       msg.twist.linear.x = max(-1.0, min(1.0, v))
       msg.twist.angular.z = max(-2.0, min(2.0, w))
       self.cmd_pub.publish(msg)
   ```
5. **Behaviour rules (important for the app's Drive tab):**
   - When the goal is **reached or cancelled**, publish **one zero command**, then **stop publishing `/cmd_vel`** while idle. A controller that keeps sending zeros blocks manual driving.
   - Gazebo's TurtleBot keeps its **last** velocity if commands stop, so that final zero matters. Also send it on shutdown (SIGINT).
   - Paths must not cross walls (inflate obstacles by the robot radius, ~0.22 m).
6. **Build:** `cd ~/wahab_ros_work && colcon build --symlink-install --packages-select custom_navigation && source install/setup.bash`.
7. **Check in the app** (Gazebo + AMCL running, start pose set):
   - Launcher → **Custom Navigation** → Start.
   - **Map** tab → **Send goal**, click a free spot: the **red** raw path and **green** smoothed path appear, the robot follows, `/nav_status` shows on the panel.
   - Clicking a new goal while driving must replan.
   - After arrival the robot stops and the **Drive** tab can move it again.
   - **Status** tab: paths green, publisher is your node, `/cmd_vel` type `Twist`.

---

## 7. Gazebo world and Waffle launch

The integration setup already has the combined launch **`surveillance_sim/turtlebot3_sim_world.launch.py`** in the separate `Tracker-Bot` checkout. It includes `surveillance_world.launch.py`, adds the `turtlebot3_gazebo` model directory to `GZ_SIM_RESOURCE_PATH`, includes `spawn_turtlebot3.launch.py` (robot topics and camera bridge), and includes `robot_state_publisher.launch.py` with simulation time. Defaults: `headless=false`, `x_pose=6.2`, `y_pose=6.0`, `bridge_clock=true`.

Build the package after changing this launch file (run from WSL using a `.sh` script):

```bash
source /opt/ros/jazzy/setup.bash
source ~/wahab_ros_work/install/setup.bash
export TURTLEBOT3_MODEL=waffle
cd ~/wahab_ros_work
colcon build --symlink-install --packages-select surveillance_sim
```

The app's Gazebo default is `surveillance_sim turtlebot3_sim_world.launch.py`. If the installed package says the launch file is missing, rebuild `surveillance_sim`. **Do not commit changes to `D:\Yolo_detection\Tracker-Bot` from the `surveillance_app` repository.**

---

## 8. What the app sends (so your nodes expect it)

| Topic | When | Content |
|---|---|---|
| `/goal_pose` | The user clicks the map (Send goal mode) or says/types "go to x, y" to the AI Commander | `PoseStamped`, frame `map`, `z = 0`, `w = 1` (or a heading if the user dragged). Only in free space. |
| `/initialpose` | The user sets the start pose on the map | `PoseWithCovarianceStamped`, frame `map` (RViz's covariance) |
| `/cmd_vel` | **Only while** the user holds a drive key/button; **one zero on release**; also "stop the robot" from the AI Commander | `Twist`, frame `base_link` |

---

## 9. Testing next to the mock publisher

`ros_tools/mock_ros.py` (in the app repo) publishes **every app-facing topic** with the exact types and values above: it's the reference implementation of this contract. Read it when in doubt.

- Run it alone: `python3 ~/surveillance_app/ros_tools/mock_ros.py` (or Launcher → **Mock Data**).
- Only some parts: `python3 mock_ros.py --only yolo,nav`.
- **It steps aside automatically:** each group pauses while another node publishes its key topic, so you can run it next to your node and it fills in only what's missing:

| Mock group | Fakes | Pauses when someone else publishes |
|---|---|---|
| `yolo` | `/person_activity`, `/yolo/annotated/compressed`, `/goal_pose` (a 30 s person cycle) | `/person_activity` |
| `camera` | `/surveillance_camera/image_raw/compressed` | that topic |
| `loc` | `/map`, `/amcl_pose` (accepts `/initialpose`) | `/amcl_pose` |
| `nav` | `/planned_path`, `/smoothed_path`, `/nav_status` (plans to `/goal_pose`) | `/planned_path` |

- It **never** publishes `/cmd_vel` or `/odom`.
- The app's **Status** tab marks every topic the mock publishes as **MOCK**, so you can see at a glance which parts are real.

---

## 10. Check your node from a terminal

```bash
ros2 topic info /person_activity -v       # type + publishers
ros2 topic echo /person_activity --once   # exact string: Walking | Running | Staying
ros2 topic hz /yolo/annotated/compressed  # <= 10 Hz
ros2 topic echo /goal_pose --once         # frame_id must be "map"
ros2 topic echo /map --once --field info  # map metadata
ros2 topic echo /amcl_pose --once         # frame_id "map"
ros2 topic echo /planned_path --once --field header
ros2 topic info /cmd_vel -v               # must say geometry_msgs/msg/Twist
```

---

## 11. Integration day (Step 11)

On the integration PC (the app owner's), with every package built in `~/wahab_ros_work` and the map in `~/maps/`:

1. `cd ~/wahab_ros_work && colcon build --symlink-install`.
2. Run the app (`flutter run -d windows`), ⚙ Settings: Gazebo launch file = `turtlebot3_sim_world.launch.py`, Map YAML = `~/maps/sim_world.yaml`.
3. Launcher → **Start All** (ROS Bridge → Gazebo (15 s) → Camera Compress → AMCL → Custom Navigation → YOLO → Analytics API → AI Commander). **Don't** start Mock Data.
4. **Map** tab → **Set start pose** where the robot is in Gazebo.
5. **Status** tab: every contract topic green, **no MOCK** publishers, no type warnings.
6. **Scenario 1 (assignment):** an actor stays > 5 s → label Walking → Staying, the danger banner after ~5 s (never for Running), the goal near the person on the map and in **YOLO → Current target**, the robot drives there and stops ~0.5 m away; the episode is in the Activity tab and in **Database → Activity Records** with the ⚠ alert flag.
7. **Scenario 2:** click a goal on the map → red A* path and green spline without crossing walls → the robot follows → the map pose matches Gazebo.
8. Take the screenshots for the report (launcher + console, camera with FPS, YOLO with badge + target, map with paths, activity log, status, database dashboard + records, AI Commander).

---

## 12. Checklist per person (tick before integration day)

**Everyone**
- [ ] Package / executable / launch names exactly as in your section (or the app owner was told).
- [ ] Builds in `~/wahab_ros_work` with `colcon build --symlink-install`.
- [ ] `ROS_DOMAIN_ID=30`, `use_sim_time:=True`.
- [ ] Starts without any keyboard prompt; Ctrl+C stops it cleanly within 6 s.
- [ ] Started from the app's Launcher: console shows your logs, no red errors.
- [ ] Status tab: your topics green, publisher = your node (not MOCK), no type warning.

**YOLO:** [ ] exact label strings · [ ] nothing published when nobody is visible · [ ] JPEG ≤ 640×480, ≤ 10 fps · [ ] goal once per ≥ 5 s Staying, frame `map`, 15 s cooldown, in free space · [ ] calibration loads without a prompt · [ ] `numpy<2` in `~/yolo_env`.

**Localization:** [ ] `~/maps/sim_world.yaml/.pgm` on the integration PC · [ ] map appears in the Map tab · [ ] Set start pose → robot marker matches Gazebo.

**Path following:** [ ] red + green paths appear on map click · [ ] new goal replaces old · [ ] stops ~0.5 m from the goal · [ ] one zero `/cmd_vel` then silence when idle · [ ] `Twist`, limits respected.

**Gazebo world:** [ ] `/surveillance_camera/image_raw` ~30 Hz · [ ] actors walk / run / stay ≥ 5 s · [ ] Camera tab shows the overhead view.

---

## 13. Changing this contract
Tell the app owner, agree on the change, bump the version at the top, and note it here.

| Version | Change |
|---|---|
| 1.0 | First contract: topics, types, values, frames. |
| 2.0 | Step-by-step guides per teammate, launcher environment and stop behaviour, code snippets, mock yield table, integration-day procedure. No topic/type/value changes. |
| 2.1 | Recorded integration Steps 1–6 and current AMCL/path-planning status; documented the already-built combined world + Waffle launch and corner annotated YOLO feed. No topic/type/value changes. |
