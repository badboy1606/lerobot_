#!/usr/bin/env bash
# SO-101 data collection with 3 cameras.
#
# Usage:  bash examples/so101_three_cameras/collect.sh <step>
# Steps (run in this order):
#   find-ports          find the leader / follower USB ports
#   find-cameras        list cameras + save a test frame from each
#   calibrate-leader    calibrate the leader arm
#   calibrate-follower  calibrate the follower arm
#   teleop              teleoperate with all 3 cameras displayed (no recording)
#   record              record the dataset
#
# Edit the CONFIG block below (or override any value with env vars, e.g.
# `LEADER_PORT=/dev/ttyACM1 bash collect.sh teleop`).

set -euo pipefail

# ----------------------------- CONFIG ---------------------------------------
FOLLOWER_PORT="${FOLLOWER_PORT:-/dev/ttyACM0}"
LEADER_PORT="${LEADER_PORT:-/dev/ttyACM1}"
FOLLOWER_ID="${FOLLOWER_ID:-follower_rrc}"   # calibration key — keep identical everywhere
LEADER_ID="${LEADER_ID:-leader_rrc}"

# Camera devices, by USB port (/dev/v4l/by-path). The two Lenovo webcams share the
# same serial number, so /dev/v4l/by-id can't tell them apart — by-path can, as long
# as each camera stays plugged into the same USB port.
V4L=/dev/v4l/by-path
CAM_LEFT="${CAM_LEFT:-$V4L/pci-0000:04:00.3-usb-0:1.2:1.0-video-index0}"   # Lenovo #1 (/dev/video2)
CAM_FRONT="${CAM_FRONT:-$V4L/pci-0000:04:00.3-usb-0:1.3:1.0-video-index0}" # Lenovo #2 (/dev/video6)
CAM_RIGHT="${CAM_RIGHT:-$V4L/pci-0000:04:00.4-usb-0:1:1.0-video-index0}"   # Kreo Owl  (/dev/video4)
CAM_W="${CAM_W:-640}"
CAM_H="${CAM_H:-480}"
FPS="${FPS:-30}"

TASK="${TASK:-Pick up the cube and place it in the box}"
NUM_EPISODES="${NUM_EPISODES:-50}"
EPISODE_TIME_S="${EPISODE_TIME_S:-30}"
RESET_TIME_S="${RESET_TIME_S:-10}"
DATASET_NAME="${DATASET_NAME:-so101_three_cam}"
# ----------------------------------------------------------------------------

# MJPG keeps 3 streams within USB bandwidth (raw YUYV x3 usually fails).
cam() { echo "{type: opencv, index_or_path: \"$1\", width: ${CAM_W}, height: ${CAM_H}, fps: ${FPS}, fourcc: MJPG}"; }
CAMERAS="{ left: $(cam "$CAM_LEFT"), front: $(cam "$CAM_FRONT"), right: $(cam "$CAM_RIGHT") }"

# Auto exposure without dynamic framerate, so a camera can't drop below 30 fps in
# dim light. These settings reset on replug/reboot, so re-apply before every run.
setup_cameras() {
  command -v v4l2-ctl >/dev/null || { echo "v4l2-ctl not found (sudo apt install v4l-utils), skipping camera setup"; return; }
  for dev in "$CAM_LEFT" "$CAM_FRONT" "$CAM_RIGHT"; do
    v4l2-ctl -d "$dev" -c auto_exposure=3 2>/dev/null || true
    v4l2-ctl -d "$dev" -c exposure_dynamic_framerate=0 2>/dev/null || true
  done
}

# Use the active (conda) env if lerobot is installed there, otherwise uv.
if command -v lerobot-teleoperate >/dev/null; then LR=""; else LR="uv run --extra feetech"; fi

ROBOT_ARGS=(--robot.type=so101_follower --robot.port="$FOLLOWER_PORT" --robot.id="$FOLLOWER_ID")
TELEOP_ARGS=(--teleop.type=so101_leader --teleop.port="$LEADER_PORT" --teleop.id="$LEADER_ID")

case "${1:-}" in
  find-ports)
    $LR lerobot-find-port
    ;;
  find-cameras)
    # Saves one image per detected camera to outputs/captured_images/ so you can
    # tell which index is which physical camera.
    $LR lerobot-find-cameras opencv
    ;;
  calibrate-leader)
    $LR lerobot-calibrate "${TELEOP_ARGS[@]}"
    ;;
  calibrate-follower)
    $LR lerobot-calibrate "${ROBOT_ARGS[@]}"
    ;;
  teleop)
    setup_cameras
    $LR lerobot-teleoperate "${ROBOT_ARGS[@]}" "${TELEOP_ARGS[@]}" \
      --robot.cameras="$CAMERAS" \
      --fps="$FPS" \
      --display_data=true
    ;;
  record)
    setup_cameras
    HF_USER="${HF_USER:-$(NO_COLOR=1 $LR hf auth whoami | awk -F': *' 'NR==1 {print $2}')}"
    $LR lerobot-record "${ROBOT_ARGS[@]}" "${TELEOP_ARGS[@]}" \
      --robot.cameras="$CAMERAS" \
      --dataset.repo_id="${HF_USER}/${DATASET_NAME}" \
      --dataset.single_task="$TASK" \
      --dataset.fps="$FPS" \
      --dataset.num_episodes="$NUM_EPISODES" \
      --dataset.episode_time_s="$EPISODE_TIME_S" \
      --dataset.reset_time_s="$RESET_TIME_S" \
      --dataset.streaming_encoding=true \
      --dataset.encoder_threads=2 \
      --display_data=true \
      "${@:2}"
    ;;
  *)
    sed -n '2,15p' "$0"
    exit 1
    ;;
esac
