#!/system/bin/sh
# nvreg.sh <page> r <reg> [reg...]          read NV3051F manufacturer registers on the TOP panel (DSI-1)
# nvreg.sh <page> w <reg> <val> [<reg> <val>...]   write them (runtime only, panel re-init restores)
# Always returns to page 00 afterwards.
T=/sys/kernel/debug/dri/0/DSI-1
tx() { echo "0x15 0x01 0x00 0x00 0x00 0x00 0x02 0x$1 0x$2" > $T/tx_cmd || echo "tx fail $1 $2"; }
page() { tx FF 30; tx FF 52; tx FF $1; }
P=$1; M=$2; shift 2
page $P
if [ "$M" = r ]; then
  for r in "$@"; do echo "0x01 0x06 0x01 0x00 0x01 0x00 0x00 0x01 0x$r" > $T/rx_cmd; echo "p$P $r = $(cat $T/rx_cmd)"; done
else
  while [ $# -ge 2 ]; do tx $1 $2; echo "p$P $1 <- $2"; shift 2; done
fi
page 00
