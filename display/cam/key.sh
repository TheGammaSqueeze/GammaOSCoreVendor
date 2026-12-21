# key.sh <device name> <code>: one press on the input node with that name
N=$(for e in /sys/class/input/event*; do [ "$(cat $e/device/name)" = "$1" ] && basename $e; done | head -1)
[ -n "$N" ] || { echo "no device $1"; exit 1; }
D=/dev/input/$N
sendevent $D 1 $2 1; sendevent $D 0 0 0; sleep 0.15; sendevent $D 1 $2 0; sendevent $D 0 0 0
echo "pressed $2 on $N ($1)"
