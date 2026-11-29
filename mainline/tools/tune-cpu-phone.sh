#!/bin/sh
# CPU frequency steps above 1482 MHz (turbo-mode OPPs) on the phone; EVIDENCE 185.
# Usage: tune-cpu-phone.sh 1586000 1690000 ...  (kHz). Needs python3. Stop criteria: battery temp >= 60 C or kernel errors.
T=/sys/class/power_supply/s2mu004-fuel-gauge/temp; LIMIT=${LIMIT:-600}; DUR=${DUR:-40}; P0=/sys/devices/system/cpu/cpu0/cpufreq; P4=/sys/devices/system/cpu/cpu4/cpufreq
errs() { dmesg | grep -c -i -E "rcu.*stall|soft lockup|hard lockup|Unable to handle|SError|Oops|cpufreq.*(fail|error)|vdd_cpu.*(fail|restrict)"; }
echo 1 > /sys/devices/system/cpu/cpufreq/boost 2>/dev/null; echo "boost: $(cat /sys/devices/system/cpu/cpufreq/boost 2>&1), available: $(cat $P0/scaling_available_frequencies)"
cat > /tmp/burn.py <<'P'
import hashlib, time, sys
end=time.time()+float(sys.argv[1]); n=0; b=b"x"*4096
while time.time()<end:
    hashlib.sha256(b).digest(); n+=1
print(n)
P
echo "freq_khz  cpu0_cur  cpu4_cur  temp_before temp_after  hashes_total  errors"
for f in $*; do
  t0=$(cat $T); [ $t0 -ge $LIMIT ] && { echo "STOP: temp $t0 before $f"; break; }
  e0=$(errs)
  for p in $P0 $P4; do echo performance > $p/scaling_governor; echo $f > $p/scaling_max_freq; echo $f > $p/scaling_min_freq 2>/dev/null; done
  sleep 1
  for i in 1 2 3 4 5 6 7 8; do python3 /tmp/burn.py $DUR > /tmp/burn.$i & done
  sleep $((DUR/2)); c0=$(cat $P0/scaling_cur_freq); c4=$(cat $P4/scaling_cur_freq); tm=$(cat $T)
  wait
  tot=0; for i in 1 2 3 4 5 6 7 8; do tot=$((tot+$(cat /tmp/burn.$i))); done
  e1=$(errs); t1=$(cat $T)
  echo "$f  $c0  $c4  $t0  $t1(mid $tm)  $tot  $((e1-e0))"
  if [ $((e1-e0)) -gt 0 ]; then echo "STOP: kernel errors at $f"; dmesg | tail -15; break; fi
  [ $t1 -ge $LIMIT ] && { echo "STOP: temp $t1 >= $LIMIT"; break; }
done
for p in $P0 $P4; do echo 448500 > $p/scaling_min_freq; echo 1482000 > $p/scaling_max_freq; echo ondemand > $p/scaling_governor; done
echo 0 > /sys/devices/system/cpu/cpufreq/boost; echo "restored: ondemand, max 1482000, boost off"
