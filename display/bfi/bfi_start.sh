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
# The lit window ends just before the next vblank (an offset past the frame is clamped there by
# bfid): the panel scans its rows out through the frame, and lighting them as late as possible
# lights rows that have been written and have settled. Measured on the top panel, BFI 50, four
# box pattern on the Green Hill sky colour: falling trail 0.29 with the window 1 ms after vblank,
# 0.19 ending at the vblank (the yellow box's red channel 0.26 -> 0.09).
printf "level=$LV\ntop=1\nbottom=1\ntop_lit_us=$LIT\nbottom_lit_us=$LIT\ntop_offset_us=16000\nbottom_offset_us=16000\nspin_us=600\n" > $D/rgdds_bfid.conf
nohup $D/bfid > $D/bfid.log 2>&1 &
echo $! > $D/bfid.pid
echo "started pid $(cat $D/bfid.pid), level $LV ($((LV * 25))% dark), mode $MODE$([ $LIT != 0 ] && echo ", lit override $LIT us")"
