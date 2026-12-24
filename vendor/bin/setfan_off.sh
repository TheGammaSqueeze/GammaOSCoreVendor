#!/system/bin/sh
# RP Duo Lite Plus fan, Off profile. While plugged in the fan runs at the Cool speed instead (see
# setfan_charge.sh).
. /vendor/bin/setfan_common.sh
i=0
while [ $i -lt 10 ]; do
    fan_set 0
    i=$((i + 1))
    sleep 0.5
done
