# AMCL, SLAM, and First-Run Automatic Mapping

**Status updated 2026-12-08.** AMCL localizes against an existing map; SLAM builds a map while estimating pose. These are separate, mutually exclusive modes.

## Requirement fit

The project requires a saved occupancy map, AMCL pose, A* and smoothed paths, and map-frame goals. First-run SLAM plus frontier exploration extends that workflow: when no valid map exists, it creates and saves one; the manager then stops mapping before starting AMCL. The architecture aligns with the project goals. End-to-end operation still needs manual validation.

## Implemented behavior

| Concern | Behavior |
|---|---|
| Mode selection | custom_navigation auto_map_manager accepts auto, localize_existing, create_map. Auto localizes on a valid map; otherwise maps when auto_explore_first_run is true. |
| Saved map | Default ~/maps/sim_world.yaml and its referenced image; manager starts map_server + AMCL and navigation. |
| First-run mapping | slam_toolbox plus frontier_explorer_node make an evolving map and send frontier goals through custom navigation. |
| Saving | Default output prefix ~/maps/auto_map. YAML and image are validated; sim_world remains separate. |
| Handover | Manager stops motion and mapping before starting map_server + AMCL; state/readiness/errors are exposed. |
| Goal safety | App gates goals on /localization_ready and localized state; timestamps use /clock when available. |
| Navigation | custom_navigation provides 8-connected A*, LOS pruning, spline smoothing, and controller. Manager owns these child nodes; hidden standalone buttons do not mean A* was removed. |
| Settings | Mapping mode, map YAML, output prefix, first-run exploration. |

## Repositories and runtime paths

| Resource | Path |
|---|---|
| Dashboard | D:\surveillance_app |
| ROS source | D:\Yolo_detection\Tracker-Bot |
| WSL distro / account | Ubuntu-24.04 / hamza |
| Workspace | ~/wahab_ros_work |
| Overlay setup | ~/wahab_ros_work/install/setup.bash |
| Existing map | ~/maps/sim_world.yaml |
| Output prefix | ~/maps/auto_map |
| Generated scripts | ~/ros2_launcher/*.sh |
| Source links | ~/wahab_ros_work/src/{surveillance_sim,custom_navigation,vision_perception} → /mnt/d/Yolo_detection/Tracker-Bot/src/<package> |
| Bridge / domain | ws://localhost:9090 / ROS_DOMAIN_ID=30 |

The workspace has not been renamed. If renaming it, update the dashboard workspace setting and rebuild/source the overlay at the new location.

## Manual acceptance checklist

1. With the existing map, start the app-managed stack. Confirm map_server and AMCL run; SLAM/frontier do not.
2. In a disposable setup with no valid map and exploration enabled, confirm SLAM starts without AMCL/map_server.
3. Check /scan, /odom, TF, /clock, changing /map, frontier goals, and robot motion.
4. Save/validate YAML and image; confirm sim_world is not overwritten.
5. Confirm SLAM/navigation stop before AMCL starts and one map → odom publisher exists.
6. Confirm localized readiness, fresh /amcl_pose, map display, and goal gating.
7. Send a reachable goal; check /planned_path, /smoothed_path, /nav_status, /cmd_vel, movement, stopping, then manual Drive.
8. Check compressed camera frames and YOLO/activity when used.
9. Try invalid YAML/missing image; confirm visible failure and no false localized state.
10. Restart with a valid generated map and auto mode; confirm it localizes instead of remapping.

Do not call this fully verified until checks run on the target machine. An installed package or green process card is not proof of live topic messages.
