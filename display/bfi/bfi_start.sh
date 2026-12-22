#!/system/bin/sh
# Starts the RG DDS backlight strobe. Usage: sh bfi_start.sh [level=50] [mode=0] [lit_us]
# level: dark share of each frame, 25 / 50 / 75 (or 1 / 2 / 3); 0 = off (same as bfi_stop.sh).
# The lit time is (100 - level)% of each panel's measured vblank period.
# mode 0 = output gate, 1 = value gate. lit_us (testing): absolute lit time instead of the level.
D=/data/local/tmp
case ${1:-50} in
    0|off) exec sh $D/bfi_stop.sh ;;
    1|25) LV=1 ;; 2|50) LV=2 ;; 3|75) LV=3 ;;
    *) echo "level must be 0, 25, 50, 75 (or 1, 2, 3)"; exit 1 ;;
esac
MODE=${2:-0}; LIT=${3:-0}
[ -f $D/bfid.pid ] && kill -0 $(cat $D/bfid.pid) 2>/dev/null && { echo "already running (use bfi_set.sh)"; exit 1; }
[ -d /sys/kernel/rgdds_bfi ] || insmod $D/rgdds_bfi.ko mode=$MODE level=$LV || exit 1
echo $MODE > /sys/kernel/rgdds_bfi/mode || exit 1
echo $LV > /sys/kernel/rgdds_bfi/level
# Where the lit window starts after the vblank (see the guide, "Where the strobe lands on the
# screen"): the top panel's clean part is in the middle of the screen with a start 14.5 ms after
# the vblank, the window running across the next one. The bottom panel is not measured and keeps
# a window that ends 1.2 ms before the vblank (7.1 ms at the 50% level).
printf "level=$LV\ntop=1\nbottom=1\ntop_lit_us=$LIT\nbottom_lit_us=$LIT\ntop_offset_us=14500\nbottom_offset_us=7100\nspin_us=600\n" > $D/rgdds_bfid.conf
nohup $D/bfid > $D/bfid.log 2>&1 &
echo $! > $D/bfid.pid
echo "started pid $(cat $D/bfid.pid), level $LV ($((LV * 25))% dark), mode $MODE$([ $LIT != 0 ] && echo ", lit override $LIT us")"
