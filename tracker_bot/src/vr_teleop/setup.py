from glob import glob
import os
from setuptools import find_packages, setup

package_name = "vr_teleop"

web_files = [
    p for p in glob("web/*") if os.path.isfile(p)
]
vendor_files = [
    p for p in glob("web/vendor/*") if os.path.isfile(p)
]

setup(
    name=package_name,
    version="0.1.0",
    packages=find_packages(exclude=["test"]),
    data_files=[
        ("share/ament_index/resource_index/packages", ["resource/" + package_name]),
        ("share/" + package_name, ["package.xml"]),
        (os.path.join("share", package_name, "launch"), glob("launch/*.launch.py")),
        (os.path.join("share", package_name, "web"), web_files),
        (os.path.join("share", package_name, "web", "vendor"), vendor_files),
    ],
    install_requires=["setuptools"],
    zip_safe=True,
    maintainer="Surveillance Robot Team",
    maintainer_email="harry@example.com",
    description="WebXR Meta Quest 2 teleoperation add-on for TurtleBot3 Waffle.",
    license="Apache-2.0",
    tests_require=["pytest"],
    entry_points={
        "console_scripts": [
            "vr_web_server = vr_teleop.web_server:main",
            "vr_cmd_watchdog = vr_teleop.cmd_watchdog:main",
        ],
    },
)
