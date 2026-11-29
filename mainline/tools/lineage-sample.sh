#!/system/bin/sh
# usage: sample.sh LABEL SECONDS  -- samples GPU/CPU/thermal/devfreq state twice per second (read-only), EVIDENCE 177
L=$1; N=$2; O=/data/local/tmp/ref/dyn; mkdir -p $O; F=$O/$L.txt
G=/sys/devices/11400000.mali
echo "# $L $(date) every 0.5 s for $N s" > $F
echo "t gpu_clock gpu_util gpu_vol cpu0 cpu4 temp0 temp1 temp2 mif int disp cam" >> $F
i=0; max=$((N*2))
while [ $i -lt $max ]; do
  echo "$i $(cat $G/clock) $(cat $G/utilization) $(cat $G/vol) $(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq) $(cat /sys/devices/system/cpu/cpu4/cpufreq/scaling_cur_freq 2>/dev/null) $(cat /sys/class/thermal/thermal_zone0/temp) $(cat /sys/class/thermal/thermal_zone1/temp) $(cat /sys/class/thermal/thermal_zone2/temp) $(cat /sys/class/devfreq/17000010.devfreq_mif/cur_freq) $(cat /sys/class/devfreq/17000020.devfreq_int/cur_freq) $(cat /sys/class/devfreq/17000030.devfreq_disp/cur_freq) $(cat /sys/class/devfreq/17000040.devfreq_cam/cur_freq)" >> $F
  i=$((i+1)); sleep 0.5
done
{ echo "== time_in_state"; cat $G/time_in_state; echo "== gpu_status"; cat $G/gpu_status; echo "== power_state"; cat $G/power_state; echo "== dvfs locks"; cat $G/dvfs_max_lock_status $G/dvfs_min_lock_status; echo "== cooling"; for c in /sys/class/thermal/cooling_device*; do echo $(cat $c/type) $(cat $c/cur_state); done; echo "== mali dmesg"; dmesg | grep -i -E "mali|gpu" | tail -30; } >> $F 2>&1
echo sampled
