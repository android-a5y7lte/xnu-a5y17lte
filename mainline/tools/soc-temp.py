#!/usr/bin/python3
# Prints the SoC temperature in degrees C from the TMU (CURRENT_TEMP, one-point trim like the vendor driver); needs root.
import mmap, os, struct
fd = os.open("/dev/mem", os.O_RDONLY | os.O_SYNC)
m = mmap.mmap(fd, 0x1000, mmap.MAP_SHARED, mmap.PROT_READ, offset=0x10130000)
trim = struct.unpack_from("<I", m, 0)[0]
t25 = (trim & 0x1ff) or 50
t = (struct.unpack_from("<I", m, 0x40)[0] & 0x1ff) - t25 + 25
if ((trim >> 18) & 7) == 0:
    t += t // 8
print(t)
