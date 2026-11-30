# READ-ONLY check of the S5K3P8 firmware memory: while the CSIS capture streams, read back every word the driver's
# "global" table wrote through 0x6028/0x602A/0x6F12 using the read path 0x602C/0x602E/0x6F12, and compare.
# usage: fwverify.py <video dev> <i2c bus> <i2c addr> <front|rear> <runs.json>
import fcntl, mmap, os, struct, subprocess, sys, json, time
dev, bus, addr, key, runsf = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]
T = json.load(open(runsf))[key]
G_FMT, CREATE_BUFS, QUERYBUF, QBUF, DQBUF, ON, OFF = 0xC0D05604, 0xC100565C, 0xC0585609, 0xC058560F, 0xC0585611, 0x40045612, 0x40045613
fd = os.open(dev, os.O_RDWR)
fmt = bytearray(208); struct.pack_into("I", fmt, 0, 1); fcntl.ioctl(fd, G_FMT, fmt, True)
nbuf, bufsize = 3, 9000000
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
try:
    tot = ok = bad = unk = 0; diffs = []
    for r in T["runs"]:
        for k, w in enumerate(r["words"]):
            a = r["addr"] + 2 * k; v = rd_ind(r["page"], a); tot += 1
            if v is None: unk += 1
            elif v == w: ok += 1
            else: bad += 1; diffs.append((r["page"], a, w, v))
    print("indirect words: total %d match %d MISMATCH %d unreadable %d" % (tot, ok, bad, unk))
    for p, a, w, v in diffs[:40]: print("  page %#06x addr %#06x wrote %#06x read %#06x" % (p, a, w, v))
    # direct registers of the table (8-bit values read as the first byte, 16-bit as both)
    dm = dd = 0
    for reg, val in T["other"]:
        reg = int(reg, 16); val = int(val, 16)
        if reg in (0xfcfc,): continue
        b = rd_dir(reg, 2)
        if b is None: continue
        got = b[0] << 8 | b[1]
        if got == val: dm += 1
        else: dd += 1; print("  direct %#06x wrote %#x read %#x (raw %s)" % (reg, val, got, b))
    print("direct table regs: match %d differ %d (differ may be firmware-updated or write-only)" % (dm, dd))
    print("window regs 0x6000-0x603f:")
    for base in range(0x6000, 0x6040, 16):
        b = rd_dir(base, 16)
        print("  %04x: %s" % (base, " ".join("%02x" % x for x in b) if b else "??"))
finally:
    fcntl.ioctl(fd, OFF, struct.pack("I", 1))
