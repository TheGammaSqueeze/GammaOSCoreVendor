#!/system/bin/sh
# RP Duo fan: full speed, the stock maximum (duty 30000).
# The fan is the gpio5_pwm driver at /sys/class/gpio5_pwm2: state 0/1, duty and speed (the
# tach in rpm). The stock firmware (RPSettings, the Duo fan class) runs duty 15000 to 30000:
# 15000 in its quiet mode and at the bottom of its smart curve, 30000 at full speed.
# Measured on the RP Duo: 10000 gives 3090 rpm, 15000 4770, 20000 6450, 30000 9540.
C=/sys/class/gpio5_pwm2
i=0
while [ $i -lt 10 ]; do
    echo 30000 > $C/duty
    echo 1 > $C/state
    i=$((i + 1))
    sleep 1
done
