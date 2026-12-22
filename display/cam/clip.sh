#!/bin/bash
# Record a short clip and build a tile of its frames.
# Usage: clip.sh <seconds> [WxH] [fps]   Prints clip and tile paths.
set -e
SEC=${1:-2}; SIZE=${2:-1920x1080}; FPS=${3:-30}   # camera UVC modes: 1080p, 4K and portrait sizes at 24, 25 or 30 fps
OUT=${CAM_OUT:-/mnt/c/rgdds_cam}; mkdir -p "$OUT"
"$(dirname "$0")/shot.sh" >/dev/null   # ensures the device is attached
DEV=$(for d in /dev/video*; do v4l2-ctl -d $d --list-formats 2>/dev/null | grep -q "\[0\]" && { echo $d; break; }; done)
T=$(date +%Y%m%d_%H%M%S); C="$OUT/clip_$T.mkv"; D="$OUT/clip_$T"; mkdir -p "$D"
# Set the mode on the device first: after another size was used, a bare ffmpeg request for 4K
# came back as 1920x2160 frames (squeezed). Refuse any clip that is not the size asked for.
v4l2-ctl -d "$DEV" --set-fmt-video=width=${SIZE%x*},height=${SIZE#*x},pixelformat=MJPG --set-parm="$FPS" >/dev/null
ffmpeg -loglevel error -f v4l2 -input_format mjpeg -framerate "$FPS" -video_size "$SIZE" -i "$DEV" -t "$SEC" -c copy -y "$C"
GOT=$(ffprobe -v error -show_entries stream=width,height -of csv=p=0:s=x "$C")
[ "$GOT" = "$SIZE" ] || { echo "clip is $GOT, not $SIZE" >&2; exit 1; }
ffmpeg -loglevel error -i "$C" -q:v 2 "$D/f_%04d.jpg"
ffmpeg -loglevel error -i "$C" -vf "scale=480:-1,tile=6x4" -frames:v 1 -y "$D/tile.jpg"
echo "$C"; echo "$D/tile.jpg (frames in $D)"
