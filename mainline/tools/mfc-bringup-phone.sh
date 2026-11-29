#!/bin/sh
# MFC bring-up on the phone (run as root on m23a or later; EVIDENCE 195). Stage 1: SysMMU bypass, find the nodes, first open (firmware boot).
# The first open of the decoder node loads /lib/firmware/s5p-mfc-v10.fw, powers up and boots the MFC firmware (SYS_INIT):
# watch dmesg for "MFC F/W version" or timeouts. Nothing is written anywhere except the SysMMU control register.
echo "kernel $(uname -r), CMA: $(grep -i cmatotal /proc/meminfo)"
python3 - <<'P'
import mmap, os, struct
fd = os.open("/dev/mem", os.O_RDWR | os.O_SYNC)
m = mmap.mmap(fd, 0x1000, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE, offset=0x12c90000)
print("SysMMU before CTRL %#x STATUS %#x" % (struct.unpack_from("<I", m, 0)[0], struct.unpack_from("<I", m, 8)[0]))
struct.pack_into("<I", m, 0, 0)
print("SysMMU after  CTRL %#x STATUS %#x" % (struct.unpack_from("<I", m, 0)[0], struct.unpack_from("<I", m, 8)[0]))
P
echo "video nodes:"; for v in /sys/class/video4linux/video*; do echo "  $(basename $v): $(cat $v/name)"; done | grep -i -E "mfc|codec" || echo "  no mfc node (probe failed?)"
dmesg | grep -i -E "mfc|s5p" | tail -12
[ -w /sys/module/s5p_mfc/parameters/debug ] && echo 5 > /sys/module/s5p_mfc/parameters/debug && echo "mfc debug = 5"
DEC=$(for v in /sys/class/video4linux/video*; do grep -q -i "dec" $v/name 2>/dev/null && grep -q -i mfc $v/name && echo /dev/$(basename $v) && break; done)
echo "decoder node: ${DEC:-none}"
[ -n "$DEC" ] || exit 1
dmesg -c > /tmp/mfc-dmesg-before.txt
v4l2-ctl -d $DEC --info 2>&1 | head -12
echo "--- OUTPUT (bitstream) formats:"; v4l2-ctl -d $DEC --list-formats-out 2>&1 | head -14
echo "--- CAPTURE formats:"; v4l2-ctl -d $DEC --list-formats 2>&1 | head -8
echo "--- dmesg after the first open:"; dmesg | tail -40
