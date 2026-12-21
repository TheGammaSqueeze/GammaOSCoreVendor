#!/system/bin/sh
# GammaOS Anbernic RG DDS fan, shared by the setfan_*.sh scripts (sourced, not run).
# The fan is Anbernic's gpio_pwm driver at /sys/class/gpio_pwm: duty 0..255 (0 stops
# the fan, the driver raises 1..39 to 40 and reads 255 back as 252), speed is the
# tachometer in rpm, period 100000 and clk 25000 are left as the firmware sets them.
# Measured: duty 40 = 1860 rpm, 60 = 2790, 100 = 4440, 128 = 5610, 200 = 7620,
# 255 = 8820. From a stop the fan spins up at the duty 40 floor every time (about
# 1900 rpm within half a second), so unlike the RP Duo Lite no start kick is needed.
#
# Speeds are whole percentages, 0 to 100, of the full duty (as on the RP Duo Lite):
# 0 is off, 100 is duty 255, and anything up to 15 percent runs at the duty 40 floor.
# The user's two speeds are properties:
#   persist.gammaos.fan_cool_pct   the Cool profile          (default 25)
#   persist.gammaos.fan_max_pct    the Max profile           (default 100)
# and the Auto profile runs between them by temperature (see setfan_auto.sh).
FAN=/sys/class/gpio_pwm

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

# fan_set <percent>: 0 stops the fan, 1..100 sets that share of the full duty.
fan_set() {
  pct="$1"
  if [ "$pct" -le 0 ]; then
    echo 0 > "$FAN/duty"
    return 0
  fi
  [ "$pct" -gt 100 ] && pct=100
  d=$(( (pct * 255 + 50) / 100 ))
  [ "$d" -lt 40 ] && d=40
  echo "$d" > "$FAN/duty"
}
