#!/vendor/bin/sh
# GammaOS Anbernic RG DDS (Qualcomm pineapple) clock policies, shared by the
# setclock_*.sh scripts (sourced, not run).
#
# Hardware (measured on the console):
#   policy0  cpu0-2, 3x Cortex-A520  364800 .. 1900800 kHz
#   policy3  cpu3-6, 4x Cortex-A720  480000 .. 2611200 kHz
#   policy7  cpu7,   1x Cortex-X4    480000 .. 2803200 kHz
#   GPU      Adreno (kgsl), 9 pwrlevels: 0 = 950 MHz .. 8 = 255 MHz
# The firmware boots with walt on all three clusters, minimums of 595200,
# 633600 and 633600 kHz, the full maximums, and msm-adreno-tz over all nine
# GPU levels. This kernel honours scaling_max_freq, so caps are written
# directly and the governor keeps scaling below them.
#
# Thermal: no board zone throttles early here. The skin thermistors
# (sys-therm-*) have their trips at 125 C, the GPU zones start at 95 C and the
# CPU zones at 110 C, and thermal-engine-v2 runs with an empty config that only
# mirrors those kernel zones. So unlike the RP Duo Lite (quiet-therm at 45 C)
# nothing is lifted, and real overheating still throttles as stock.
#
# Each policy re-applies for 20 s to outlast late writers (the perf HAL, the
# framework). A mode switch inside that window must not leave two loops
# fighting, so the newest script claims the clocks and every older loop exits
# at its next pass.
P0=/sys/devices/system/cpu/cpufreq/policy0
P3=/sys/devices/system/cpu/cpufreq/policy3
P7=/sys/devices/system/cpu/cpufreq/policy7
KGSL=/sys/class/kgsl/kgsl-3d0
P0_LOW=364800
P0_STOCK=595200
P0_MAX=1900800
P3_LOW=480000
P3_STOCK=633600
P3_MAX=2611200
P7_LOW=480000
P7_STOCK=633600
P7_MAX=2803200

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

# gpu <max pwrlevel (fastest allowed)> <min pwrlevel (slowest allowed)>. The
# order keeps max <= min (as level numbers) at every step.
gpu() {
    echo "msm-adreno-tz" > "$KGSL/devfreq/governor"
    if [ "$1" -gt "$(cat "$KGSL/min_pwrlevel")" ]; then
        echo "$2" > "$KGSL/min_pwrlevel"
        echo "$1" > "$KGSL/max_pwrlevel"
    else
        echo "$1" > "$KGSL/max_pwrlevel"
        echo "$2" > "$KGSL/min_pwrlevel"
    fi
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
