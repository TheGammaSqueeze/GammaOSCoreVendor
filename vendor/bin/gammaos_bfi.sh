#!/vendor/bin/sh
# GammaOS strobe (BFI) on the Retroid Pocket Duo, from the user's settings (Toolbox, nano, tile):
#   persist.gammaos.bfi.enable   true / 1 = on, anything else = off
#   persist.gammaos.bfi.level    25 | 50 | 75 (default 50). 25: every second refresh dimmed;
#                                50: every second refresh dark; 75: the same as 50, the panels
#                                take a brightness value only once a refresh, so a longer dark
#                                time would mean 30 flashes a second.
#   persist.gammaos.bfi.panels   both | top | bottom (default both)
# ro.gammaos.bfi.backend=vendor tells SurfaceFlinger to leave its own black frame insertion off.
# init.gammaos_bfi.rc runs "gammaos_bfi.sh apply" after boot and on every change of these.
#
# rpduo_bfi.ko sends the panels' brightness values, gammaos_bfid (service vendor.gammaos_bfid)
# times them to each panel's vblank. Sources: /vendor/src/rpduo_bfi.
M=/vendor/lib/gammaos/rpduo_bfi.ko
S=/sys/kernel/rpduo_bfi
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
    # both panels back to the display driver's brightness and scan rate; a refused command is
    # tried again, and the module only goes once nothing is left to put back
    i=0
    while [ $i -lt 5 ]; do
        echo 0 > $S/enable
        grep -qE "strobing 1|fast 1" $S/status || { rmmod rpduo_bfi; say "off"; return 0; }
        echo 1 > $S/enable
        sleep 0.2; i=$((i + 1))
    done
    echo 0 > $S/enable
    say "off, but a panel refused its brightness: module kept loaded"
}

start_strobe() {
    case "$(getprop persist.gammaos.bfi.level)" in
        25) lv=1 ;; 75) lv=3 ;; *) lv=2 ;;
    esac
    case "$(getprop persist.gammaos.bfi.panels)" in
        top) top=1; bottom=0 ;; bottom) top=0; bottom=1 ;; *) top=1; bottom=1 ;;
    esac
    [ -d $S ] || insmod $M level=$lv || { say "cannot load $M"; return 1; }
    printf "level=$lv\ntop=$top\nbottom=$bottom\n" > $C.new
    mv $C.new $C
    running || setprop ctl.start $SVC
    say "on: level $((lv * 25)), top $top bottom $bottom"
}

case "$1" in
    apply)
        mkdir -p $D
        # The shell keeps the descriptors it opens to itself, so flock is handed a copy of 9
        # (the lock is on the open file, which this shell keeps for the whole run).
        exec 9> $D/bfi.lock
        flock 9 9>&9 || say "no lock, going on without it"
        case "$(getprop persist.gammaos.bfi.enable)" in
            true|1) start_strobe ;;
            *) stop_strobe ;;
        esac
        ;;
    *) echo "usage: gammaos_bfi.sh apply"; exit 1 ;;
esac
