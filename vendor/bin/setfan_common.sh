#!/system/bin/sh
# GammaOS RP Duo Lite Plus fan, shared by the setfan_*.sh scripts (sourced, not run).
# The fan is the gpio5_pwm driver at /sys/class/gpio5_pwm2: state 0/1, duty and speed (the
# tach in rpm). There is no period node; full speed is duty 30000, the stock firmware's
# maximum (RPSettings, the Duo fan class: 15000 quiet, 30000 max).
#
# Speeds are whole percentages of that maximum, 0 to 100. The user's two speeds are
# properties (defaults in build.prop):
#   persist.gammaos.fan_cool_pct   the Cool profile          (50, the stock quiet speed)
#   persist.gammaos.fan_max_pct    the Max profile           (100)
# and the Auto profile runs between them by temperature (see setfan_auto.sh).
#
# Measured from a standstill: 5 percent does not turn the fan, 10 gives 840 rpm, 20 1770,
# 30 2940, 40 4050, 50 5130, 100 about 9540. It starts by itself from 10 percent on, so
# there is no starting kick; anything from 1 to 9 runs as 10.
FAN=/sys/class/gpio5_pwm2
FAN_FULL=30000
FAN_LOWEST=10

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

fan_cool_pct() { fan_int persist.gammaos.fan_cool_pct 50 0 100; }
fan_max_pct() { fan_int persist.gammaos.fan_max_pct 100 0 100; }

# fan_plugged: a charger or a computer is on the USB port, straight from the kernel.
fan_plugged() { [ "$(cat /sys/class/power_supply/usb/online 2>/dev/null)" = 1 ]; }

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

# fan_write <percent>: exactly this speed. 0 stops the fan.
fan_write() {
  pct="$1"
  if [ "$pct" -le 0 ]; then
    echo 0 > "$FAN/state"
    return 0
  fi
  [ "$pct" -ge "$FAN_LOWEST" ] || pct=$FAN_LOWEST
  echo $(( FAN_FULL * pct / 100 )) > "$FAN/duty"
  echo 1 > "$FAN/state"
}
