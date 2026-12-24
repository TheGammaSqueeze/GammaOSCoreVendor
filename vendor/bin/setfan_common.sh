#!/system/bin/sh
# GammaOS RP Duo Lite fan, shared by the setfan_*.sh scripts (sourced, not run).
# The fan is a gpio5_pwm (TLMM gpio45 on the GP1 clock, gpio1 enable),
# /sys/class/gpio5_pwm2: state 0/1, duty and period in ns (period 50000 = 20 kHz).
#
# Speeds are whole percentages, 0 to 100, and map straight onto the duty: 0 is off, 100
# the full period. The user's two speeds are properties:
#   persist.gammaos.fan_cool_pct   the Cool profile          (default 25)
#   persist.gammaos.fan_max_pct    the Max profile           (default 100)
# and the Auto profile runs between them by temperature (see setfan_auto.sh).
FAN=/sys/class/gpio5_pwm2

# fan_int <property> <default> <low> <high>: the property as a whole number inside the
# range, or the default when it is unset or not a number.
fan_int() {
  v="$(getprop "$1" 2>/dev/null)"
  case "$v" in ''|*[!0-9]*) v="$2" ;; esac
  [ "${#v}" -le 3 ] || v="$2"
  [ "$v" -lt "$3" ] && v="$3"
  [ "$v" -gt "$4" ] && v="$4"
  echo "$v"
}

fan_cool_pct() { fan_int persist.gammaos.fan_cool_pct 25 0 100; }
fan_max_pct() { fan_int persist.gammaos.fan_max_pct 100 0 100; }

fan_period() {
  p="$(cat "$FAN/period" 2>/dev/null)"
  case "$p" in ''|*[!0-9]*) p=50000 ;; esac
  [ "$p" -gt 0 ] || p=50000
  echo "$p"
}

# fan_plugged: a charger or a computer is on the USB port, straight from the kernel (online
# reads 0 on a computer's port, present reads 1).
fan_plugged() {
  [ "$(cat /sys/class/power_supply/usb/present 2>/dev/null)" = 1 ] ||
    [ "$(cat /sys/class/power_supply/usb/online 2>/dev/null)" = 1 ]
}

# fan_set <percent>: the speed a fan mode asks for. While the console is plugged in the fan
# does not go below the Cool speed (see setfan_charge.sh).
fan_set() {
  ask="$1"
  if fan_plugged; then
    low="$(fan_cool_pct)"
    [ "$ask" -ge "$low" ] || ask="$low"
  fi
  fan_write "$ask"
}

# fan_write <percent>: exactly this speed. 0 stops the fan. A stopped fan asked for a low
# speed is started at 40 percent for a moment first: below about a quarter of the duty it
# keeps turning but does not always start.
fan_write() {
  pct="$1"
  period="$(fan_period)"
  if [ "$pct" -le 0 ]; then
    echo 0 > "$FAN/state"
    return 0
  fi
  if [ "$pct" -lt 40 ] && [ "$(cat "$FAN/state" 2>/dev/null)" != "1" ]; then
    echo $(( period * 40 / 100 )) > "$FAN/duty"
    echo 1 > "$FAN/state"
    sleep 0.3
  fi
  echo $(( period * pct / 100 )) > "$FAN/duty"
  echo 1 > "$FAN/state"
}
