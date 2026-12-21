#!/vendor/bin/sh
# GammaOS Anbernic RG DDS max clock policy: all three clusters pinned at their
# top frequency (performance governor, min = max) and the GPU at 950 MHz
# (pwrlevel 0). See setclock_common.sh.
. /vendor/bin/setclock_common.sh
[ "$(getprop persist.gammaos.performance_mode)" = "max" ] || exit 0
claim_clocks

apply_max() {
    cluster "$P0" performance "$P0_MAX" "$P0_MAX"
    cluster "$P3" performance "$P3_MAX" "$P3_MAX"
    cluster "$P7" performance "$P7_MAX" "$P7_MAX"
    gpu 0 0
}
run_policy apply_max max
