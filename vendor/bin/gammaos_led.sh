#!/system/bin/sh
# GammaOS Retroid Pocket Duo Lite Plus battery LED (the PMIC's red / green / blue LED).
#
# The LED is lit only while a charger is connected: orange while charging, green once the
# battery is full, dark on battery. Nothing else lights it: the vendor sets
# ro.vendor.gammaos.status_led_owned, so the framework keeps its own lights (battery,
# notification and the button light it turns on at every press) away from the lights HAL,
# which would put every one of them on this LED at full brightness.
#
# init runs this (init.gammaos_led.rc) at boot, when the charger is plugged or unplugged,
# when the charge state changes, at every screen on and off and when the setting changes:
#   persist.gammaos.led_mode = charging   lit while plugged in (default, also when empty)
#                            = off        never lit
#
# Each run looks at everything afresh, twice, and exits: nothing stays running. Runs may
# overlap (a plug event and a screen event together); every pass applies the state of that
# moment, so the last one to finish is right.

LED=/sys/class/leds
PSY=/sys/class/power_supply

# Colour levels out of 255. The LED is bright and sits next to the player's eyes, so they are
# low; orange is red with a little green.
ORANGE_R=40
ORANGE_G=8
FULL_G=30

# set_led <name> <level>: written only on a change; a trigger left by anyone else is cleared
# first so the level sticks.
set_led() {
  [ -w "$LED/$1/brightness" ] || return 0
  case "$(cat "$LED/$1/trigger" 2>/dev/null)" in
    *"[none]"*|"") ;;
    *) echo none > "$LED/$1/trigger" ;;
  esac
  [ "$(cat "$LED/$1/brightness" 2>/dev/null)" = "$2" ] || echo "$2" > "$LED/$1/brightness"
}

# External power: a supply that is not the battery reports online, or a USB supply reports
# present (on a PC port the Duo Lite's usb supply keeps online at 0 while present is 1). The
# same rule as the battery icon of the home and the emulators (NanoBattery.h).
plugged() {
  for p in "$PSY"/*; do
    t="$(cat "$p/type" 2>/dev/null)"
    [ "$t" = "Battery" ] && continue
    [ "$(cat "$p/online" 2>/dev/null)" = "1" ] && return 0
    case "$t" in USB*) [ "$(cat "$p/present" 2>/dev/null)" = "1" ] && return 0 ;; esac
    [ "${p##*/}" = "usb" ] && [ "$(cat "$p/present" 2>/dev/null)" = "1" ] && return 0
  done
  return 1
}

apply() {
  r=0; g=0
  case "$(getprop persist.gammaos.led_mode)" in
    off|false|0) ;;
    *)
      st="$(cat "$PSY/battery/status" 2>/dev/null)"
      # charging is charging whatever the supplies say; full and the rest count on external power
      if [ "$st" = "Charging" ]; then r=$ORANGE_R; g=$ORANGE_G
      elif plugged; then
        if [ "$st" = "Full" ]; then g=$FULL_G
        else r=$ORANGE_R; g=$ORANGE_G
        fi
      fi ;;
  esac
  set_led red "$r"
  set_led green "$g"
  set_led blue 0
}

# Unplugged with the screen off, the console could suspend between the two passes and keep the
# LED lit until the next wake. The lock runs out by itself: with overlapping runs, one run
# letting go early would take it from the other.
echo "gammaos_led 4000000000" > /sys/power/wake_lock 2>/dev/null

apply
# Once more a moment later: the supply's online and status flags settle after a plug event, and
# some chargers drop out for a moment while they negotiate.
sleep 2
apply
