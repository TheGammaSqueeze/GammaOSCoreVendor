#!/vendor/bin/sh
# GammaOS TrimUI Brick Pro U (Qualcomm parrot) clock policies, shared by the
# setclock_*.sh scripts (sourced, not run).
#
# Hardware (measured on the console):
#   policy0  4x Cortex-A55  691200 .. 1958400 kHz
#   policy4  4x Cortex-A78  691200 .. 2400000 kHz
#   GPU      Adreno, 9 pwrlevels: 0 = 940 MHz .. 8 = 295 MHz (stock range 0..8)
# Stock governors: walt on both clusters, msm-adreno-tz on the GPU. Unlike the
# SM6125 consoles this kernel honours scaling_max_freq, so caps are written
# directly and the governor keeps scaling below them.
#
# Each policy re-applies for 20 s to outlast late writers (the perf HAL, the
# framework). A mode switch inside that window must not leave two loops
# fighting, so the newest script claims the clocks and every older loop exits
# at its next pass.
P0=/sys/devices/system/cpu/cpufreq/policy0
P4=/sys/devices/system/cpu/cpufreq/policy4
KGSL=/sys/class/kgsl/kgsl-3d0
P0_MIN=691200
P0_MAX=1958400
P4_MIN=691200
P4_MAX=2400000

claim_clocks() {
    GEN="$$"
    setprop sys.gammaos.clock_owner "$GEN"
}

still_owner() {
    [ "$(getprop sys.gammaos.clock_owner)" = "$GEN" ]
}

# cluster <policy dir> <governor> <min kHz> <max kHz>. The order keeps
# min <= max at every step whichever way the range moves.
cluster() {
    echo "$2" > "$1/scaling_governor"
    if [ "$3" -gt "$(cat "$1/scaling_max_freq")" ]; then
        echo "$4" > "$1/scaling_max_freq"
        echo "$3" > "$1/scaling_min_freq"
    else
        echo "$3" > "$1/scaling_min_freq"
        echo "$4" > "$1/scaling_max_freq"
    fi
}

# gpu <max pwrlevel (fastest allowed)> <min pwrlevel (slowest allowed)>
gpu() {
    echo "msm-adreno-tz" > "$KGSL/devfreq/governor"
    echo "$1" > "$KGSL/max_pwrlevel"
    echo "$2" > "$KGSL/min_pwrlevel"
}

# run_policy <function> <mode>: apply now, then again every 2 s for 20 s
# while this script owns the clocks, the screen is on and the mode is still
# the one asked for.
run_policy() {
    "$1"
    i=0
    while [ $i -lt 10 ]; do
        sleep 2
        still_owner || exit 0
        [ "$(getprop sys.screen.state)" = "off" ] && exit 0
        [ "$(getprop persist.gammaos.performance_mode)" = "$2" ] || exit 0
        "$1"
        i=$((i + 1))
    done
}
