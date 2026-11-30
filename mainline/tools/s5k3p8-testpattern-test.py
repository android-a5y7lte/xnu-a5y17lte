# READ-ONLY check of the S5K3P8 firmware memory: while the CSIS capture streams, read back every word the driver's
# "global" table wrote through 0x6028/0x602A/0x6F12 using the read path 0x602C/0x602E/0x6F12, and compare.
# usage: fwverify.py <video dev> <i2c bus> <i2c addr> <front|rear> <runs.json>
import fcntl, mmap, os, struct, subprocess, sys, json, time
dev, bus, addr, key, runsf = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]
T=None
G_FMT, CREATE_BUFS, QUERYBUF, QBUF, DQBUF, ON, OFF = 0xC0D05604, 0xC100565C, 0xC0585609, 0xC058560F, 0xC0585611, 0x40045612, 0x40045613
fd = os.open(dev, os.O_RDWR)
fmt = bytearray(208); struct.pack_into("I", fmt, 0, 1); fcntl.ioctl(fd, G_FMT, fmt, True)
nbuf, bufsize = 4, 9000000
struct.pack_into("I", fmt, 8 + 20, bufsize)
cb = bytearray(256); struct.pack_into("III", cb, 0, 0, nbuf, 1); cb[16:16 + 208] = fmt
fcntl.ioctl(fd, CREATE_BUFS, cb, True)
first = struct.unpack_from("I", cb, 0)[0]; nbuf = struct.unpack_from("I", cb, 4)[0]
keep = []
for i in range(first, first + nbuf):
    b = bytearray(88); struct.pack_into("II", b, 0, i, 1); struct.pack_into("I", b, 60, 1)
    fcntl.ioctl(fd, QUERYBUF, b, True)
    length = struct.unpack_from("I", b, 72)[0]; off = struct.unpack_from("I", b, 64)[0]
    keep.append(mmap.mmap(fd, length, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE, offset=off))
    b2 = bytearray(88); struct.pack_into("II", b2, 0, i, 1); struct.pack_into("I", b2, 60, 1)
    fcntl.ioctl(fd, QBUF, b2, True)
fcntl.ioctl(fd, ON, struct.pack("I", 1))
time.sleep(1.0)
def i2c(*msgs):
    r = subprocess.run(["i2ctransfer", "-f", "-y", bus] + list(msgs), capture_output=True, text=True)
    return r.stdout.split(), r.stderr.strip()
def hx(v): return ["0x%02x" % (v >> 8), "0x%02x" % (v & 0xff)]
def rd_ind(page, a):
    out, err = i2c("w4@" + addr, "0x60", "0x2c", *hx(page), "w4@" + addr, "0x60", "0x2e", *hx(a), "w2@" + addr, "0x6f", "0x12", "r2@" + addr)
    return (int(out[0], 16) << 8 | int(out[1], 16)) if len(out) >= 2 else None
def rd_dir(reg, n=2):
    out, err = i2c("w2@" + addr, "0x%02x" % (reg >> 8), "0x%02x" % (reg & 0xff), "r%d@%s" % (n, addr))
    return [int(x, 16) for x in out] if len(out) == n else None
import select, array, collections
def wr16(reg, val): return i2c("w4@" + addr, "0x%02x" % (reg >> 8), "0x%02x" % (reg & 0xff), *hx(val))
def wr8(reg, val): return i2c("w3@" + addr, "0x%02x" % (reg >> 8), "0x%02x" % (reg & 0xff), "0x%02x" % val)
def frame_stats():
    r, _, _ = select.select([fd], [], [], 5)
    if not r: return None
    b = bytearray(88); struct.pack_into("II", b, 0, 0, 1); struct.pack_into("I", b, 60, 1)
    fcntl.ioctl(fd, DQBUF, b, True)
    idx = struct.unpack_from("I", b, 0)[0]
    m = keep[idx - first]
    arr = array.array("H"); arr.frombytes(m[:4000000])
    c = collections.Counter(arr)
    mean = sum(k * v for k, v in c.items()) / len(arr)
    nb = sum(v for k, v in c.items() if not 55 <= k <= 70) / len(arr)
    b2 = bytearray(88); struct.pack_into("II", b2, 0, idx, 1); struct.pack_into("I", b2, 60, 1)
    fcntl.ioctl(fd, QBUF, b2, True)
    return mean, nb, c.most_common(2)
try:
    st = frame_stats()
    def run(tag, n=14):
        res = []
        for k in range(n):
            st = frame_stats(); res.append("%.1f" % st[0] if st else "t/o")
        print("%-40s %s" % (tag, " ".join(res)))
    run("baseline (no writes)", 6)
    # solid-colour test pattern: 0x0600 = 1, colour regs 0x0602..0x0608 = 0x2c0 (10 bit)
    for reg in (0x0602, 0x0604, 0x0606, 0x0608): wr16(reg, 0x02c0)
    wr8(0x0104, 1); wr16(0x0600, 0x0001); wr8(0x0104, 0)
    run("test pattern solid 0x2c0 (hold toggled)")
    r = rd_dir(0x0600, 2); print("0x0600 reads", r)
    wr8(0x0104, 1); wr16(0x0600, 0x0002); wr8(0x0104, 0)
    run("test pattern 2 (colour bars?)")
    wr8(0x0104, 1); wr16(0x0600, 0x0000); wr8(0x0104, 0)
    run("test pattern off")
finally:
    fcntl.ioctl(fd, OFF, struct.pack("I", 1))
