# BGGR 10 bit (16 bit words) -> half resolution RGB PPM with black level 64, simple grey-world white balance, gamma
import struct, sys
raw = open(sys.argv[1], "rb").read(); W, H = 2312, 1732
rot = int(sys.argv[3]) if len(sys.argv) > 3 else 0
vals = struct.unpack("<%dH" % (W * H), raw[:W * H * 2])
w2, h2 = W // 2, H // 2
R = []; G = []; B = []
for y in range(h2):
    o0 = (2 * y) * W; o1 = o0 + W
    for x in range(w2):
        b = vals[o0 + 2 * x]; g1 = vals[o0 + 2 * x + 1]; g2 = vals[o1 + 2 * x]; r = vals[o1 + 2 * x + 1]
        B.append(max(b - 64, 0)); G.append(max((g1 + g2) / 2 - 64, 0)); R.append(max(r - 64, 0))
def mean(a): return sum(a) / len(a) or 1
mr, mg, mb = mean(R), mean(G), mean(B)
srt = sorted(G); hi = srt[int(len(srt) * 0.995)] or 1
sc = 1.0 / hi
print("means R %.1f G %.1f B %.1f, white point %.0f" % (mr, mg, mb, hi))
kr, kb = mg / mr, mg / mb
def px(v): return max(0, min(255, int(255 * (min(v * sc, 1.0) ** (1 / 2.2)))))
out = bytearray()
for i in range(w2 * h2):
    out += bytes((px(R[i] * kr), px(G[i]), px(B[i] * kb)))
open(sys.argv[2], "wb").write(b"P6\n%d %d\n255\n" % (w2, h2) + bytes(out))
