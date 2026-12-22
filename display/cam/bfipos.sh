#!/bin/bash
# bfipos.sh <label> [field=40] [box=FF] [seconds=12]: the strobe's error across the screen's width
# with the running BFI settings. Two captures (a flat field of the box level, then four boxes of
# it sweeping the field), 1080p25, camera at 1/8000 s.
S=${RGDDS_SERIAL:-6d86ffd}; F=${2:-40}; B=${3:-FF}; T=${4:-12}; D=/dev/shm/bfipos
cap() { rm -rf $D/$1; mkdir -p $D/$1; sleep 1.2
  timeout $((T + 12)) ffmpeg -loglevel error -f v4l2 -input_format mjpeg -framerate 25 -video_size 1920x1080 -i /dev/video0 -t $2 -q:v 2 -y $D/$1/f_%04d.jpg 2>/dev/null
  rm -f $D/$1/f_000[1-9].jpg; }
# two hex digits are a gray level, six a colour
[ ${#B} = 2 ] && B=$B$B$B; [ ${#F} = 2 ] && F=$F$F$F
adb -s $S shell "setprop sys.gammaos.overdrive.pattern 'rgb,$B'"; cap flat 3
adb -s $S shell "setprop sys.gammaos.overdrive.pattern 'rgb,$F,m;boxes=$B,$B,$B,$B'"; cap mov $T
python3 "$(dirname "$0")/bfipos.py" $D/flat $D/mov "$1" ${5:+$5}
