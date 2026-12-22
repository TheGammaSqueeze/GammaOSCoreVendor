#!/bin/bash
# Capture one still from the Osmo Pocket 4 (UVC, attached to WSL with usbipd).
# Usage: shot.sh [WxH]   Prints the path of the JPEG.
set -e
SIZE=${1:-1920x1080}
FPS=${FPS:-30}
OUT=${CAM_OUT:-/mnt/c/rgdds_cam}; mkdir -p "$OUT"
attach() {
  ls /dev/video* >/dev/null 2>&1 && return 0
  (cd /mnt/c && "/mnt/c/Program Files/usbipd-win/usbipd.exe" attach --wsl --busid $(cd /mnt/c && "/mnt/c/Program Files/usbipd-win/usbipd.exe" list | awk "/2ca3:0023/{print \$1; exit}")) >&2 || true
  sudo -n modprobe uvcvideo; sleep 3
  ls /dev/video* >/dev/null 2>&1 || { echo "no /dev/video: run 'usbipd bind --busid $(cd /mnt/c && "/mnt/c/Program Files/usbipd-win/usbipd.exe" list | awk "/2ca3:0023/{print \$1; exit}")' in an admin PowerShell" >&2; exit 1; }
}
attach
DEV=$(for d in /dev/video*; do v4l2-ctl -d $d --list-formats 2>/dev/null | grep -q "\[0\]" && { echo $d; break; }; done)
F="$OUT/shot_$(date +%Y%m%d_%H%M%S).jpg"
# Skip the first frames so exposure settles.
ffmpeg -loglevel error -f v4l2 -input_format mjpeg -framerate "$FPS" -video_size "$SIZE" -i "$DEV" -vf "select=gte(n\,15)" -frames:v 1 -q:v 2 -y "$F"
cp "$F" "$OUT/shot.jpg"; echo "$F"
