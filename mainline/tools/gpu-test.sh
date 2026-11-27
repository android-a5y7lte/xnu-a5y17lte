#!/bin/bash
# Galaxy A5 (2017) Panfrost first test (EVIDENCE 118). Run on the PC with the phone booted on m17a and USB up.
#   gpu-test.sh check    read-only: kernel messages and clock/regulator state, nothing loaded
#   gpu-test.sh load     sync, then load gpu-sched.ko and panfrost.ko from build/modules and show what happened
# The module is NOT autoloaded and is not in the r14 rootfs; this script pushes the two .ko files to /tmp on the phone
# (same vermagic as the m17a kernel). If the phone freezes: hold Volume Down + Power, it boots normally (panfrost is not loaded at boot).
set -u
PH=${PH:-user@172.16.42.1}
M=$HOME/xnu-a5y17lte/build/modules/usr/lib/modules/7.2.0-a5y17lte/kernel/drivers/gpu/drm
sh_() { ssh -o ConnectTimeout=8 $PH "echo 147147 | sudo -S -p '' sh -c \"$1\"" 2>&1; }
case "${1:-}" in
check)
	ssh -o ConnectTimeout=8 $PH 'uname -r; echo 147147 | sudo -S -p "" dmesg | grep -i -E "g3d|cmu|panfrost|mali|devfreq|vdd_g3d|buck3" | head -20; echo "--- clocks:"; echo 147147 | sudo -S -p "" sh -c "mount -t debugfs none /sys/kernel/debug 2>/dev/null; grep -E \"g3d|fout_g3d\" /sys/kernel/debug/clk/clk_summary | head -20"; echo "--- regulators:"; echo 147147 | sudo -S -p "" sh -c "grep -i -E \"vdd_g3d|buck3\" /sys/kernel/debug/regulator/regulator_summary | head; ls /dev/dri"' 2>&1
	;;
load)
	# the phone has no scp: pipe the files through ssh
	for f in scheduler/gpu-sched.ko panfrost/panfrost.ko; do
		ssh -o ConnectTimeout=8 $PH "cat > /tmp/$(basename $f)" < $M/$f || { echo "copy of $f failed"; exit 1; }
	done
	ssh -o ConnectTimeout=8 $PH 'echo 147147 | sudo -S -p "" sh -c "sync; dmesg -c > /home/user/dmesg-before-gpu.log; insmod /tmp/gpu-sched.ko && echo gpu-sched ok; sync; sleep 1; insmod /tmp/panfrost.ko; echo insmod rc=\$?; sleep 2; dmesg | tail -40; ls -l /dev/dri; grep -i -E \"g3d|vdd_g3d\" /sys/kernel/debug/clk/clk_summary /sys/kernel/debug/regulator/regulator_summary 2>/dev/null | head"' 2>&1
	;;
*) echo "usage: $0 check|load" >&2; exit 2 ;;
esac
