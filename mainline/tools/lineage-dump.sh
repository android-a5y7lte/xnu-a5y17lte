#!/bin/bash
# Live-state dump of a running LineageOS on the A5 (EVIDENCE 113/151): regulators, GPIOs, pad/PMU/CMU registers.
#   lineage-dump.sh LABEL [vib]     LABEL = idle | camera | ... ; "vib" fires the vendor vibrator for 4 s first
# Needs adb with root (adb root, or su). Writes nothing on the phone except /data/local/tmp/physpeek and a vibrator
# pulse; output goes to ./lineage-dump/LABEL/. Read-only otherwise. Static physpeek: aarch64-linux-gnu-gcc -static mainline/tools/physpeek.c.
set -u
L=${1:?label}; MODE=${2:-}; D=${OUT:-lineage-dump}/$L; mkdir -p "$D"
P=${PHYSPEEK:-$(dirname "$0")/../../build/physpeek-aarch64}
adb root >/dev/null 2>&1; sleep 2
if [ "$(adb shell id -u 2>/dev/null | tr -d '\r')" = 0 ]; then R=""; else R="su -c"; fi
sh() { adb shell $R "$@" 2>&1 | tr -d '\r'; }
adb push "$P" /data/local/tmp/physpeek >/dev/null && adb shell chmod 755 /data/local/tmp/physpeek
echo "id: $(sh id)" | tee "$D/id.txt"
sh "getprop ro.build.type; getprop ro.build.fingerprint; uname -a; getenforce" > "$D/build.txt"
sh "mount -t debugfs none /sys/kernel/debug 2>/dev/null; true"
if [ "$MODE" = vib ]; then
	sh "echo 4000 > /sys/class/timed_output/vibrator/enable" &
	sleep 1
fi
sh "cat /sys/kernel/debug/regulator/regulator_summary" > "$D/regulator_summary.txt"
sh "cat /sys/kernel/debug/gpio" > "$D/gpio.txt"
sh "for f in /sys/kernel/debug/pinctrl/*/pinmux-pins; do echo == \$f; cat \$f; done" > "$D/pinmux.txt"
sh "for r in /sys/class/regulator/regulator.*; do echo \$(basename \$r) \$(cat \$r/name) state=\$(cat \$r/state 2>/dev/null) uV=\$(cat \$r/microvolts 2>/dev/null) users=\$(cat \$r/num_users 2>/dev/null); done" > "$D/regulators_sysfs.txt"
sh "grep -r . /sys/class/timed_output/vibrator/ 2>/dev/null; dmesg | grep -i -E 'vib|fimc|cam|sensor|3p8|mclk' | tail -80" > "$D/vib_cam_dmesg.txt"
# pad banks gpd2..gpf1 (6 words each: CON DAT PUD DRV CONPDN PUDPDN), PMU retention/ISP/GPIO_MODE, CMU_CCORE sensor clock, CMU_ISP
sh "/data/local/tmp/physpeek 0x139b0120:6 0x139b0140:6 0x139b0160:6 0x139b0180:6 0x139b01a0:6 0x139b01c0:6 0x139b01e0:6 \
  0x106b3000:16 0x106b3100:16 0x106b3200:16 0x106b1300:24 0x106b4040:4 0x106b4240:2 \
  0x10680000:2 0x106802c4 0x106804c4 0x106806c4 0x106808c4 0x144d0100 0x144d0200 0x144d0800:16" > "$D/regs.txt"
wait
echo "dump written to $D"; wc -l "$D"/*.txt
