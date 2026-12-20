#!/vendor/bin/sh
# Restore f0_cali_data from /mnt/vendor/persist into sysfs after reboot.

FILE=/mnt/vendor/persist/haptic/f0_cali
NODE=/sys/class/leds/aw_vibrator/f0_save
AUTO=/sys/class/leds/aw_vibrator/auto_boost

echo "haptic_f0_restore: start" > /dev/kmsg

i=0
while [ ! -e "$NODE" ] && [ "$i" -lt 50 ]; do
    sleep 0.2
    i=$((i + 1))
done

if [ ! -e "$NODE" ]; then
    echo "haptic_f0_restore: node missing, abort" > /dev/kmsg
    exit 1
fi

if [ ! -f "$FILE" ]; then
    echo "haptic_f0_restore: no persist file, skip" > /dev/kmsg
    exit 0
fi

val=$(cat "$FILE" 2>/dev/null | tr -d '\r\n ')
if [ -z "$val" ]; then
    echo "haptic_f0_restore: empty $FILE" > /dev/kmsg
    exit 1
fi

[ -e "$AUTO" ] && echo 1 > "$AUTO" 2>/dev/null
echo "$val" > "$NODE"
echo "haptic_f0_restore: wrote $val from $FILE" > /dev/kmsg
exit 0
