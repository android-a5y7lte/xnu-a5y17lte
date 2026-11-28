import mmap, os, struct, subprocess, sys, time
# Rear S5K3P8 live probe (EVIDENCE 148). Pads at 0x139b0000: gpd3 0x140, gpd4 0x160, gpd5 0x180, gpe0 0x1a0, gpf0 0x1c0.
f = os.open("/dev/mem", os.O_RDWR | os.O_SYNC)
m = mmap.mmap(f, 0x1000, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE, offset=0x139b0000)
def rd(o): return struct.unpack_from("<I", m, o)[0]
def wr(o, v): struct.pack_into("<I", m, o, v)
def con(bank, pin, fn):
    v = rd(bank) & ~(0xf << (pin * 4)); wr(bank, v | (fn << (pin * 4)))
def dat(bank, pin, val):
    v = rd(bank + 4) & ~(1 << pin); wr(bank + 4, v | (val << pin))
def out(bank, pin, val): dat(bank, pin, val); con(bank, pin, 1)
GPD3, GPD4, GPD5, GPE0 = 0x140, 0x160, 0x180, 0x1a0
GPF0 = int(os.environ.get("BANK", "0x1c0"), 0)
def pmic(reg, val):
    subprocess.run(["i2cset", "-f", "-y", "1", "0x66", hex(reg), hex(val)], check=True)
def us(n): time.sleep(n / 1e6)
# bit-banged I2C: SDA gpf0-0, SCL gpf0-1, open drain through CON (output low / input released)
dat(GPF0, 0, 0); dat(GPF0, 1, 0)
def sda(v): con(GPF0, 0, 0 if v else 1)
def scl(v): con(GPF0, 1, 0 if v else 1)
def rsda(): return (rd(GPF0 + 4) >> 0) & 1
def start(): sda(1); scl(1); sda(0); scl(0)
def stop(): sda(0); scl(1); sda(1)
def wbyte(b):
    for i in range(7, -1, -1):
        sda((b >> i) & 1); scl(1); scl(0)
    sda(1); scl(1); ack = rsda(); scl(0)
    return ack == 0
def rbyte(ack):
    v = 0; sda(1)
    for i in range(8):
        scl(1); v = (v << 1) | rsda(); scl(0)
    sda(0 if ack else 1); scl(1); scl(0); sda(1)
    return v
def read16(addr7, reg):
    start()
    if not wbyte(addr7 << 1): stop(); return None, "no ack on addr"
    if not wbyte(reg >> 8) or not wbyte(reg & 0xff): stop(); return None, "no ack on reg"
    start()
    if not wbyte((addr7 << 1) | 1): stop(); return None, "no ack on read addr"
    hi = rbyte(True); lo = rbyte(False); stop()
    return (hi << 8) | lo, "ok"
def power_off():
    out(GPD3, 5, 0); us(200)
    con(GPE0, 0, 0)
    pmic(0x31, 0x28); us(100)
    out(GPD4, 4, 0); out(GPD5, 4, 0); out(GPD4, 0, 0)
    con(GPF0, 0, 0); con(GPF0, 1, 0)
try:
    print("rails: reset low, AVDD gpd4-0, DVDD gpd5-4, LDO7 1.8 V")
    print("idle before rails (SDA bit0, SCL bit1):", rd(GPF0 + 4) & 3, "pad con", hex(rd(GPF0)))
    out(GPD3, 5, 0)
    out(GPD4, 0, 1); us(300)
    out(GPD5, 4, 1); us(300)
    out(GPD4, 4, 1); time.sleep(0.007)
    print('pad regs: gpd3 con/dat %x/%x gpd4 %x/%x gpd5 %x/%x' % (rd(GPD3),rd(GPD3+4),rd(GPD4),rd(GPD4+4),rd(GPD5),rd(GPD5+4)))
    pmic(0x31, 0xe8); time.sleep(0.004)
    print("LDO7 reg now", subprocess.run(["i2cget","-f","-y","1","0x66","0x31"],capture_output=True,text=True).stdout.strip())
    out(GPD3, 5, int(os.environ.get('RST','1'))); us(600)
    mc = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    if mc:
        con(GPE0, 0, int(os.environ.get('MFN','2'))); print('MCLK pad fn', os.environ.get('MFN','2'))
    time.sleep(0.02)
    print("SDA/SCL idle:", (rd(GPF0 + 4) & 3))
    time.sleep(0.1)
    found = []
    for a in range(0x08, 0x78):
        start(); ok = wbyte(a << 1); stop()
        if ok: found.append(hex(a))
    print("bus scan ACKs:", found)
    for a in (0x2d, 0x10, 0x50, 0x0c):
        v, why = read16(a, 0x0000)
        print("addr %#04x reg 0x0000: %s" % (a, ("%#06x" % v) if v is not None else why))
    for r in (0x0000, 0x0002, 0x0100):
        v, why = read16(0x2d, r)
        print("0x2d reg %#06x: %s" % (r, ("%#06x" % v) if v is not None else why))
finally:
    power_off()
    print("powered off")
