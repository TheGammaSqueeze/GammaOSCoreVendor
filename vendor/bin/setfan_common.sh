#!/vendor/bin/sh
# GammaOS TrimUI Brick Pro U fan, shared by the setfan_*.sh scripts (sourced,
# not run). The fan is the kernel pwm-fan (soc:pwm_fan, PWM from the PM6150L)
# with its supply switched by MAIN_FAN_EN in /sys/class/led_switch/ledswitch:
#   pwm1          duty 0..255 (hwmon, number found at run time)
#   MAIN_FAN_EN   1 powers the fan, 0 cuts it (the fan is off at 0 whatever pwm1 says)
# (SUB_FAN_EN, despite its name, powers the shoulder LEDs; gammargb owns it.)
#
# Speeds are whole percentages, 0 to 100, mapped straight onto the duty: 0 is
# off, 100 full speed. The user's two speeds are properties:
#   persist.gammaos.fan_cool_pct   the Cool profile          (default 25)
#   persist.gammaos.fan_max_pct    the Max profile           (default 100)
# and the Auto profile runs between them by temperature (see setfan_auto.sh).
FAN_EN=/sys/class/led_switch/ledswitch/MAIN_FAN_EN
FAN_PWM=""
for h in /sys/devices/platform/soc/soc:pwm_fan/hwmon/hwmon*; do
    [ -w "$h/pwm1" ] && FAN_PWM="$h/pwm1" && break
done

# fan_int <property> <default> <low> <high>: the property as a whole number
# inside the range, or the default when it is unset or not a number.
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

fan_running() {
  [ "$(cat "$FAN_EN" 2>/dev/null | tr -cd '0-9' | tail -c 1)" = "1" ] &&
  [ "$(cat "$FAN_PWM" 2>/dev/null)" -gt 0 ] 2>/dev/null
}

# fan_set <percent>: 0 stops the fan and cuts its supply. A stopped fan asked
# for a low speed is started at 40 percent for a moment first: small fans keep
# turning at a low duty but do not always start from rest there.
fan_set() {
  pct="$1"
  [ -n "$FAN_PWM" ] || return 1
  if [ "$pct" -le 0 ]; then
    echo 0 > "$FAN_PWM"
    echo 0 > "$FAN_EN"
    return 0
  fi
  if [ "$pct" -lt 40 ] && ! fan_running; then
    echo 1 > "$FAN_EN"
    echo $(( 255 * 40 / 100 )) > "$FAN_PWM"
    sleep 0.3
  fi
  echo 1 > "$FAN_EN"
  echo $(( (255 * pct + 50) / 100 )) > "$FAN_PWM"
}
