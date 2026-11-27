#!/bin/bash
# Galaxy A5 (2017) Panfrost soak test (EVIDENCE 119/120). Run on the PC with the phone booted on m17a, USB up.
#   gpu-soak.sh start [diag]   push the test sources, compile on the phone (gcc), load gpu-sched + panfrost (the normal module from build/modules, or
#                              with `diag` the debug build ~/a5-reflash/panfrost-diag.ko that logs DIAG lines), start /tmp/soak.sh in the background
#   gpu-soak.sh log            show the soak log
#   gpu-soak.sh stop           ask the soak loop to stop
# Needs gcc, musl-dev, mesa-dev on the phone (installed by hand: `apk add gcc musl-dev mesa-dev`). Everything lives in /tmp (RAM) on the phone.
set -u
PH=${PH:-user@172.16.42.1}
T=$HOME/xnu-a5y17lte/mainline/tools/gpu
M=$HOME/xnu-a5y17lte/build/modules/usr/lib/modules/7.2.0-a5y17lte/kernel/drivers/gpu/drm
case "${1:-}" in
start)
	PAN=$M/panfrost/panfrost.ko; [ "${2:-}" = diag ] && PAN=$HOME/a5-reflash/panfrost-diag.ko
	for f in gpu-stress.c soak.sh hog.py; do ssh $PH "cat > /tmp/$f" < $T/$f; done
	ssh $PH "cat > /tmp/gpu-sched.ko" < $M/scheduler/gpu-sched.ko; ssh $PH "cat > /tmp/panfrost.ko" < $PAN
	ssh $PH 'cd /tmp && chmod +x soak.sh && gcc -O2 -o gpu-stress gpu-stress.c -lEGL -lGLESv2 && echo compiled; echo 147147 | sudo -S -p "" sh -c "sync; dmesg -c > /dev/null; insmod /tmp/gpu-sched.ko; insmod /tmp/panfrost.ko; echo insmod rc=\$?; rm -f /tmp/soak.stop /tmp/soak.log /tmp/soak-dmesg.log; nohup /tmp/soak.sh > /tmp/soak.out 2>&1 &"; sleep 2; cut -d. -f1 /proc/uptime'
	;;
log) ssh $PH 'cat /tmp/soak.log; echo ---; cat /tmp/soak-dmesg.log 2>/dev/null | tail -40' ;;
stop) ssh $PH 'touch /tmp/soak.stop; echo stop requested' ;;
*) echo "usage: $0 start [diag]|log|stop" >&2; exit 2 ;;
esac
