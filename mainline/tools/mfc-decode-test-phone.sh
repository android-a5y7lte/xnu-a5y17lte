#!/bin/bash
# MFC decode regression on the phone (root, bash): every stream in /tmp/mfc-test/ through <codec>_v4l2m2m and the software decoder, per-frame md5 compared.
# Streams are made on the PC (see mfc-test.sh). Prints: frames hw/sw, frames whose md5 differs, MFC interrupts, time, first error line.
mkdir -p /tmp/mfc-test; cd /tmp/mfc-test
echo 0 > /sys/module/s5p_mfc/parameters/debug 2>/dev/null
python3 - <<'P'
import mmap, os, struct
fd = os.open("/dev/mem", os.O_RDWR | os.O_SYNC)
m = mmap.mmap(fd, 0x1000, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE, offset=0x12c90000)
struct.pack_into("<I", m, 0, 0)
P
mfcirq() { grep 12c30000 /proc/interrupts | awk '{s=0; for(i=2;i<=9;i++) s+=$i; print s}'; }
run() { n=$1; f=$2; hw=$3; sw=$4
  i0=$(mfcirq); t0=$(date +%s.%N)
  timeout 120 ffmpeg -hide_banner -loglevel error -c:v $hw -i $f -pix_fmt yuv420p -f framemd5 /tmp/mfc-test/$n.hw.md5 2>/tmp/mfc-test/$n.hw.err; rc=$?
  t1=$(date +%s.%N); i1=$(mfcirq)
  timeout 300 ffmpeg -hide_banner -loglevel error -c:v $sw -i $f -pix_fmt yuv420p -f framemd5 /tmp/mfc-test/$n.sw.md5 2>/dev/null
  t2=$(date +%s.%N)
  nh=$(grep -c "^0," /tmp/mfc-test/$n.hw.md5 2>/dev/null); ns=$(grep -c "^0," /tmp/mfc-test/$n.sw.md5)
  dc=$(diff <(grep "^0," /tmp/mfc-test/$n.hw.md5 2>/dev/null | awk -F, '{print $6}') <(grep "^0," /tmp/mfc-test/$n.sw.md5 | awk -F, '{print $6}') | grep -c '^<')
  printf "%-14s rc=%-3s hw %4s / sw %4s frames, md5 differ %4s, irq %4s, hw %.2f s, sw %.2f s  %s\n" $n $rc "$nh" "$ns" "$dc" $((i1-i0)) $(echo "$t1 $t0" | awk '{print $1-$2}') $(echo "$t2 $t1" | awk '{print $1-$2}') "$(head -1 /tmp/mfc-test/$n.hw.err | cut -c1-70)"; }
dmesg -c > /dev/null
[ -f h264-720p.mp4 ] && run h264-720p h264-720p.mp4 h264_v4l2m2m h264
[ -f hevc-720p.mp4 ] && run hevc-720p hevc-720p.mp4 hevc_v4l2m2m hevc
[ -f vp8-360p.webm ] && run vp8-360p vp8-360p.webm vp8_v4l2m2m vp8
[ -f mpeg4-240p.mp4 ] && run mpeg4-240p mpeg4-240p.mp4 mpeg4_v4l2m2m mpeg4
[ -f vp9-360p.webm ] && run vp9-360p vp9-360p.webm vp9_v4l2m2m libvpx-vp9
[ -f vp9-1080p.webm ] && run vp9-1080p vp9-1080p.webm vp9_v4l2m2m libvpx-vp9
echo "--- dmesg MFC errors:"; dmesg | grep -i -E "Interrupt Error|mfc.*(fail|error)|invalid memory" | grep -v "Power off" | sort | uniq -c | head -6; echo "(none = clean)"
