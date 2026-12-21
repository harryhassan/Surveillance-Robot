# Connect a Tracker-Bot clone to a WSL ROS workspace

Use this guide to connect the `Tracker-Bot` repository to the ROS workspace used by `surveillance_app`. The repository clone and the WSL workspace can be in different locations on each computer.

**The dashboard's workspace setting does not link or build the source code.** First create source links and build the workspace in WSL. Then enter that same WSL workspace path in the dashboard settings.

## What you need

- Tracker-Bot cloned on a Windows drive that WSL can access.
- ROS 2 Jazzy and the project's ROS/Gazebo dependencies installed in WSL Ubuntu 24.04.
- The Linux username shown by `whoami` in the WSL terminal.

## 1. Set your paths in WSL

Open the WSL terminal and locate your Windows clone. Windows drives are mounted under `/mnt`: for example, `C:\robot\Tracker-Bot` is `/mnt/c/robot/Tracker-Bot`, and `D:\projects\Tracker-Bot` is `/mnt/d/projects/Tracker-Bot`.

Edit the first value below to the WSL path of your own clone. Choose any workspace directory in your WSL Linux filesystem; the example is `~/ros_ws`. Use the exact same workspace path in dashboard Settings later.

```bash
TRACKER_BOT_REPO="/mnt/<drive>/<folders>/Tracker-Bot"
ROS_WORKSPACE="$HOME/<your_workspace_name>"
```

For example, if the clone is at `D:\projects\Tracker-Bot` and the chosen workspace is `~/hamza_ros_ws`:

```bash
TRACKER_BOT_REPO="/mnt/d/projects/Tracker-Bot"
ROS_WORKSPACE="$HOME/hamza_ros_ws"
```

These are shell variables. Set them again in each new terminal where you run the commands, or replace `$TRACKER_BOT_REPO` and `$ROS_WORKSPACE` below with your actual paths.

Verify the repo path and package folders:

```bash
ls "$TRACKER_BOT_REPO/src"
```

It should list `custom_navigation`, `surveillance_sim`, and `vision_perception`. If it does not, correct `TRACKER_BOT_REPO` before continuing.

## 2. Link the Tracker-Bot packages into your workspace

Create the workspace's source folder and link the packages:

```bash
mkdir -p "$ROS_WORKSPACE/src"
ln -s "$TRACKER_BOT_REPO/src/custom_navigation" "$ROS_WORKSPACE/src/custom_navigation"
ln -s "$TRACKER_BOT_REPO/src/surveillance_sim" "$ROS_WORKSPACE/src/surveillance_sim"
ln -s "$TRACKER_BOT_REPO/src/vision_perception" "$ROS_WORKSPACE/src/vision_perception"
```

If a `ln` command says the destination already exists, inspect it before retrying. Do not create duplicate package copies in the same workspace. Check the links with:

```bash
readlink -f "$ROS_WORKSPACE/src/custom_navigation"
readlink -f "$ROS_WORKSPACE/src/surveillance_sim"
readlink -f "$ROS_WORKSPACE/src/vision_perception"
```

Each resolved path should point into the chosen Tracker-Bot clone.

## 3. Copy the example map

The dashboard's default map path is `~/maps/sim_world.yaml`. Copy both the map YAML and its image from Tracker-Bot:

```bash
mkdir -p "$HOME/maps"
cp "$TRACKER_BOT_REPO/maps/sim_world.yaml" \
   "$TRACKER_BOT_REPO/maps/sim_world.pgm" \
   "$HOME/maps/"
```

If you use a different map, keep its YAML and referenced image together and enter that YAML's WSL path in dashboard Settings.

## 4. Install dependencies and build

In the same WSL terminal:

```bash
source /opt/ros/jazzy/setup.bash
export ROS_DOMAIN_ID=30
export TURTLEBOT3_MODEL=waffle
cd "$ROS_WORKSPACE"
rosdep install --from-paths src --ignore-src -r -y
colcon build --symlink-install
source install/setup.bash
```

If `rosdep` has not been initialized in this WSL distro, run `sudo rosdep init` once and then `rosdep update`; rerun the dependency and build commands afterward.

Verify the overlay can find all three packages:

```bash
ros2 pkg prefix custom_navigation
ros2 pkg prefix surveillance_sim
ros2 pkg prefix vision_perception
```

Each result should be under the `install` directory inside your chosen `$ROS_WORKSPACE`.

## 5. Configure surveillance_app

Open **Settings** in `surveillance_app` and set:

- **WSL distro:** your installed distro name (commonly `Ubuntu-24.04`).
- **Linux user:** the output of `whoami` in WSL.
- **ROS workspace:** the full WSL path selected above, such as `/home/<linux-user>/hamza_ros_ws`. `$HOME` or `~` may be used only if the setting accepts those forms; use the full path if unsure.
- **Map YAML:** the map's WSL path, for example `/home/<linux-user>/maps/sim_world.yaml`.
- **ROS domain ID:** `30`, matching the other ROS machines/processes.
- **rosbridge URL:** `ws://localhost:9090` if rosbridge runs in the same WSL environment.

The workspace path in Settings must be the workspace root containing `install/setup.bash`, not the Tracker-Bot clone path and not its `src` folder. After saving, restart the dashboard's ROS processes so they source the newly configured workspace. Use the dashboard launcher for the integrated simulation; do not also launch separate AMCL or SLAM instances.

## Updating Tracker-Bot later

The symlinks reference the clone directly. After updating the Tracker-Bot checkout, rebuild the same workspace before restarting dashboard processes:

```bash
source /opt/ros/jazzy/setup.bash
export ROS_DOMAIN_ID=30
cd "$ROS_WORKSPACE"
colcon build --symlink-install
source install/setup.bash
```
