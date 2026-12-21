#!/system/bin/sh
# Changes running strobe settings live. Usage: sh bfi_set.sh key=value ...
# keys: level (0, 25, 50, 75 or 0..3; 0 stops BFI like bfi_stop.sh, a level with BFI stopped
# starts it), top bottom (0/1), top_lit_us bottom_lit_us (absolute override, 0 = level),
# top_offset_us bottom_offset_us, spin_us
D=/data/local/tmp; C=$D/rgdds_bfid.conf
running() { [ -f $D/bfid.pid ] && kill -0 $(cat $D/bfid.pid) 2>/dev/null; }
set_kv() { grep -v "^${1%%=*}=" $C > $C.new; echo "$1" >> $C.new; mv $C.new $C; }
first=1
for kv in "$@"; do
    k=${kv%%=*}; v=${kv#*=}
    if [ "$k" = level ]; then
        case $v in 0|off) exec sh $D/bfi_stop.sh ;; 1|25) v=1 ;; 2|50) v=2 ;; 3|75) v=3 ;;
            *) echo "level must be 0, 25, 50, 75 (or 1, 2, 3)"; exit 1 ;; esac
        running || exec sh $D/bfi_start.sh $v
        kv=level=$v
    fi
    running || { echo "BFI not running: sh bfi_start.sh [level]"; exit 1; }
    [ $first = 1 ] && { sleep 1; first=0; }   # bfid notices the change by the file time (1 s)
    set_kv "$kv"
done
cat $C | tr '\n' ' '; echo
