#!/bin/bash
# Deterministic extreme-motion metrics for the strand hair demo (renders a window; needs a GPU).
# Hair inside the body or hand is measured by tools/collision_metrics.gd.
# usage: tools/run_motion_metrics.sh <label> <style_idx> <motion_idx> <fps> [profile_prop=value ...]
#   motion: 0 idle, 1 look around, 2 head whip, 3 jog, 4 spin 360, 5 still
#   extra:  drive=<m/s> (constant sideways travel), yaw=<rad> (hero facing), nocol=1 (body colliders off), wind=<m/s>,
#           nogrid=1 (as a head beyond the closest 8)
# Output line "METRIC ..." gives mean/max per frame over ~2.8 s:
#   bend_dev_p95/bend_dev_gt60  bend angle change vs rest (kinks)
#   crown_mm/tip_mm  CV distance from rest (actor space)          | stretch_max  max segment length ratio
#   acc_ms2/acc_tip_ms2  actor-space acceleration (popping / flailing; scales with fps if it's per-frame noise)
GODOT=${GODOT:-godot}
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
L=$1; S=$2; M=$3; F=$4; shift 4
cd "$ROOT" && "$GODOT" --path . --fixed-fps "$F" --disable-vsync --resolution 960x540 \
  -s res://experiments/strand_hair/tools/motion_metrics.gd -- "$S" "$M" "$L" "$F" "$@" 2>&1 | grep -E "METRIC|SCRIPT ERROR"
