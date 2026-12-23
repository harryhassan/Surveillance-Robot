"""Launch the WebXR Meta Quest 2 teleoperation add-on (Milestone 2: Video + Drive)."""

from launch import LaunchDescription
from launch.actions import DeclareLaunchArgument
from launch.conditions import IfCondition
from launch.substitutions import LaunchConfiguration
from launch_ros.actions import Node
from launch_ros.parameter_descriptions import ParameterValue


def generate_launch_description():
    web_port = LaunchConfiguration("web_port")
    rosbridge = LaunchConfiguration("rosbridge")
    use_sim_time = LaunchConfiguration("use_sim_time")
    watchdog_timeout = LaunchConfiguration("watchdog_timeout")
    max_linear = LaunchConfiguration("max_linear")
    max_angular = LaunchConfiguration("max_angular")

    vr_web_server = Node(
        package="vr_teleop",
        executable="vr_web_server",
        name="vr_web_server",
        output="screen",
        parameters=[
            {
                "host": "0.0.0.0",
                "port": ParameterValue(web_port, value_type=int),
                "use_sim_time": ParameterValue(use_sim_time, value_type=bool),
            }
        ],
    )

    vr_cmd_watchdog = Node(
        package="vr_teleop",
        executable="vr_cmd_watchdog",
        name="vr_cmd_watchdog",
        output="screen",
        parameters=[
            {
                "input_topic": "/vr/cmd_vel",
                "output_topic": "/cmd_vel",
                "timeout_sec": ParameterValue(watchdog_timeout, value_type=float),
                "max_linear": ParameterValue(max_linear, value_type=float),
                "max_angular": ParameterValue(max_angular, value_type=float),
                "use_sim_time": ParameterValue(use_sim_time, value_type=bool),
            }
        ],
    )

    rosbridge_node = Node(
        package="rosbridge_server",
        executable="rosbridge_websocket",
        name="vr_rosbridge_websocket",
        output="screen",
        parameters=[{"port": 9090, "use_sim_time": ParameterValue(use_sim_time, value_type=bool)}],
        condition=IfCondition(rosbridge),
    )

    return LaunchDescription(
        [
            DeclareLaunchArgument(
                "web_port",
                default_value="8088",
                description="HTTP port serving the WebXR Quest client.",
            ),
            DeclareLaunchArgument(
                "rosbridge",
                default_value="false",
                description="Start rosbridge_websocket on port 9090 (leave false if already running).",
            ),
            DeclareLaunchArgument(
                "use_sim_time",
                default_value="true",
                description="Use Gazebo simulation time.",
            ),
            DeclareLaunchArgument(
                "watchdog_timeout",
                default_value="0.5",
                description="Seconds without /vr/cmd_vel before publishing zero Twist.",
            ),
            DeclareLaunchArgument(
                "max_linear",
                default_value="0.26",
                description="TurtleBot3 Waffle max linear speed (m/s).",
            ),
            DeclareLaunchArgument(
                "max_angular",
                default_value="1.82",
                description="TurtleBot3 Waffle max angular speed (rad/s).",
            ),
            vr_web_server,
            vr_cmd_watchdog,
            rosbridge_node,
        ]
    )
