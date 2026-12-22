#!/bin/bash
# g2gmatrix.sh <name> <od knobs>: the gray to gray matrix (levels 0 64 128 192 255, every field
# with the four other levels as boxes): five 3.4 s captures at 1080p25 into /dev/shm/g2g/<name>,
# then g2gall.py; the json goes to runs/g2g/<name>.json. Camera at 1/8000 s, BFI off.
CAM=$(cd "$(dirname "$0")" && pwd); S=${RGDDS_SERIAL:-6d86ffd}; O=/dev/shm/g2g/$1; rm -rf $O
D=(${G2G_LEVELS:-0 64 128 192 255}); L=(); for v in "${D[@]}"; do L+=($(printf %02X $v)); done
adb -s $S shell "setprop sys.gammaos.overdrive.od '$2'"
for i in 4 3 2 1 0; do
  B=""; for j in 0 1 2 3 4; do [ $j = $i ] || B="$B,${L[$j]}${L[$j]}${L[$j]}"; done
  mkdir -p $O/f${D[$i]}
  adb -s $S shell "setprop sys.gammaos.overdrive.pattern 'gray:${D[$i]},m;boxes=${B#,}'"
  sleep 1.2
  timeout 20 ffmpeg -loglevel error -f v4l2 -input_format mjpeg -framerate 25 -video_size 1920x1080 -i /dev/video0 -t ${SEC:-3.4} -q:v 2 -y $O/f${D[$i]}/f_%04d.jpg 2>/dev/null
  rm -f $O/f${D[$i]}/f_000[1-9].jpg
done
python3 $CAM/g2gall.py $O "$1" && mkdir -p $CAM/runs/g2g && cp $O/g2g.json $CAM/runs/g2g/$1.json
[ -n "$KEEP" ] || rm -rf $O/f*/
