#!/vendor/bin/sh
# Fixed 4G file swap, same model as comparison (dd/mkswap/swapon, no reboot).
# Path is /data/vendor/swap/swapfile so vendor SELinux can own it.
# Toggle: persist.sys.vmenable=true|false (applied immediately via init).

SWAPFILE="/data/vendor/swap/swapfile"
SWAPDIR="/data/vendor/swap"
# 4GiB
SWAP_SIZE_BYTES=4294967296
SWAP_COUNT_MB=4096

log() {
	echo "vm_swap: $*" > /dev/kmsg
}

swap_active() {
	grep -q "$SWAPFILE" /proc/swaps 2>/dev/null
}

file_size() {
	if [ -f "$SWAPFILE" ]; then
		stat -c %s "$SWAPFILE" 2>/dev/null
	else
		echo 0
	fi
}

create_swapfile() {
	mkdir -p "$SWAPDIR" || {
		log "mkdir failed $SWAPDIR"
		return 1
	}

	cur=$(file_size)
	if [ "$cur" = "$SWAP_SIZE_BYTES" ]; then
		log "reuse existing 4G $SWAPFILE"
		return 0
	fi

	if swap_active; then
		swapoff "$SWAPFILE" || true
	fi
	rm -f "$SWAPFILE"

	# Do not call df/awk here. df walks every mount and awk is vendor_file,
	# both of which are denied for vendor_qti_init_shell on user builds.
	# fallocate/dd below fail cleanly if /data is full.
	log "creating 4G swap file"
	if fallocate -l "$SWAP_SIZE_BYTES" "$SWAPFILE"; then
		log "fallocate ok"
	else
		log "fallocate failed, dd 4G"
		dd if=/dev/zero of="$SWAPFILE" bs=1M count=$SWAP_COUNT_MB || {
			log "dd failed"
			rm -f "$SWAPFILE"
			return 1
		}
	fi
	chmod 600 "$SWAPFILE" || true
	mkswap "$SWAPFILE" || {
		log "mkswap failed"
		rm -f "$SWAPFILE"
		return 1
	}
	return 0
}

enable_swap() {
	create_swapfile || return 1
	if swap_active; then
		log "already enabled"
		return 0
	fi
	# Priority 0: lower than zram (32758), same as comparison /data/swap.img
	swapon "$SWAPFILE" -p 0 || {
		log "swapon failed, retry mkswap"
		mkswap "$SWAPFILE" || return 1
		swapon "$SWAPFILE" -p 0 || {
			log "swapon failed"
			return 1
		}
	}
	log "enabled 4G $SWAPFILE"
}

disable_swap() {
	if swap_active; then
		swapoff "$SWAPFILE" || {
			log "swapoff failed"
			return 1
		}
		log "disabled $SWAPFILE"
	else
		log "already disabled"
	fi
}

enable="$1"
if [ -z "$enable" ]; then
	enable=$(getprop persist.sys.vmenable)
fi
if [ -z "$enable" ]; then
	enable="false"
fi

log "persist.sys.vmenable=$enable"
if [ "$enable" = "true" ] || [ "$enable" = "1" ]; then
	enable_swap
else
	disable_swap
fi
