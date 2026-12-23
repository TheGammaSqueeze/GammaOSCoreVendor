#!/system/bin/sh
# GammaOS RP Duo Lite battery LED (the PMIC's red / green / blue LED under the hinge).
# The LED is lit only while a charger is connected: orange while charging, green once the
# battery is full, off on battery. Nothing else lights it: the vendor sets
# ro.vendor.gammaos.status_led_owned, so the framework never sends its battery, notification
# or attention lights to the lights HAL.
# init runs this (init.gammaos_led.rc) at boot, when the charger is plugged or unplugged,
# when the charge state changes, at every screen on and off and when the setting changes:
#   persist.gammaos.led_mode = charging   lit while plugged in (default)
#                            = off        never lit
MODE="$(getprop persist.gammaos.led_mode 2>/dev/null)"
case "$MODE" in off) ;; *) MODE=charging ;; esac

# Colour levels out of 255. Orange is red with a little green.
ORANGE_R=255; ORANGE_G=40
FULL_G=255

led_write() {
  [ -w "/sys/class/leds/$1/brightness" ] && echo "$2" > "/sys/class/leds/$1/brightness"
}

set_leds() {
  led_write red "$1"; led_write green "$2"; led_write blue 0
}

# A charger is connected when any external supply reports online (USB, USB PD, mains).
plugged() {
  for p in /sys/class/power_supply/*; do
    [ "$(cat "$p/type" 2>/dev/null)" = "Battery" ] && continue
    [ -r "$p/online" ] || continue
    IFS= read -r on < "$p/online" || continue
    [ "$on" = "1" ] && return 0
  done
  return 1
}

enforce() {
  if [ "$MODE" = "off" ] || ! plugged; then set_leds 0 0; return; fi
  st=""; [ -r /sys/class/power_supply/battery/status ] &&
    IFS= read -r st < /sys/class/power_supply/battery/status
  if [ "$st" = "Full" ]; then set_leds 0 "$FULL_G"
  else set_leds "$ORANGE_R" "$ORANGE_G"
  fi
}

enforce
# Once more a moment later: the supply's online and status flags settle after a plug event.
sleep 2
enforce
