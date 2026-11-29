#!/usr/bin/env python3
# Camera I2C probe v2 (EVIDENCE 158): bit-banged I2C master on camera pads through /dev/mem, run as root on Nura.
#   BUS=eeprom|feeprom|rear|front  SWAP=0|1  [RAILS=min|full]
# eeprom: rear EEPROM 0x50 on gpf1-0/1 with only LDO7 (as Lineage reads it); rear: S5K3P8 0x2d on gpf0-0/1;
# front: S5K3P8 0x10 on gpf0-2/3. Always powers everything off at the end. Pad banks at 0x139b0000.
import mmap, os, struct, subprocess, sys, time
f = os.open("/dev/mem", os.O_RDWR | os.O_SYNC)
m = mmap.mmap(f, 0x1000, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE, offset=0x139b0000)
rd = lambda o: struct.unpack_from("<I", m, o)[0]
def wr(o, v): struct.pack_into("<I", m, o, v)
def con(b, p, fn): wr(b, (rd(b) & ~(0xf << (p * 4))) | (fn << (p * 4)))
def dat(b, p, v): wr(b + 4, (rd(b + 4) & ~(1 << p)) | (v << p))
def out(b, p, v): dat(b, p, v); con(b, p, 1)
GPD3, GPD4, GPD5, GPE0, GPF0, GPF1 = 0x140, 0x160, 0x180, 0x1a0, 0x1c0, 0x1e0
def pmic(v): subprocess.run(["i2cset", "-f", "-y", "1", "0x66", "0x31", hex(v)], check=True)
def us(n): time.sleep(n / 1e6)
# extra PMIC LDOs to switch on while probing (LDOS=31,10): Lineage keeps LDO31 (2.8 V) and LDO10 (0.8 V) enabled, Nura leaves them off (EVIDENCE 158)
def ldo_reg(n): return 42 + n if n <= 8 else 43 + n
def pget(r): return int(subprocess.run(["i2cget", "-f", "-y", "1", "0x66", hex(r)], capture_output=True, text=True, check=True).stdout, 0)
def pset(r, v): subprocess.run(["i2cset", "-f", "-y", "1", "0x66", hex(r), hex(v)], check=True)
LDOS = [int(x) for x in os.environ.get("LDOS", "").split(",") if x]
saved = {}
BUS = os.environ.get("BUS", "eeprom"); SWAP = int(os.environ.get("SWAP", "0")); RAILS = os.environ.get("RAILS", "min")
bank, sdap, sclp, addr = {"eeprom": (GPF1, 0, 1, 0x50), "rear": (GPF0, 0, 1, 0x2d), "front": (GPF0, 2, 3, 0x10), "feeprom": (0x040, 2, 3, 0x51)}[BUS]
if SWAP: sdap, sclp = sclp, sdap
dat(bank, sdap, 0); dat(bank, sclp, 0)
def sda(v): con(bank, sdap, 0 if v else 1)
def scl(v): con(bank, sclp, 0 if v else 1)
def rs(): return (rd(bank + 4) >> sdap) & 1
def start(): sda(1); scl(1); sda(0); scl(0)
def stop(): sda(0); scl(1); sda(1)
def wb(b):
    for i in range(7, -1, -1): sda((b >> i) & 1); scl(1); scl(0)
    sda(1); scl(1); a = rs(); scl(0); return a == 0
def rb(ack):
    v = 0; sda(1)
    for _ in range(8): scl(1); v = (v << 1) | rs(); scl(0)
    sda(0 if ack else 1); scl(1); scl(0); sda(1); return v
def read(a, reg, n, w16):
    start()
    if not wb(a << 1): stop(); return None
    if w16 and not wb(reg >> 8): stop(); return None
    if not wb(reg & 0xff): stop(); return None
    start()
    if not wb((a << 1) | 1): stop(); return None
    d = [rb(i < n - 1) for i in range(n)]; stop(); return d
def release_retention():
    # vendor-style pad retention release (bit 28 of each OPTION register), PMU at 0x106b0000; reboot undoes it (EVIDENCE 147)
    pm = mmap.mmap(f, 0x1000, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE, offset=0x106b3000)
    for off in (0x0c8, 0x108, 0x128, 0x148, 0x168, 0x1c8, 0x248):
        struct.pack_into("<I", pm, off, 0x10000000)
    print("pad retention released (MMC2, TOP, UART, MMC0, MMC1, SPI, BOOTLDO)")
def on():
    if os.environ.get("RET"): release_retention()
    for n in LDOS:
        r = ldo_reg(n); saved[r] = pget(r); pset(r, saved[r] | 0xc0); print("LDO%d reg %#x: %#x -> %#x" % (n, r, saved[r], pget(r)))
    if LDOS: time.sleep(0.01)
    if BUS == "front":
        out(GPD4, 6, 0)
        if RAILS == "full": out(GPD3, 7, 1); us(300); out(GPD5, 0, 1); us(300)
    elif BUS == "rear":
        out(GPD3, 5, 0)
        if RAILS == "full": out(GPD4, 0, 1); us(300); out(GPD5, 4, 1); us(300); out(GPD4, 4, 1); time.sleep(0.007)
    pmic(0xe8); time.sleep(0.01)
    if BUS == "front": out(GPD4, 6, 1); us(600); con(GPE0, 1, 2)
    elif BUS == "rear": out(GPD3, 5, 1); us(600); con(GPE0, 0, 2)
    time.sleep(0.03)
def off():
    for r, v in saved.items(): pset(r, v)
    for b, p in ((GPD4, 6), (GPD3, 5)): out(b, p, 0)
    con(GPE0, 0, 0); con(GPE0, 1, 0)
    pmic(0x28)
    for b, p in ((GPD3, 7), (GPD5, 0), (GPD5, 4), (GPD4, 0), (GPD4, 4)): out(b, p, 0)
    con(bank, sdap, 0); con(bank, sclp, 0)
try:
    on()
    print("BUS=%s SWAP=%d RAILS=%s addr=%#x SDA=pin%d SCL=pin%d idle=%d" % (BUS, SWAP, RAILS, addr, sdap, sclp, (rd(bank + 4) >> min(sdap, sclp)) & 3))
    found = []
    for a in range(0x08, 0x78):
        start(); ok = wb(a << 1); stop()
        if ok: found.append(hex(a))
    print("scan ACKs:", found)
    if BUS in ("eeprom", "feeprom"):
        d = read(addr, 0x00, 16, False)
        print("EEPROM 0x00..0x0f:", " ".join("%02x" % x for x in d) if d else "no ack")
        print("expected         :", "00 00 00 13 fe ec 0f fe 07 40 01 f8 0f fd 01 00" if BUS == "eeprom" else "01 ff 01 00 00 ff ff ff ff ff 00 00 00 00 00 00")
    else:
        d = read(addr, 0x0000, 2, True)
        print("model id 0x0000:", ("%#06x" % ((d[0] << 8) | d[1])) if d else "no ack", "(S5K3P8 expected 0x3108)")
finally:
    off(); print("powered off")
