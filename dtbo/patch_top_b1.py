# Sets the vtdr6130 (top panel) DDIC frame timing in every dtbo entry: page
# 0x10 register B1, one group per refresh mode,
#   <clocks per line:16> <vbp:16> <vfp:16> 00
# 120 Hz group 534/20/28 -> 534/20/24, 60 Hz group 534/20/2000 -> 534/20/1984:
# the line keeps its stock length, and each front porch is the multiple of 4
# nearest to where the top runs at the bottom panel's rate on the console the
# centres were measured on (panelsync then holds the lock from there, in steps
# of 4). An odd line length or a line count that is not a multiple of 4 gives
# the panel's two halves different tints on some consoles. Same length, patched
# in place.
import sys
src, dst = sys.argv[1], sys.argv[2]
old = bytes.fromhex('b10216001400 1c00 0216001407d000 0216001400 1000'.replace(' ', ''))
new = bytes.fromhex('b10216001400 1800 0216001407c000 0216001400 1000'.replace(' ', ''))
b = open(src, 'rb').read()
print('occurrences', b.count(old))
open(dst, 'wb').write(b.replace(old, new))
