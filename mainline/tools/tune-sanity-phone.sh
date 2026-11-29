P0=/sys/devices/system/cpu/cpu0/cpufreq; P4=/sys/devices/system/cpu/cpu4/cpufreq; T=/sys/class/power_supply/s2mu004-fuel-gauge/temp
echo "kernel $(uname -r) up $(cut -d. -f1 /proc/uptime) s"
echo "cpu0 governor $(cat $P0/scaling_governor) max $(cat $P0/scaling_max_freq) cur $(cat $P0/scaling_cur_freq); cpu4 max $(cat $P4/scaling_max_freq); boost $(cat /sys/devices/system/cpu/cpufreq/boost)"
echo "available: $(cat $P0/scaling_available_frequencies)"
echo "gpu governor $(cat /sys/class/devfreq/11400000.gpu/governor) cur $(cat /sys/class/devfreq/11400000.gpu/cur_freq), vdd_cpu $(grep vdd_cpu /sys/kernel/debug/regulator/regulator_summary | head -1 | awk '{print $6}')"
dmesg -c > /dev/null
cat > /tmp/burn2.py <<'P'
import hashlib, time
end=time.time()+30; b=b"x"*4096
while time.time()<end: hashlib.sha256(b).digest()
P
echo "mixed load: 8 burners + glmark2 for ~35 s, temp $(cat $T)"
for i in 1 2 3 4 5 6 7 8; do python3 /tmp/burn2.py & done
timeout 60 glmark2-es2-drm --off-screen -b build:duration=8.0 -b texture:duration=8.0 -b shading:duration=8.0 2>&1 | sed -n 's/.*glmark2 Score: *\([0-9]*\).*/glmark2 score \1/p'
sleep 1; echo "cpu0 cur under load $(cat $P0/scaling_cur_freq) cpu4 $(cat $P4/scaling_cur_freq); temp $(cat $T)"
wait
echo "temp after $(cat $T)"
echo "errors:"; dmesg | grep -i -E "js fault|gpu reset|timeout|rcu.*stall|lockup|Oops|SError|vdd_cpu.*(fail|restrict)|cpufreq.*(fail|error)" | head -5; echo "(none above = clean)"
cat /sys/class/devfreq/11400000.gpu/trans_stat | tail -9
