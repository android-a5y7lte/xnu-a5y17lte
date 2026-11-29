#!/bin/bash
# MFC VP9/VP8 inter-frame investigation on the phone (root, bash, m23c or later; EVIDENCE 199). Needs the streams of mfc-test.sh in /tmp/mfc-test.
# 1) register dumps of a working H.264 run and the failing VP9 run (module parameter quirk_dump), saved in /tmp/mfc-dump-*.txt
# 2) the failing VP9 stream under each quirk setting: frames returned and firmware errors.
P=/sys/module/s5p_mfc/parameters; cd /tmp/mfc-test
python3 - <<'PY'
import mmap, os, struct
fd = os.open("/dev/mem", os.O_RDWR | os.O_SYNC)
m = mmap.mmap(fd, 0x1000, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE, offset=0x12c90000)
struct.pack_into("<I", m, 0, 0)
PY
echo 0 > $P/debug 2>/dev/null
reset() { echo 0 > $P/quirk_dec_opts; echo 0 > $P/quirk_force_pixel; echo 0 > $P/quirk_avail_mode; echo 0 > $P/quirk_dump; }
dump() { n=$1; f=$2; d=$3; reset; echo 3 > $P/quirk_dump; dmesg -c > /dev/null
  timeout 30 ffmpeg -hide_banner -loglevel error -y -c:v $d -i $f -frames:v 4 -f null - >/dev/null 2>&1
  dmesg | grep -E "s5p-mfc|Interrupt Error" > /tmp/mfc-dump-$n.txt; echo "dump $n: $(grep -c 'dump \[' /tmp/mfc-dump-$n.txt) dumps, $(wc -l < /tmp/mfc-dump-$n.txt) lines"; reset; }
dump h264 h264-720p.mp4 h264_v4l2m2m
dump vp9 vp9-360p.webm vp9_v4l2m2m
dump vp9-intra vp9-360p-intra.webm vp9_v4l2m2m
try() { label=$1; reset; shift; for kv in "$@"; do echo ${kv#*=} > $P/${kv%%=*}; done; dmesg -c >/dev/null
  timeout 30 ffmpeg -hide_banner -loglevel error -y -c:v vp9_v4l2m2m -i vp9-360p.webm -pix_fmt yuv420p -f framemd5 /tmp/mfc-test/q.hw.md5 >/dev/null 2>&1
  nh=$(grep -c '^0,' /tmp/mfc-test/q.hw.md5 2>/dev/null); dc=$(diff <(grep '^0,' /tmp/mfc-test/q.hw.md5 | awk -F, '{print $6}') <(grep '^0,' vp9-360p.sw.md5 | awk -F, '{print $6}') 2>/dev/null | grep -c '^<')
  printf "%-34s hw frames %3s (differ %3s) errors: %s\n" "$label" "$nh" "$dc" "$(dmesg | grep -o 'Interrupt Error: 0000[0-9a-f]*' | sort -u | tr '\n' ' ')"; }
[ -f vp9-360p.sw.md5 ] || ffmpeg -hide_banner -loglevel error -y -c:v libvpx-vp9 -i vp9-360p.webm -pix_fmt yuv420p -f framemd5 vp9-360p.sw.md5
try "baseline"
try "special parsing (0x8000)" quirk_dec_opts=32768
try "conceal control (0x300)" quirk_dec_opts=768
try "conceal + force pixel" quirk_dec_opts=768 quirk_force_pixel=134348800
try "all of the vendor options" quirk_dec_opts=33536 quirk_force_pixel=134348800
try "avail flags all set" quirk_avail_mode=1
try "avail all + upper 0" quirk_avail_mode=2
try "vendor options + avail all+upper" quirk_dec_opts=33536 quirk_force_pixel=134348800 quirk_avail_mode=2
reset
