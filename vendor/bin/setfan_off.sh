#!/system/bin/sh
# GammaOS Anbernic RG DDS fan off, written a few times to outlast a late writer.
i=0
while [ $i -lt 10 ]; do
    echo 0 > /sys/class/gpio_pwm/duty
    i=$((i + 1))
    sleep 0.5
done
