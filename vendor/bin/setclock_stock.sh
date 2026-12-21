#!/vendor/bin/sh
# GammaOS Anbernic RG DDS stock clock policy: exactly what the Anbernic
# firmware boots with, walt on all three clusters from the stock minimums to
# the top, and the GPU's msm-adreno-tz over all nine levels. See
# setclock_common.sh.
. /vendor/bin/setclock_common.sh
[ "$(getprop persist.gammaos.performance_mode)" = "stock" ] || exit 0
claim_clocks

apply_stock() {
    cluster "$P0" walt "$P0_STOCK" "$P0_MAX"
    cluster "$P3" walt "$P3_STOCK" "$P3_MAX"
    cluster "$P7" walt "$P7_STOCK" "$P7_MAX"
    gpu 0 8
}
run_policy apply_stock stock
