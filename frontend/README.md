# Surveillance Robot Dashboard

Windows Flutter dashboard for a ROS 2 Jazzy + Gazebo Harmonic TurtleBot3 Waffle simulation in WSL2.

- Dashboard: D:\surveillance_app
- ROS packages/simulation: D:\Yolo_detection\Tracker-Bot
- WSL runtime: Ubuntu-24.04, workspace ~/wahab_ros_work, ROS_DOMAIN_ID=30

The dashboard starts rosbridge, Gazebo, and custom_navigation auto_map_manager. The manager selects saved-map AMCL or first-run SLAM with frontier exploration, saves a map, then hands over to AMCL. custom_navigation supplies A*, spline smoothing, and robot control. AMCL and SLAM must not run together.

Start with [PROJECT_DOCUMENTATION.md](PROJECT_DOCUMENTATION.md). See [INTERFACES.md](INTERFACES.md) for ROS interfaces and [AMCL_AND_AUTOMATIC_MAPPING_PLAN.md](AMCL_AND_AUTOMATIC_MAPPING_PLAN.md) for mode behavior and manual checks. Full end-to-end validation remains a manual task.

Defaults: existing map ~/maps/sim_world.yaml; output prefix ~/maps/auto_map. Workspace and map settings can be changed in dashboard Settings.

Direct Pi DHT11 streaming over WebSocket is documented in [docs/PI_DHT11_METHOD_A.md](docs/PI_DHT11_METHOD_A.md). ROS2 Control → Settings can find a Pi on active private IPv4 subnets or accept a manually entered endpoint.
