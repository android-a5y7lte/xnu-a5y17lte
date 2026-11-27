#!/bin/sh
# GPU soak test (EVIDENCE 120): varied Panfrost jobs, with heat / memory / page-cache pressure, log to /tmp/soak.log
export MESA_LOADER_DRIVER_OVERRIDE=panfrost
cd /tmp
LOG=/tmp/soak.log
i=0
t() { # n w h -> prints OK/FAIL
  out=$(timeout 60 ./gpu-stress $1 $2 $3 0 2>&1 | tail -1)
  case "$out" in *"centre pixel = 255 128"*) echo -n "ok($1,$2) ";; *) echo -n "FAIL($1,$2) ";; esac
}
while [ ! -f /tmp/soak.stop ]; do
  i=$((i+1))
  up=$(cut -d. -f1 /proc/uptime)
  mf=$(grep MemFree /proc/meminfo | tr -s " " | cut -d" " -f2); ca=$(grep "^Cached" /proc/meminfo | tr -s " " | cut -d" " -f2); di=$(grep "^Dirty" /proc/meminfo | tr -s " " | cut -d" " -f2)
  tmp=$(cat /sys/class/power_supply/s2mu004-fuel-gauge/temp 2>/dev/null)
  extra=""
  if [ $((i % 5)) -eq 0 ]; then extra="$extra heat"; for k in 1 2 3 4 5 6 7 8; do (timeout 20 sh -c "while :; do :; done" &) ; done; fi
  if [ $((i % 7)) -eq 0 ]; then extra="$extra hog"; (python3 /tmp/hog.py 700 12 >/dev/null 2>&1 &); sleep 4; fi
  if [ $((i % 11)) -eq 0 ]; then extra="$extra cache"; cat /usr/lib/*.so* > /dev/null 2>&1; fi
  res=$(t 20 64 64; t 28 64 64; t 60 64 64; t 200 64 64; t 60 512 512)
  to=$(dmesg | grep -c "sched timeout"); fl=$(dmesg | grep -c -i "fault")
  line="$(date +%T) it=$i up=${up}s memfree=${mf}k cached=${ca}k dirty=${di}k batt=${tmp} [$extra ] $res timeouts=$to faults=$fl"
  echo "$line" >> $LOG
  if [ "$to" != "0" ] || [ "$fl" != "0" ]; then echo "$line" | sed "s/^/GPUPROBLEM /" >> $LOG; dmesg | tail -25 >> /tmp/soak-dmesg.log; dmesg -c > /dev/null; fi
  s=$(( $(cut -d. -f1 /proc/uptime) % 55 + 5 )); sleep $s
done
echo SOAK_STOPPED >> $LOG
