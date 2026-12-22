# pad.sh right|left|up|down|a|b : one press on the Xbox controller node (found by name)
N=$(for e in /sys/class/input/event*; do [ "$(cat $e/device/name)" = "Xbox Wireless Controller" ] && basename $e; done)
D=/dev/input/$N
hat() { sendevent $D 3 $1 $2; sendevent $D 0 0 0; sleep 0.12; sendevent $D 3 $1 0; sendevent $D 0 0 0; }
key() { sendevent $D 1 $1 1; sendevent $D 0 0 0; sleep 0.12; sendevent $D 1 $1 0; sendevent $D 0 0 0; }
case $1 in right) hat 16 1;; left) hat 16 -1;; down) hat 17 1;; up) hat 17 -1;; a) key 304;; b) key 305;; esac
