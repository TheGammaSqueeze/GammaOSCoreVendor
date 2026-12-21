#!/vendor/bin/sh
# GammaOS Anbernic RG DDS power-save clock policy, and the screen-off floor.
# See setclock_common.sh.
#
# Screen on (performance_mode=powersave): walt keeps scaling, under caps of
# 1.48 GHz on the A520s, 1.59 GHz on the A720s, 1.65 GHz on the X4 and
# 736 MHz on the GPU (pwrlevel 3). Roughly 60 to 75 percent of each top
# clock: both screens of the home and 2D emulation stay smooth, heavy 3D is
# left to stock or max.
# Screen off (init starts this on sys.screen.state=off whatever the mode; the
# mode script restores on screen on): every cluster at or near its lowest
# point and the GPU on its two lowest levels.
. /vendor/bin/setclock_common.sh
claim_clocks

apply_powersave() {
    cluster "$P0" walt "$P0_STOCK" 1478400
    cluster "$P3" walt "$P3_STOCK" 1593600
    cluster "$P7" walt "$P7_STOCK" 1651200
    gpu 3 8
}

apply_screen_off() {
    cluster "$P0" walt "$P0_LOW" 787200
    cluster "$P3" walt "$P3_LOW" "$P3_LOW"
    cluster "$P7" walt "$P7_LOW" "$P7_LOW"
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
