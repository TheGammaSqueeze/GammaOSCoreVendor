#!/system/bin/sh
# GammaOS RP Duo Lite battery LED (the PMIC's red / green / blue LED under the hinge).
# Android's battery service drives it through the lights HAL, but it only sends changes:
# an LED that something else lit (the boot, the PMIC around sleep) stays lit until the
# next change of the charging state, which is how the LED was found shining with the
# charger unplugged. This puts it where it belongs, from init (see init.gammaos_led.rc)
# at boot, at every screen on and off and when the setting changes:
#   persist.gammaos.led_mode = charging   lit only while a charger is connected (default;
#                                         Android picks the colour by the charge level)
#                            = off        never lit
# Off is also handed to Android as its own battery light switch, so it does not relight
# the LED at the next plug.
MODE="$(getprop persist.gammaos.led_mode 2>/dev/null)"
case "$MODE" in off) ;; *) MODE=charging ;; esac
LEDS="/sys/class/leds/red /sys/class/leds/green /sys/class/leds/blue"

leds_off() {
  for l in $LEDS; do
    [ -w "$l/brightness" ] && echo 0 > "$l/brightness"
  done
}

enforce() {
  if [ "$MODE" = "off" ]; then leds_off; return; fi
  IFS= read -r st < /sys/class/power_supply/battery/status 2>/dev/null || st=""
  case "$st" in Charging|Full) ;; *) leds_off ;; esac
}

# Android's own switch follows the mode (only written when it differs).
if [ "$(getprop sys.boot_completed)" = "1" ]; then
  want=1; [ "$MODE" = "off" ] && want=0
  cur="$(settings --lineage get system battery_light_enabled 2>/dev/null)"
  case "$cur" in 0|1) ;; *) cur=1 ;; esac
  [ "$cur" = "$want" ] || settings --lineage put system battery_light_enabled "$want" >/dev/null 2>&1
fi

enforce
# Once more a moment later: the screen-off path and a resume write the LED after us.
sleep 2
enforce
