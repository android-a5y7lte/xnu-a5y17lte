#!/system/bin/sh
# MFC / video decode capture on LineageOS while a video plays (read-only), EVIDENCE 178
O=/data/local/tmp/ref/mfc; mkdir -p $O
sh /data/local/tmp/sample.sh video-gpu 20 > /dev/null 2>&1 &
cat /proc/interrupts > $O/interrupts-before.txt; cat /proc/stat | head -9 > $O/stat-before.txt
cat /proc/meminfo | head -5 > $O/meminfo.txt
for d in /sys/devices/106b4060.pd-mfcmscl /sys/devices/12c30000.mfc0 /sys/devices/virtual/runtime_pm/pd-mfcmscl; do printf "%s runtime_status: %s\n" $d "$(cat $d/power/runtime_status 2>&1)"; done > $O/power-state.txt
sleep 20
cat /proc/interrupts > $O/interrupts-after.txt; cat /proc/stat | head -9 > $O/stat-after.txt
wait
top -b -n 1 -m 12 > $O/top.txt 2>&1
# which processes hold video nodes open
for p in /proc/[0-9]*; do for f in $p/fd/*; do l=$(readlink $f 2>/dev/null); case "$l" in /dev/video*|/dev/ion|/dev/m2m1shot*|/dev/mali*) echo "$(basename $p) $(tr '\0' ' ' < $p/cmdline | cut -c1-60) -> $l";; esac; done; done 2>/dev/null | sort | uniq -c | sort -rn > $O/open-video-nodes.txt
dumpsys media.codec > $O/dumpsys-media-codec.txt 2>&1
dumpsys media.player > $O/dumpsys-media-player.txt 2>&1
logcat -d -b all 2>&1 | grep -i -E "mfc|c2\.|codec2|OMX|vpx|vp9|exynos|mediacodec|hwcomposer" | tail -80 > $O/logcat-codec.txt
dmesg | grep -i -E "mfc|s5p|mscl|video|codec|firmware" | tail -80 > $O/dmesg-mfc-now.txt
cat /sys/class/video4linux/video6/name /sys/class/video4linux/video7/name /sys/class/video4linux/video8/name /sys/class/video4linux/video9/name > $O/video6-9-names.txt 2>&1
ls /vendor/lib*/ 2>/dev/null | grep -i -E "mfc|c2|omx|exynos" | head -30 > $O/vendor-codec-libs.txt
getprop | grep -i -E "codec|media|mfc|omx" > $O/props-codec.txt
echo captured
