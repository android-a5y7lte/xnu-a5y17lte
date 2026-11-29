import fcntl, mmap, os, select, struct, sys, time
dev = sys.argv[1] if len(sys.argv) > 1 else "/dev/video0"
nbuf = int(sys.argv[2]) if len(sys.argv) > 2 else 4
bufsize = int(sys.argv[3]) if len(sys.argv) > 3 else 12000000
PAT = 0xAA
G_FMT, CREATE_BUFS, QUERYBUF, QBUF, DQBUF, ON, OFF = 0xC0D05604, 0xC100565C, 0xC0585609, 0xC058560F, 0xC0585611, 0x40045612, 0x40045613
fd = os.open(dev, os.O_RDWR)
fmt = bytearray(208); struct.pack_into("I", fmt, 0, 1)
fcntl.ioctl(fd, G_FMT, fmt, True)
w, h, pf, fld, bpl, size = struct.unpack_from("6I", fmt, 8)
print("format %dx%d fourcc %s bpl %d sizeimage %d" % (w, h, struct.pack("I", pf).decode(), bpl, size))
struct.pack_into("I", fmt, 8 + 20, bufsize)   # sizeimage in the pix format: bigger buffers
cb = bytearray(256)
struct.pack_into("III", cb, 0, 0, nbuf, 1)    # index, count, memory = MMAP
cb[16:16 + 208] = fmt
fcntl.ioctl(fd, CREATE_BUFS, cb, True)
first = struct.unpack_from("I", cb, 0)[0]; nbuf = struct.unpack_from("I", cb, 4)[0]; print("create_bufs: first index", first, "count", nbuf)
bufs = []
for i in range(first, first + nbuf):
    b = bytearray(88); struct.pack_into("II", b, 0, i, 1); struct.pack_into("I", b, 60, 1)
    fcntl.ioctl(fd, QUERYBUF, b, True)
    length = struct.unpack_from("I", b, 72)[0]; off = struct.unpack_from("I", b, 64)[0]
    m = mmap.mmap(fd, length, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE, offset=off)
    m[:] = bytes([PAT]) * length
    bufs.append((i, m, length))
    b2 = bytearray(88); struct.pack_into("II", b2, 0, i, 1); struct.pack_into("I", b2, 60, 1)
    fcntl.ioctl(fd, QBUF, b2, True)
print("buffers", [(i, l) for i, m, l in bufs])
fcntl.ioctl(fd, ON, struct.pack("I", 1))
if os.environ.get("TP"):
    import subprocess
    bus, addr = os.environ["TP"].split(",")
    time.sleep(0.3)
    # S5K3P8 test pattern: 0x0600 = 1 (solid colour), 0x0602 red, 0x0604 green-R, 0x0606 blue, 0x0608 green-B (10 bit values)
    tpv = int(os.environ.get("TPV", "0"), 0)
    for reg, val in (((0x0602, tpv), (0x0604, tpv), (0x0606, tpv), (0x0608, tpv), (0x0600, int(os.environ.get("TPM", "1"), 0))) if tpv else ((0x0602, 0x080), (0x0604, 0x100), (0x0606, 0x180), (0x0608, 0x200), (0x0600, int(os.environ.get("TPM", "1"), 0)))):
        r = subprocess.run(["i2ctransfer", "-f", "-y", bus, "w4@" + addr, "0x%02x" % (reg >> 8), "0x%02x" % (reg & 0xff), "0x%02x" % (val >> 8), "0x%02x" % (val & 0xff)], capture_output=True, text=True)
        print("tp write %#x=%#x: %s" % (reg, val, r.stderr.strip() or "ok"))
    time.sleep(0.2)
if os.environ.get("I2CW"):
    import subprocess
    bus, addr = os.environ["I2CBUS"].split(",")
    time.sleep(0.3)
    for op in os.environ["I2CW"].split(";"):
        reg, val = (int(x, 0) for x in op.split(","))
        r = subprocess.run(["i2ctransfer", "-f", "-y", bus, "w4@" + addr, "0x%02x" % (reg >> 8), "0x%02x" % (reg & 0xff), "0x%02x" % (val >> 8), "0x%02x" % (val & 0xff)], capture_output=True, text=True)
        print("i2c write %#x=%#x: %s" % (reg, val, r.stderr.strip() or "ok"))
    time.sleep(0.5)
if os.environ.get("REGOPS"):
    mf = os.open("/dev/mem", os.O_RDWR | os.O_SYNC)
    mm = mmap.mmap(mf, 0x2000, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE, offset=int(os.environ.get("CSIS_BASE", "0x14420000"), 0))
    for op in os.environ["REGOPS"].split(";"):
        off, kind, val = op.split(",")
        off = int(off, 0); val = int(val, 0)
        cur = struct.unpack_from("<I", mm, off)[0]
        new = (cur | val) if kind == "set" else (cur & ~val) if kind == "clr" else val
        struct.pack_into("<I", mm, off, new)
        print("reg %#x: %#x -> %#x" % (off, cur, struct.unpack_from("<I", mm, off)[0]))
    time.sleep(0.5)
out = open("/tmp/capt.raw", "wb")
for n in range(nbuf):
    r, _, _ = select.select([fd], [], [], 5)
    if not r:
        print("timeout waiting for frame", n); break
    b = bytearray(88); struct.pack_into("II", b, 0, 0, 1); struct.pack_into("I", b, 60, 1)
    fcntl.ioctl(fd, DQBUF, b, True)
    idx, _, used, flags = struct.unpack_from("IIII", b, 0)
    seq = struct.unpack_from("I", b, 56)[0]
    m = [x for x in bufs if x[0] == idx][0][1]
    data = bytes(m[:bufs[0][2]])
    # which bytes did the DMA write? runs of non-pattern bytes
    nz = [i for i in range(0, len(data), 4096) if data[i:i + 4096].count(PAT) != 4096]
    last = max(nz) + 4096 if nz else 0
    written = sum(4096 - data[i:i + 4096].count(PAT) for i in nz)
    import array, collections
    arr = array.array("H"); arr.frombytes(data[:8000000])
    c = collections.Counter(arr)
    black = sum(v for k, v in c.items() if 55 <= k <= 70) / len(arr)
    print("frame %d seq %d: touched %d bytes (~%d non-pattern), black-level fraction %.2f, top values %s" % (n, seq, last, written, black, c.most_common(6)))
    out.write(data)
fcntl.ioctl(fd, OFF, struct.pack("I", 1))
out.close()
