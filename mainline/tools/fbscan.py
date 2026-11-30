# READ-ONLY map of the framebuffer carve-out 0x67000000..0x7e3fffff: per MiB, how many 4 KiB pages are not all zero
import mmap, os, sys
BASE, END = 0x67000000, 0x7e400000
f = os.open("/dev/mem", os.O_RDONLY | os.O_SYNC)
rows = []
for a in range(BASE, END, 1 << 20):
    m = mmap.mmap(f, 1 << 20, mmap.MAP_SHARED, mmap.PROT_READ, offset=a)
    data = m[:]; m.close()
    nz = sum(1 for p in range(0, 1 << 20, 4096) if data[p:p+4096].count(0) != 4096)
    # distinct non-zero bytes ratio of the first non-zero page, to tell pixels from noise
    rows.append((a, nz))
# run-length print
start = rows[0]; prev = rows[0]; run = []
def cls(n): return "ZERO" if n == 0 else ("FULL" if n == 256 else "PART")
cur = cls(rows[0][1]); s = rows[0][0]; tot = 0
for a, n in rows[1:] + [(END, -1)]:
    c = cls(n) if n >= 0 else None
    if c != cur:
        print("%#x-%#x %4d MiB %s" % (s, a, (a - s) >> 20, cur)); cur = c; s = a
print("total MiB scanned", len(rows), "nonzero MiB (any page nonzero):", sum(1 for _, n in rows if n), "nonzero pages:", sum(n for _, n in rows))
