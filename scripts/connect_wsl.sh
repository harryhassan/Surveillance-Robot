#!/usr/bin/env bash
set -euo pipefail

# Connect the Tracker-Bot ROS 2 packages in this unified repo to a WSL ROS 2 Jazzy workspace,
# copy the example map, build with colcon --symlink-install, and verify package resolution.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
TRACKER_BOT_REPO="$REPO_ROOT/tracker_bot"
ROS_WORKSPACE="$HOME/surveillance_ros_ws"
INSTALL_DEPS=0
PACKAGES=("custom_navigation" "surveillance_sim" "vision_perception")

usage() {
  cat <<EOF
Usage: $(basename "$0") [--repo <tracker_bot_wsl_path>] [--workspace <ros_ws_path>] [--install-deps]

Options:
  --repo <path>       WSL path to tracker_bot directory (default: $TRACKER_BOT_REPO)
  --workspace <path>  WSL ROS 2 workspace root (default: $ROS_WORKSPACE)
  --install-deps      Run rosdep install --from-paths src --ignore-src -r -y before building
  -h, --help          Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo)
      [[ $# -ge 2 ]] || { echo "ERROR: --repo requires a path" >&2; exit 1; }
      TRACKER_BOT_REPO="$2"
      shift 2
      ;;
    --workspace)
      [[ $# -ge 2 ]] || { echo "ERROR: --workspace requires a path" >&2; exit 1; }
      ROS_WORKSPACE="$2"
      shift 2
      ;;
    --install-deps)
      INSTALL_DEPS=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "ERROR: Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

# Expand leading ~ or $HOME if passed literally from PowerShell.
ROS_WORKSPACE="${ROS_WORKSPACE/#\~/$HOME}"
ROS_WORKSPACE="${ROS_WORKSPACE/#\$HOME/$HOME}"

echo "==> Step 1: Verifying paths"
echo "    TRACKER_BOT_REPO = $TRACKER_BOT_REPO"
echo "    ROS_WORKSPACE    = $ROS_WORKSPACE"

if [[ ! -d "$TRACKER_BOT_REPO/src" ]]; then
  echo "ERROR: $TRACKER_BOT_REPO/src does not exist." >&2
  exit 1
fi

for pkg in "${PACKAGES[@]}"; do
  if [[ ! -d "$TRACKER_BOT_REPO/src/$pkg" ]]; then
    echo "ERROR: Missing package directory: $TRACKER_BOT_REPO/src/$pkg" >&2
    exit 1
  fi
done
echo "    Found packages: ${PACKAGES[*]}"

echo "==> Step 2: Linking Tracker-Bot packages into $ROS_WORKSPACE/src"
mkdir -p "$ROS_WORKSPACE/src"

for pkg in "${PACKAGES[@]}"; do
  src_dir="$TRACKER_BOT_REPO/src/$pkg"
  dst_link="$ROS_WORKSPACE/src/$pkg"
  if [[ -L "$dst_link" ]]; then
    current_target="$(readlink -f "$dst_link" || true)"
    expected_target="$(readlink -f "$src_dir")"
    if [[ "$current_target" != "$expected_target" ]]; then
      echo "    Updating symlink: $dst_link -> $src_dir"
      ln -sfn "$src_dir" "$dst_link"
    else
      echo "    Symlink already up to date: $dst_link -> $current_target"
    fi
  elif [[ -e "$dst_link" ]]; then
    echo "ERROR: $dst_link already exists and is not a symlink. Inspect or remove it before retrying." >&2
    exit 1
  else
    echo "    Creating symlink: $dst_link -> $src_dir"
    ln -s "$src_dir" "$dst_link"
  fi
done

echo "    Verifying resolved symlink targets:"
for pkg in "${PACKAGES[@]}"; do
  resolved="$(readlink -f "$ROS_WORKSPACE/src/$pkg")"
  echo "      $pkg -> $resolved"
done

echo "==> Step 3: Copying maps to $HOME/maps/"
mkdir -p "$HOME/maps"
shopt -s nullglob
map_files=("$TRACKER_BOT_REPO/maps/"*.yaml "$TRACKER_BOT_REPO/maps/"*.pgm "$TRACKER_BOT_REPO/maps/"*.png)
shopt -u nullglob
if [[ ${#map_files[@]} -gt 0 ]]; then
  cp "${map_files[@]}" "$HOME/maps/"
  echo "    Copied ${#map_files[@]} map file(s) from $TRACKER_BOT_REPO/maps/"
else
  echo "    WARN: No map files found in $TRACKER_BOT_REPO/maps/"
fi

echo "==> Step 4: Sourcing ROS 2 Jazzy and building workspace"
if [[ ! -f /opt/ros/jazzy/setup.bash ]]; then
  echo "ERROR: /opt/ros/jazzy/setup.bash not found." >&2
  exit 1
fi

set +e +u +o pipefail
source /opt/ros/jazzy/setup.bash
export ROS_DOMAIN_ID=30
export TURTLEBOT3_MODEL=waffle
set -euo pipefail

cd "$ROS_WORKSPACE"

if [[ "$INSTALL_DEPS" -eq 1 ]]; then
  if [[ ! -d /etc/ros/rosdep/sources.list.d ]]; then
    echo "ERROR: rosdep is not initialized in this WSL distro." >&2
    echo "Run: sudo rosdep init && rosdep update" >&2
    exit 1
  fi
  echo "    Running rosdep install..."
  rosdep install --from-paths src --ignore-src -r -y
fi

echo "    Running colcon build --symlink-install..."
colcon build --symlink-install

set +e +u +o pipefail
source "$ROS_WORKSPACE/install/setup.bash"
set -euo pipefail

echo "    Verifying package prefixes under $ROS_WORKSPACE/install:"
for pkg in "${PACKAGES[@]}"; do
  prefix="$(ros2 pkg prefix "$pkg")"
  echo "      $pkg -> $prefix"
  case "$prefix" in
    "$ROS_WORKSPACE/install/"*) ;;
    *)
      echo "ERROR: Package $pkg resolved to $prefix, expected under $ROS_WORKSPACE/install/" >&2
      exit 1
      ;;
  esac
done

LINUX_USER="$(whoami)"
DISTRO_NAME="${WSL_DISTRO_NAME:-Ubuntu-24.04}"
cat <<EOF

==> Connection complete!
Enter/confirm these values in surveillance_app -> Settings:
  WSL distro:     $DISTRO_NAME
  Linux user:     $LINUX_USER
  ROS workspace:  $ROS_WORKSPACE
  Map YAML:       $HOME/maps/sim_world.yaml
  ROS domain ID:  30
  rosbridge URL:  ws://localhost:9090
EOF
