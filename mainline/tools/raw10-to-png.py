import struct, sys, zlib
raw = open(sys.argv[1], "rb").read(); W, H = 2312, 1732; step = 4
vals = struct.unpack("<%dH" % (W * H), raw[:W * H * 2])
mx = max(vals); mn = min(vals)
# average each 4x4 block (all Bayer colours mixed = luminance-ish), stretch to 8 bit between the 1st and 99.5th percentile
rows = []
for y in range(0, H - step + 1, step):
    r = []
    for x in range(0, W - step + 1, step):
        s = 0
        for dy in range(step):
            o = (y + dy) * W + x
            s += sum(vals[o:o + step])
        r.append(s / (step * step))
    rows.append(r)
flat = sorted(v for r in rows for v in r)
lo = flat[int(len(flat) * 0.01)]; hi = flat[int(len(flat) * 0.995)]
print("min %d max %d mean %.1f block lo %.1f hi %.1f" % (mn, mx, sum(vals[::997]) / len(vals[::997]), lo, hi))
def px(v): return max(0, min(255, int((v - lo) / max(hi - lo, 1) * 255)))
png = b"".join(b"\x00" + bytes(px(v) for v in r) for r in rows)
def chunk(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
out = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", len(rows[0]), len(rows), 8, 0, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(png)) + chunk(b"IEND", b"")
open(sys.argv[2], "wb").write(out)
