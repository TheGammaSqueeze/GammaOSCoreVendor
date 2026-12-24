#!/system/bin/sh
# RP Duo Lite Plus fan, Cool profile: the speed of persist.gammaos.fan_cool_pct (0 to 100,
# default 50; $1 overrides it), read again on every pass so a change made while this runs
# is taken up. See setfan_common.sh.
. /vendor/bin/setfan_common.sh
i=0
while [ $i -lt 10 ]; do
    fan_set "${1:-$(fan_cool_pct)}"
    i=$((i + 1))
    sleep 1
done
