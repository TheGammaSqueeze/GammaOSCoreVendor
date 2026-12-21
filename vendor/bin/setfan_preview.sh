#!/system/bin/sh
# GammaOS Anbernic RG DDS fan, speed preview: while the home has one of its two fan speed rows
# selected, sys.gammaos.fan_preview is cool or max and the fan runs that speed, following
# the percentage as it is changed (read several times a second, so a change is heard at
# once). Ends when the property is anything else; init then starts the chosen mode again.
. /vendor/bin/setfan_common.sh
last=""
n=0
while true; do
  case "$(getprop sys.gammaos.fan_preview 2>/dev/null)" in
    cool) pct="$(fan_cool_pct)" ;;
    max) pct="$(fan_max_pct)" ;;
    *) exit 0 ;;
  esac
  # set on a change, and again about once a second in case something else wrote the fan
  if [ "$pct" != "$last" ] || [ "$n" -ge 8 ]; then
    fan_set "$pct"
    last="$pct"
    n=0
  fi
  n=$((n + 1))
  sleep 0.12
done
