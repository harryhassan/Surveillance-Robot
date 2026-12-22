"""Launch the 3-stage custom navigation stack (planner -> smoother -> controller)."""

import os
from ament_index_python.packages import get_package_share_directory
from launch import LaunchDescription
from launch.actions import DeclareLaunchArgument
from launch.conditions import IfCondition, UnlessCondition
from launch.substitutions import LaunchConfiguration
from launch_ros.actions import Node
from launch_ros.parameter_descriptions import ParameterValue


def generate_launch_description():
    pkg_share = get_package_share_directory("custom_navigation")
    default_params = os.path.join(pkg_share, "config", "nav_params.yaml")

    use_sim_time = LaunchConfiguration("use_sim_time")
    controller_mode = LaunchConfiguration("controller_mode")
    use_scan_shield = LaunchConfiguration("use_scan_shield")
    nav_mode = LaunchConfiguration("nav_mode")
    map_yaml = LaunchConfiguration("map_yaml")
    auto_initial_pose = LaunchConfiguration("auto_initial_pose")
    initial_x = LaunchConfiguration("initial_x")
    initial_y = LaunchConfiguration("initial_y")
    initial_yaw = LaunchConfiguration("initial_yaw")
    explore = LaunchConfiguration("explore")
    output_map_prefix = LaunchConfiguration("output_map_prefix")
    approach_standoff_m = LaunchConfiguration("approach_standoff_m")
    pil = LaunchConfiguration("pil")
    pil_transport = LaunchConfiguration("pil_transport")
    pil_ws_url = LaunchConfiguration("pil_ws_url")
    uart_port = LaunchConfiguration("uart_port")
    uart_baud = LaunchConfiguration("uart_baud")
    pil_output_dir = LaunchConfiguration("pil_output_dir")
    v_max = LaunchConfiguration("v_max")
    w_max = LaunchConfiguration("w_max")
    goal_tolerance = LaunchConfiguration("goal_tolerance")
    slow_down_dist = LaunchConfiguration("slow_down_dist")
    rotate_in_place_thresh = LaunchConfiguration("rotate_in_place_thresh")

    return LaunchDescription([
        DeclareLaunchArgument("use_sim_time", default_value="true"),
        DeclareLaunchArgument("controller_mode", default_value="hybrid"),
        DeclareLaunchArgument("use_scan_shield", default_value="true"),
        DeclareLaunchArgument("nav_mode", default_value="localize"),
        DeclareLaunchArgument("map_yaml", default_value=""),
        DeclareLaunchArgument("auto_initial_pose", default_value="true"),
        DeclareLaunchArgument("initial_x", default_value="6.5"),
        DeclareLaunchArgument("initial_y", default_value="6.2"),
        DeclareLaunchArgument("initial_yaw", default_value="-2.356"),
        DeclareLaunchArgument("explore", default_value="false"),
        DeclareLaunchArgument("output_map_prefix", default_value="~/maps/auto_map"),
        DeclareLaunchArgument("approach_standoff_m", default_value="0.65"),
        DeclareLaunchArgument("pil", default_value="false"),
        DeclareLaunchArgument("pil_transport", default_value="ws"),
        DeclareLaunchArgument("pil_ws_url", default_value=""),
        DeclareLaunchArgument("uart_port", default_value="/dev/ttyUSB0"),
        DeclareLaunchArgument("uart_baud", default_value="115200"),
        DeclareLaunchArgument("pil_output_dir", default_value="~/pil_output"),
        DeclareLaunchArgument("v_max", default_value="0.65"),
        DeclareLaunchArgument("w_max", default_value="2.0"),
        DeclareLaunchArgument("goal_tolerance", default_value="0.16"),
        DeclareLaunchArgument("slow_down_dist", default_value="0.40"),
        DeclareLaunchArgument("rotate_in_place_thresh", default_value="0.85"),
        Node(
            package="custom_navigation",
            executable="bringup_gate_node",
            name="bringup_gate_node",
            output="screen",
            parameters=[{
                "use_sim_time": use_sim_time,
                "nav_mode": nav_mode,
                "map_yaml": map_yaml,
                "auto_initial_pose": auto_initial_pose,
                "initial_x": initial_x,
                "initial_y": initial_y,
                "initial_yaw": initial_yaw,
            }],
        ),
        Node(
            package="custom_navigation",
            executable="planner_node",
            name="planner_node",
            output="screen",
            parameters=[
                default_params,
                {
                    "use_sim_time": ParameterValue(use_sim_time, value_type=bool),
                    "approach_standoff_m": ParameterValue(approach_standoff_m, value_type=float),
                    "pil_enabled": ParameterValue(pil, value_type=bool),
                    "pil_transport": pil_transport,
                    "pil_ws_url": pil_ws_url,
                    "uart_port": uart_port,
                    "uart_baud": ParameterValue(uart_baud, value_type=int),
                    "pil_output_dir": pil_output_dir,
                },
            ],
        ),
        Node(
            package="custom_navigation",
            executable="frontier_explorer_node",
            name="frontier_explorer_node",
            output="screen",
            condition=IfCondition(explore),
            parameters=[{
                "use_sim_time": use_sim_time,
                "output_map_prefix": output_map_prefix,
            }],
        ),
        Node(
            package="custom_navigation",
            executable="smoother_node",
            name="smoother_node",
            output="screen",
            condition=UnlessCondition(pil),
            parameters=[default_params, {"use_sim_time": use_sim_time}],
        ),
        Node(
            package="custom_navigation",
            executable="tb3_mpc_controller",
            name="tb3_mpc_controller",
            output="screen",
            parameters=[
                default_params,
                {
                    "use_sim_time": use_sim_time,
                    "controller_mode": controller_mode,
                    "use_scan_shield": use_scan_shield,
                    "v_max": ParameterValue(v_max, value_type=float),
                    "w_max": ParameterValue(w_max, value_type=float),
                    "goal_tolerance": ParameterValue(goal_tolerance, value_type=float),
                    "slow_down_dist": ParameterValue(slow_down_dist, value_type=float),
                    "rotate_in_place_thresh": ParameterValue(rotate_in_place_thresh, value_type=float),
                },
            ],
        ),
    ])
