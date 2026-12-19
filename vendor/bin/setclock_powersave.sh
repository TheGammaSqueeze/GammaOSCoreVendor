#!/vendor/bin/sh
# GammaOS TrimUI Brick Pro U power-save clock policy, and the screen-off floor.
# See setclock_common.sh.
#
# Screen on (performance_mode=powersave): walt keeps scaling, under caps of
# 1.5 GHz on the little cluster, 1.65 GHz on the big one and 734 MHz on the
# GPU (pwrlevel 3). Roughly two thirds of each top clock: the 1024x768 home
# and 2D emulation stay smooth, heavy 3D is left to stock or max.
# Screen off (init starts this on sys.screen.state=off whatever the mode; the
# mode script restores on screen on): everything at its lowest point.
. /vendor/bin/setclock_common.sh
claim_clocks

apply_powersave() {
    cluster "$P0" walt "$P0_MIN" 1497600
    cluster "$P4" walt "$P4_MIN" 1651200
    gpu 3 8
}

apply_screen_off() {
    cluster "$P0" walt "$P0_MIN" 806400
    cluster "$P4" walt "$P4_MIN" "$P4_MIN"
    gpu 7 8
}

if [ "$(getprop sys.screen.state)" = "off" ]; then
    apply_screen_off
    i=0
    while [ $i -lt 10 ]; do
        sleep 2
        still_owner || exit 0
        # The screen came back: the mode script owns the clocks from here,
        # never re-apply the screen-off floor over a wake.
        [ "$(getprop sys.screen.state)" = "off" ] || exit 0
        apply_screen_off
        i=$((i + 1))
    done
elif [ "$(getprop persist.gammaos.performance_mode)" = "powersave" ]; then
    run_policy apply_powersave powersave
fi
