"""Launch the WebXR Meta Quest 2 teleoperation add-on (Milestone 1: Video)."""

from launch import LaunchDescription
from launch.actions import DeclareLaunchArgument
from launch.conditions import IfCondition
from launch.substitutions import LaunchConfiguration
from launch_ros.actions import Node


def generate_launch_description():
    web_port = LaunchConfiguration("web_port")
    rosbridge = LaunchConfiguration("rosbridge")
    use_sim_time = LaunchConfiguration("use_sim_time")

    vr_web_server = Node(
        package="vr_teleop",
        executable="vr_web_server",
        name="vr_web_server",
        output="screen",
        parameters=[
            {
                "host": "0.0.0.0",
                "port": web_port,
                "use_sim_time": use_sim_time,
            }
        ],
    )

    rosbridge_node = Node(
        package="rosbridge_server",
        executable="rosbridge_websocket",
        name="vr_rosbridge_websocket",
        output="screen",
        parameters=[{"port": 9090, "use_sim_time": use_sim_time}],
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
            vr_web_server,
            rosbridge_node,
        ]
    )
