#!/vendor/bin/sh
# GammaOS TrimUI Brick Pro U stock clock policy: exactly what the TrimUI
# firmware boots with, walt on both clusters over their full range and the
# GPU's msm-adreno-tz over all nine levels. See setclock_common.sh.
. /vendor/bin/setclock_common.sh
[ "$(getprop persist.gammaos.performance_mode)" = "stock" ] || exit 0
claim_clocks

apply_stock() {
    cluster "$P0" walt "$P0_MIN" "$P0_MAX"
    cluster "$P4" walt "$P4_MIN" "$P4_MAX"
    gpu 0 8
}
run_policy apply_stock stock
