#!/system/bin/sh
# GammaOS Anbernic RG DDS LEDs: the power LED and the charger LED.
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
#   charger LED  on only while a charger is connected and the battery is not full
#                (status Full, or 100 percent: this charger firmware keeps reporting
#                Charging at 100 percent while it tops up).
#   the power LED at BRIGHT of 255 (5, about 2 percent: 26 was too bright on the
#   console, and the driver limits the red channel to 5 whatever is written, so green
#   and red match). The charger LED cannot dim, so it is just on.
#
# Android's battery light (the QTI lights HAL, driven by BatteryService) wrote red on a low
# battery over these same nodes, so it is switched off here (battery_light_enabled=0, and
# the notification pulse, written only when they differ) and this script owns the LEDs.
#
# init runs this with exec_background on boot, screen on and off, and every plug change
# (init.gammaos_led.rc). Each run claims sys.gammaos.led_owner and applies the rules. It
# then stays only while it has something to follow: with the screen on it re-checks every
# 30 s (battery level for red), with the screen off and a charger in every 60 s (for full).
# With the screen off and no charger it sets everything off and exits, so nothing runs or
# wakes the SoC during the ultra low power sleep. An older run exits at its next pass.
#
# Test overrides (environment, never used by init): LED_TEST_CAPACITY, LED_TEST_STATUS,
# LED_TEST_ONLINE (1 or 0), LED_TEST_SCREEN (on or off), LED_ONCE=1 (apply once and exit).
LED=/sys/class/leds
PSY=/sys/class/power_supply
POWER_OK=$LED/green
POWER_LOW=$LED/red
CHARGE=$LED/blue
LOW_PCT=15
BRIGHT=5

GEN="$$"
setprop sys.gammaos.led_owner "$GEN"

# level <led dir>: BRIGHT, or the LED's maximum when that is lower (the on/off charger
# LED, max 1).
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
status() { echo "${LED_TEST_STATUS:-$(cat $PSY/battery/status 2>/dev/null)}"; }
# Any external supply online (usb carries both the PC port and a wall charger here), or
# BatteryService's plug state when the supply has not been read yet.
charger_in() {
  [ -n "$LED_TEST_ONLINE" ] && { [ "$LED_TEST_ONLINE" = 1 ]; return; }
  for o in $PSY/usb/online $PSY/wireless/online; do
    [ "$(cat "$o" 2>/dev/null)" = 1 ] && return 0
  done
  case "$(getprop debug.tracing.plug_type)" in ""|0) return 1 ;; esac
  return 0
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
  if charger_in && [ "$(status)" != "Full" ] && [ "$(capacity)" -lt 100 ]; then
    set_led "$CHARGE" "$(level $CHARGE)"
  else
    set_led "$CHARGE" 0
  fi
}

# Android's battery light and notification pulse off, so they do not relight the LEDs.
if [ "$(getprop sys.boot_completed)" = "1" ] && [ -z "$LED_ONCE" ]; then
  [ "$(settings --lineage get system battery_light_enabled 2>/dev/null)" = "0" ] ||
    settings --lineage put system battery_light_enabled 0 >/dev/null 2>&1
  [ "$(settings get system notification_light_pulse 2>/dev/null)" = "0" ] ||
    settings put system notification_light_pulse 0 >/dev/null 2>&1
fi

apply
[ -n "$LED_ONCE" ] && exit 0
# Once more a moment later: the framework's own reaction to the same plug or screen change
# can land after this run.
sleep 2
[ "$(getprop sys.gammaos.led_owner)" = "$GEN" ] || exit 0
apply
while :; do
  if [ "$(screen)" = "on" ]; then
    sleep 30
  elif charger_in; then
    sleep 60
  else
    exit 0
  fi
  [ "$(getprop sys.gammaos.led_owner)" = "$GEN" ] || exit 0
  apply
done
