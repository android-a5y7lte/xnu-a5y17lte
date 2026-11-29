#!/bin/sh
# GPU frequency steps on the phone (run as root through tune.sh gpu "343 449 ..."); EVIDENCE 185.
# Needs glmark2 (glmark2-es2-drm) and the devfreq userspace governor (m22c; min/max_freq are dead with CONFIG_PM=n). Stop criteria: SoC (TMU) temperature >= 85 C, any panfrost fault/timeout, or a benchmark failure.
D=/sys/class/devfreq/11400000.gpu
LIMIT=${LIMIT:-85}; DUR=${DUR:-40}
T=/tmp/soc-temp-read   # SoC temperature in C from the TMU (soc-temp.py)
rc-service a5y17lte-thermal stop >/dev/null 2>&1; trap 'rc-service a5y17lte-thermal start >/dev/null 2>&1' EXIT
printf '#!/bin/sh\npython3 /tmp/soc-temp.py\n' > /tmp/soc-temp-read; chmod +x /tmp/soc-temp-read
errs() { dmesg | grep -c -i -E "js fault|gpu reset|timeout|MMU fault|panfrost.*(error|fail)"; }
setf() { echo userspace > $D/governor; echo $1 > $D/userspace/set_freq; sleep 0.5; }
echo "# gpu tune $(date) devfreq $(cat $D/governor), available: $(cat $D/available_frequencies)"
echo "freq_hz  cur_freq  pll_clk  soc_temp_before soc_temp_after  score  panfrost_errors"
for f in $*; do
  t0=$($T)
  [ $t0 -ge $LIMIT ] && { echo "STOP: SoC temp $t0 C >= $LIMIT before $f"; break; }
  e0=$(errs); setf $f; [ "$(cat $D/cur_freq)" = "$f" ] || { echo "STOP: could not set $f (cur $(cat $D/cur_freq))"; break; }
  pll=$(grep -E "^ *fout_g3d_pll" /sys/kernel/debug/clk/clk_summary | awk '{print $5}')
  [ "$pll" = "$f" ] || { echo "STOP: the PLL is at $pll, not $f (the request did not reach the clock)"; break; }
  out=$(timeout $((DUR+30)) glmark2-es2-drm --off-screen -b build:duration=5.0 -b texture:duration=5.0 -b shading:duration=5.0 -b bump:duration=5.0 -b effect2d:duration=5.0 -b function:duration=5.0 -b loop:duration=5.0 2>&1)
  rc=$?
  score=$(echo "$out" | sed -n 's/.*glmark2 Score: *\([0-9]*\).*/\1/p')
  e1=$(errs); t1=$($T)
  echo "$f  $(cat $D/cur_freq)  $pll  $t0  $t1  ${score:-none(rc=$rc)}  $((e1-e0))"
  if [ $((e1-e0)) -gt 0 ] || [ -z "$score" ]; then echo "STOP: errors or no score at $f"; echo "$out" | tail -5; dmesg | tail -12; break; fi
  [ $t1 -ge $LIMIT ] && { echo "STOP: SoC temp $t1 C >= $LIMIT after $f"; break; }
done
setf 343000000; echo simple_ondemand > $D/governor; echo "back to simple_ondemand, cur $(cat $D/cur_freq)"
