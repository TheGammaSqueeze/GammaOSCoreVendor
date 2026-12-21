#!/bin/bash
CAM=${CAM:-$(cd "$(dirname "$0")" && pwd)}
# Usage: odrun.sh <label> <od knobs or "vendor"> [seconds=4]
# Sets the live knobs, checks the console is awake and lit, records a 4K clip, prints the metrics.
L=$1; K=$2; SEC=${3:-4}; A="adb -s ${RGDDS_SERIAL:-6d86ffd} shell"
[ "$K" = vendor ] && K='""'
$A "setprop sys.gammaos.overdrive.od $K"
sleep 1.5
W=$($A 'dumpsys power | grep -o "mWakefulness=[A-Za-z]*"; cat /sys/class/backlight/panel0-backlight/brightness' | tr '\n' ' ')
case "$W" in *Awake*) ;; *) echo "NOT AWAKE: $W"; exit 1;; esac
OUT=$(bash $CAM/clip.sh $SEC 3840x2160 30 2>/dev/null | head -1)
mkdir -p $CAM/runs
python3 $CAM/odmeasure.py "${OUT%.mkv}" --label "$L [$K]" --json $CAM/runs/$(date +%H%M%S)_$L.json
