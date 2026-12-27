#!/vendor/bin/sh
# GammaOS backlight strobe (BFI) on the RG DDS, from the user's settings (GammaOS Toolbox, nano):
#   persist.gammaos.bfi.enable   true / 1 = on, anything else = off
#   persist.gammaos.bfi.level    25 | 50 | 75: dark share of each frame (default 50). The
#                                step the settings call 75 is 60% dark: a shorter flash is at
#                                the backlight's limit and was too strong for the eye.
#   persist.gammaos.bfi.panels   both | top | bottom (default both)
# ro.gammaos.bfi.backend=vendor tells SurfaceFlinger to leave its own black frame insertion off.
# init.gammaos_bfi.rc runs "gammaos_bfi.sh apply" after boot and on every change of these.
#
# The strobe: rgdds_bfi.ko gates each panel's backlight PWM and keeps the brightness level while
# strobing (duty x period / lit time); gammaos_bfid (service vendor.gammaos_bfid) times the
# gates to each panel's vblank, the lit window ending just before the next vblank. Sources:
# GammaOSCoreVendor display/bfi.
M=/vendor/lib/gammaos/rgdds_bfi.ko
S=/sys/kernel/rgdds_bfi
D=/data/vendor/gammaos
C=$D/bfid.conf
SVC=vendor.gammaos_bfid

say() { log -t gammaos_bfi "$*"; }
running() { [ "$(getprop init.svc.$SVC)" = running ]; }

stop_strobe() {
    if running; then
        setprop ctl.stop $SVC
        i=0; while running && [ $i -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
    fi
    [ -d $S ] || return 0
    # restore() from the current pwm state, then nudge each panel's brightness by one and back
    # (rewriting the same value is a no-op in the display driver), so both channels are lit again.
    echo 0 > $S/enable
    for b in /sys/class/backlight/panel0-backlight /sys/class/backlight/panel1-backlight; do
        v=$(cat $b/brightness)
        if [ "$v" -gt 1 ]; then n=$((v - 1)); else n=$((v + 1)); fi
        [ "$v" -gt 0 ] && { echo $n > $b/brightness; sleep 0.1; echo $v > $b/brightness; }
    done
    sleep 0.2
    # every channel the driver has on must be lit before the module goes
    bad=0
    while read name base rest; do
        case $name in top|bottom) ;; *) continue ;; esac
        en=$(echo "$rest" | sed 's/.* en \([01]\) .*/\1/')
        duty=$(echo "$rest" | sed 's/.* duty \([0-9]*\)\/.*/\1/')
        set -- $(echo "$rest" | sed 's/.* regs //')
        if [ "$en" = 1 ] && [ "$duty" != 0 ]; then
            if [ $((0x$6 & 0x80)) -eq 0 ] || [ $(((0x$5 << 8) | 0x$4)) -eq 0 ]; then
                say "$name backlight not lit after the strobe stopped (enable 0x$6)"; bad=1
            fi
        fi
    done < $S/status
    if [ $bad = 0 ]; then rmmod rgdds_bfi; say "off"; else say "off, module kept loaded"; fi
}

start_strobe() {
    case "$(getprop persist.gammaos.bfi.level)" in
        25) lv=1 ;; 75) lv=3 ;; *) lv=2 ;;
    esac
    case "$(getprop persist.gammaos.bfi.panels)" in
        top) top=1; bottom=0 ;; bottom) top=0; bottom=1 ;; *) top=1; bottom=1 ;;
    esac
    mkdir -p $D
    [ -d $S ] || insmod $M mode=0 level=$lv || { say "cannot load $M"; return 1; }
    echo 0 > $S/mode
    echo $lv > $S/level
    # Where the lit window starts after the vblank. The panel writes its rows through the whole
    # frame, across the screen's width, and the rows written around the window's start are lit
    # half way through their change (the old and the new picture together, a double image that
    # comes and goes as a thing moves across). Top panel, measured by camera 2026-12-22: a
    # start 14.5 ms after the vblank, the window running across the next one, puts the clean
    # part in the middle of the screen (0.3 of the old picture lit there, 0.76 with the window
    # ending at the vblank). The bottom panel is not measured: its window still ends 1.2 ms
    # before the vblank (7.1 ms at the 50% level).
    printf "level=$lv\ntop=$top\nbottom=$bottom\ntop_lit_us=0\nbottom_lit_us=0\ntop_offset_us=14500\nbottom_offset_us=7100\nspin_us=600\n" > $C.new
    mv $C.new $C
    running || setprop ctl.start $SVC
    say "on: level $((lv * 25)), top $top bottom $bottom"
}

case "$1" in
    apply)
        mkdir -p $D
        # One run at a time: a tap in the control centre changes the level and the switch
        # together, and each starts a run. The shell keeps the descriptors it opens to itself, so
        # flock is handed a copy of 9 (the lock is on the open file, this shell keeps it).
        exec 9> $D/bfi.lock
        flock 9 9>&9 || say "no lock, going on without it"
        case "$(getprop persist.gammaos.bfi.enable)" in
            true|1) start_strobe ;;
            *) stop_strobe ;;
        esac
        ;;
    *) echo "usage: gammaos_bfi.sh apply"; exit 1 ;;
esac
