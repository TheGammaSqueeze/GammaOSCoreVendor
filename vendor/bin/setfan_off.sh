#!/vendor/bin/sh
# TrimUI Brick Pro U fan off: duty 0 and the fan supply cut. See setfan_common.sh.
. /vendor/bin/setfan_common.sh
i=0
while [ $i -lt 10 ]; do
    fan_set 0
    i=$((i + 1))
    sleep 0.5
done
