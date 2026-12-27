#!/system/bin/sh
# GammaOS Anbernic RG DDS LEDs: the power LED (this script) next to Android's battery light
# (the charger LED).
#
# Nodes, mapped on the console by eye: red and green are the pmxr2230 LPG channels
# (max_brightness 255) and light the BOTTOM LED (red, green, or orange with both). The
# node named blue is a plain GPIO LED (gpio-leds, gpio4, max_brightness 1, on or off
# only) and lights the TOP LED, which is orange and cannot be dimmed. The bottom LED is
# the power LED (green normally, red on a low battery) and the top LED is the charger
# LED.
#
# Rules:
#   power LED    on only while the screen is on: green, or red when the battery is at
#                LOW_PCT or below (15 percent; Android's own low warning is 20 and nano's
#                warnings are at 5 and 2, 15 sits between "getting low" and "warned").
#   charger LED  not this script: Android's battery light, through the GammaOS lights HAL
#                (/vendor/bin/hw/gammaos.lights-service, source in hal/lights), which offers
#                only the battery light and puts it on the top LED alone. On, off when full
#                and the low battery pulse are in Settings (Battery light). The Battery LED
#                switch (persist.gammaos.led_mode, off) keeps it dark; that HAL reads it.
#   the power LED at BRIGHT of 255 (5, about 2 percent: 26 was too bright on the
#   console, and the driver limits the red channel to 5 whatever is written, so green
#   and red match).
#
# The low battery pulse defaults to off (it would blink the charger LED on battery, where the
# power LED already shows red); it is only written while it has never been set.
#
# init runs this with exec_background on boot and on screen on and off (init.gammaos_led.rc).
# Each run claims sys.gammaos.led_owner and applies the rules. With the screen on it stays and
# re-checks every 30 s (battery level for red); with the screen off it sets the power LED off
# and exits, so nothing runs or wakes the SoC during the ultra low power sleep. An older run
# exits at its next pass.
#
# Test overrides (environment, never used by init): LED_TEST_CAPACITY, LED_TEST_SCREEN
# (on or off), LED_ONCE=1 (apply once and exit).
LED=/sys/class/leds
PSY=/sys/class/power_supply
POWER_OK=$LED/green
POWER_LOW=$LED/red
LOW_PCT=15
BRIGHT=5

GEN="$$"
setprop sys.gammaos.led_owner "$GEN"

# level <led dir>: BRIGHT, or the LED's maximum when that is lower.
level() {
  m="$(cat "$1/max_brightness" 2>/dev/null)"
  case "$m" in ''|*[!0-9]*) m=1 ;; esac
  [ "$m" -lt "$BRIGHT" ] && echo "$m" || echo "$BRIGHT"
}

# set_led <led dir> <brightness>: only written on a change; a trigger left by anyone else
# is cleared first so the value sticks.
set_led() {
  [ -w "$1/brightness" ] || return 0
  case "$(cat "$1/trigger" 2>/dev/null)" in *"[none]"*|"") ;; *) echo none > "$1/trigger" ;; esac
  [ "$(cat "$1/brightness" 2>/dev/null)" = "$2" ] || echo "$2" > "$1/brightness"
}

screen() { echo "${LED_TEST_SCREEN:-$(getprop sys.screen.state)}"; }
capacity() {
  c="${LED_TEST_CAPACITY:-$(cat $PSY/battery/capacity 2>/dev/null)}"
  case "$c" in ''|*[!0-9]*) c=100 ;; esac      # unknown never shows red
  echo "$c"
}
apply() {
  if [ "$(screen)" = "on" ]; then
    if [ "$(capacity)" -le "$LOW_PCT" ]; then
      set_led "$POWER_OK" 0; set_led "$POWER_LOW" "$(level $POWER_LOW)"
    else
      set_led "$POWER_LOW" 0; set_led "$POWER_OK" "$(level $POWER_OK)"
    fi
  else
    set_led "$POWER_OK" 0; set_led "$POWER_LOW" 0
  fi
}

# The low battery pulse off unless the player has set it.
if [ "$(getprop sys.boot_completed)" = "1" ] && [ -z "$LED_ONCE" ]; then
  [ "$(settings --lineage get system battery_light_pulse 2>/dev/null)" = "null" ] &&
    settings --lineage put system battery_light_pulse 0 >/dev/null 2>&1
fi

apply
[ -n "$LED_ONCE" ] && exit 0
# Once more a moment later: the framework's own reaction to the same screen change can land
# after this run.
sleep 2
[ "$(getprop sys.gammaos.led_owner)" = "$GEN" ] || exit 0
apply
while :; do
  [ "$(screen)" = "on" ] || exit 0
  sleep 30
  [ "$(getprop sys.gammaos.led_owner)" = "$GEN" ] || exit 0
  apply
done
