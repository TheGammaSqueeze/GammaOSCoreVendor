#!/vendor/bin/sh
# Offcharge LED: level < 90 -> blue; level >= 90 or status Full -> blue+green.
# Green on-level is 50. Blue stays 255. Red is kept off.
# Do not light while capacity is unknown/0-transient (avoids a false first color).
# Charger must be online; unplug turns LEDs off immediately (do not wait for power-off).

klog() {
    # <4> so UART console (often quiet below warning) still shows this.
    echo "<4>offcharge_led: $*" > /dev/kmsg
}

klog "start pid=$$"

RED=/sys/class/leds/red/brightness
GREEN=/sys/class/leds/green/brightness
BLUE=/sys/class/leds/blue/brightness
WAKE_LOCK=/sys/power/wake_lock
WAKE_UNLOCK=/sys/power/wake_unlock

# Screen-off offcharge autosuspend freezes this poller. Hold a wakelock as soon
# as VBUS looks gone so the brightness write finishes before the AP sleeps again.
wake_held=0
hold_wake() {
    echo offcharge_led > "$WAKE_LOCK" 2>/dev/null
    wake_held=1
}

drop_wake() {
    if [ "$wake_held" = 1 ]; then
        echo offcharge_led > "$WAKE_UNLOCK" 2>/dev/null
        wake_held=0
    fi
}

for t in /sys/class/leds/red/trigger /sys/class/leds/green/trigger /sys/class/leds/blue/trigger; do
    echo none > "$t" 2>/dev/null
done

leds_off() {
    echo 0 > "$RED" 2>/dev/null
    echo 0 > "$GREEN" 2>/dev/null
    echo 0 > "$BLUE" 2>/dev/null
}

# Short poll so unplug is seen before healthd's ~10s shutdown.
# toybox sleep accepts fractions; fall back to 1s.
poll_sleep() {
    sleep 0.2 2>/dev/null || sleep 1
}

# Same idea as healthd ChargerIsOnline(): any non-Battery psy with online=1.
is_charger_online() {
    for f in /sys/class/power_supply/*/online; do
        [ -r "$f" ] || continue
        typ=`cat "${f%/online}/type" 2>/dev/null`
        case "$typ" in
            Battery|"") continue ;;
        esac
        v=`cat "$f" 2>/dev/null`
        if [ "$v" = "1" ]; then
            return 0
        fi
    done
    return 1
}

get_level() {
    for f in /sys/class/power_supply/battery/capacity \
             /sys/class/power_supply/bms/capacity; do
        if [ -r "$f" ]; then
            v=`cat "$f" 2>/dev/null`
            if [ -n "$v" ] && [ "$v" -ge 0 ] 2>/dev/null && [ "$v" -le 100 ] 2>/dev/null; then
                echo "$v"
                return 0
            fi
        fi
    done
    echo ""
    return 1
}

is_full() {
    for f in /sys/class/power_supply/battery/status \
             /sys/class/power_supply/bms/status; do
        if [ -r "$f" ]; then
            s=`cat "$f" 2>/dev/null`
            if [ "$s" = "Full" ]; then
                return 0
            fi
        fi
    done
    return 1
}

# If init kills us on shutdown, still drop the LEDs.
trap 'leds_off; drop_wake; klog "exit, LEDs off"' EXIT HUP INT TERM

# Wait until capacity is readable. Keep LEDs dark — never assume 0 → red.
wait_n=0
while true; do
    if ! is_charger_online; then
        leds_off
        klog "charger offline while waiting capacity, LEDs off"
        break
    fi
    level=`get_level`
    if [ -n "$level" ]; then
        # BMS often reports 0 briefly at start; re-sample before accepting 0.
        if [ "$level" -eq 0 ]; then
            sleep 1
            level2=`get_level`
            if [ -n "$level2" ] && [ "$level2" -ne 0 ]; then
                level=$level2
                break
            fi
            wait_n=`expr $wait_n + 1`
            if [ "$wait_n" -lt 10 ]; then
                klog "capacity=0 transient, wait"
                continue
            fi
        fi
        break
    fi
    wait_n=`expr $wait_n + 1`
    if [ "$wait_n" -ge 60 ]; then
        klog "capacity timeout, leave LEDs off"
        # Keep waiting in main loop; do not paint red on unknown.
        break
    fi
    klog "wait capacity ($wait_n)"
    sleep 1
done

last=-1
while true; do
    if [ ! -e "$BLUE" ]; then
        klog "wait blue node"
        sleep 1
        continue
    fi

    # Unplug: turn LEDs off now. Do not keep red/green from leftover capacity
    # (level stays e.g. 100 until healthd reboots RB_POWER_OFF ~10s later).
    if ! is_charger_online; then
        # Take the lock before the confirm sleep. A 50ms USB wakeup otherwise
        # freezes us again and the LED write never happens until power key.
        hold_wake
        if [ "$last" != "off" ]; then
            # ~200ms confirm; USB insert can glitch online=0 briefly.
            poll_sleep
            if is_charger_online; then
                drop_wake
                continue
            fi
            leds_off
            klog "charger offline, LEDs off"
            last=off
        fi
        poll_sleep
        continue
    fi
    drop_wake

    level=`get_level`
    if [ -z "$level" ]; then
        # Unknown: do not change LED (avoid false red)
        klog "capacity unreadable, hold"
        sleep 2
        continue
    fi

    # Ignore single-sample 0 right after a known non-zero (BMS glitch)
    if [ "$level" -eq 0 ] && [ "$last" = "90" ]; then
        sleep 1
        level2=`get_level`
        if [ -n "$level2" ] && [ "$level2" -ge 90 ]; then
            level=$level2
        elif [ -n "$level2" ]; then
            level=$level2
        fi
    fi

    echo 0 > "$RED" 2>/dev/null
    if is_full || [ "$level" -ge 90 ]; then
        echo 10 > "$GREEN" 2>/dev/null
        echo 255 > "$BLUE" 2>/dev/null
        cur=90
    else
        echo 0 > "$GREEN" 2>/dev/null
        echo 255 > "$BLUE" 2>/dev/null
        cur=0
    fi

    if [ "$cur" != "$last" ]; then
        st=`cat /sys/class/power_supply/battery/status 2>/dev/null`
        klog "level=${level} status=${st} mode=${cur}"
        last=$cur
    fi
    poll_sleep
done
