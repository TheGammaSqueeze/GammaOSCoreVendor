#!/bin/bash
# live.sh: continuous 1080p25 camera feed, newest frame at /dev/shm/rgdds_live.jpg. Stop: kill $(cat /tmp/rgdds_live.pid)
DEV=$(for d in /dev/video*; do v4l2-ctl -d $d --list-formats 2>/dev/null | grep -q "\[0\]" && { echo $d; break; }; done)
echo $$ > /tmp/rgdds_live.pid
exec ffmpeg -loglevel error -f v4l2 -input_format mjpeg -framerate 25 -video_size 1920x1080 -i "$DEV" -c copy -f image2 -update 1 -atomic_writing 1 -y /dev/shm/rgdds_live.jpg
