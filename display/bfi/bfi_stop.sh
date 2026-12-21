#!/system/bin/sh
# Stops the strobe, puts both channels back from the driver's current pwm state, nudges each
# panel's brightness by one and back (rewriting the same value is a no-op in the display driver),
# verifies through the module's register read that every driver-on channel is lit, then unloads.
# Never cycles the screen. actual_brightness reads 0 on this kernel and is not used.
D=/data/local/tmp; S=/sys/kernel/rgdds_bfi
if [ -f $D/bfid.pid ]; then
    P=$(cat $D/bfid.pid)
    kill $P 2>/dev/null
    i=0; while kill -0 $P 2>/dev/null && [ $i -lt 20 ]; do sleep 0.1; i=$((i+1)); done
    rm -f $D/bfid.pid
fi
[ -d $S ] || insmod $D/rgdds_bfi.ko || { echo "FAIL: cannot load the module for the check"; exit 1; }
echo 0 > $S/enable   # restore() from the current pwm state when it was on
for b in /sys/class/backlight/panel0-backlight /sys/class/backlight/panel1-backlight; do
    v=$(cat $b/brightness)
    if [ "$v" -gt 1 ]; then n=$((v - 1)); else n=$((v + 1)); fi
    [ "$v" -gt 0 ] && { echo $n > $b/brightness; sleep 0.1; echo $v > $b/brightness; }
done
sleep 0.2
# status line: "<name> 0x<base> ... en <0|1> ... regs r41 r42 r43 r44(lsb) r45(msb) r46(enable) r47"
cat $S/status | while read name base rest; do
    case $name in top|bottom) ;; *) continue ;; esac
    en=$(echo "$rest" | sed 's/.* en \([01]\) .*/\1/')
    duty=$(echo "$rest" | sed 's/.* duty \([0-9]*\)\/.*/\1/')
    set -- $(echo "$rest" | sed 's/.* regs //')
    lsb=$4; msb=$5; enr=$6
    val=$(( (0x$msb << 8) | 0x$lsb ))
    if [ "$en" = 1 ] && [ "$duty" != 0 ]; then
        if [ $(( 0x$enr & 0x80 )) -ne 0 ] && [ $val -gt 0 ]; then
            echo "$name OK lit: enable 0x$enr value $val"
        else
            echo "$name FAIL: driver on but enable 0x$enr value $val"; echo fail > $D/bfi_stop.fail
        fi
    else
        echo "$name driver off (en $en duty $duty): enable 0x$enr value $val"
    fi
done
if [ -f $D/bfi_stop.fail ]; then
    rm -f $D/bfi_stop.fail
    echo "FAIL: module left loaded for inspection"; exit 1
fi
rmmod rgdds_bfi
echo "stopped; module loaded: $([ -d $S ] && echo yes || echo no); bfid running: $(ps -A | grep -c ' bfid$')"
