#!/bin/bash
# quick.sh <label> <od knobs>: set the knobs, 2 s of 1080p30, quick.py. Crop: /dev/shm/q/crop.jpg
K=$2; adb -s ${RGDDS_SERIAL:-6d86ffd} shell "setprop sys.gammaos.overdrive.od '$K'"
rm -f /dev/shm/q/*.jpg; sleep 0.8
timeout 15 ffmpeg -loglevel error -f v4l2 -input_format mjpeg -framerate ${CAMFPS:-30} -video_size 1920x1080 -i /dev/video0 -t ${SEC:-1.7} -q:v 2 -y /dev/shm/q/f_%04d.jpg 2>/dev/null
rm -f /dev/shm/q/f_000[1-9].jpg
python3 "$(dirname "$0")/quick.py" /dev/shm/q "$1 [$K]"
