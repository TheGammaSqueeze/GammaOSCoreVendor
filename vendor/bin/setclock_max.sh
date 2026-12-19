#!/vendor/bin/sh
# GammaOS TrimUI Brick Pro U max clock policy: both clusters pinned at their
# top frequency (performance governor, min = max) and the GPU at 940 MHz
# (pwrlevel 0). See setclock_common.sh.
. /vendor/bin/setclock_common.sh
[ "$(getprop persist.gammaos.performance_mode)" = "max" ] || exit 0
claim_clocks

apply_max() {
    cluster "$P0" performance "$P0_MAX" "$P0_MAX"
    cluster "$P4" performance "$P4_MAX" "$P4_MAX"
    gpu 0 0
}
run_policy apply_max max
