#!/system/bin/sh
# Read-only collection of static state on LineageOS (EVIDENCE 176). Never touches debugfs regmap of the PMU, mcu_*, calibration or selftest nodes.
O=/data/local/tmp/ref; rm -rf $O; mkdir -p $O/gpu $O/display $O/thermal $O/charger $O/mfc $O/ect $O/system
rd() { for f in "$@"; do [ -f "$f" ] && { printf "== %s\n" "$f"; cat "$f" 2>&1 | head -200; }; done; }
# ---- ECT (DVFS/ASV/thermal tables of the AP)
for f in /sys/kernel/debug/ect/*; do cat $f > $O/ect/$(basename $f).txt 2>&1; done
# ---- GPU
G=/sys/devices/11400000.mali
( for a in asv_table clock core_mask debug_level down_staycount dvfs dvfs_governor dvfs_max_lock_status dvfs_min_lock_status dvfs_period dvfs_table gpu_status gpuinfo highspeed_clock highspeed_delay highspeed_load js_ctx_scheduling_mode js_scheduling_period js_timeouts lp_mem_pool_max_size lp_mem_pool_size mem_pool_max_size mem_pool_size polling_speed power_policy power_state reset_timeout soft_job_timeout thermal_max_lock time_in_state utilization vol trace_level; do rd $G/$a; done ) > $O/gpu/mali-sysfs-idle.txt
rd /sys/kernel/debug/mali/quirks_jm /sys/kernel/debug/mali/quirks_mmu /sys/kernel/debug/mali/quirks_sc /sys/kernel/debug/mali/quirks_tiler /sys/kernel/debug/mali/serialize_jobs /sys/kernel/debug/mali/regs_history_enabled /sys/kernel/debug/mali/regs_history_size > $O/gpu/mali-debugfs.txt
cat /sys/kernel/debug/mali/gpu_memory >> $O/gpu/mali-debugfs.txt 2>&1
for d in /sys/class/devfreq/*; do echo "== $d"; for a in governor available_governors available_frequencies cur_freq min_freq max_freq polling_interval; do printf "%s: %s\n" $a "$(cat $d/$a 2>&1 | head -3)"; done; cat $d/trans_stat 2>&1 | head -30; done > $O/system/devfreq-idle.txt
# ---- thermal
( for z in /sys/class/thermal/thermal_zone*; do echo "== $z"; for a in type temp mode policy available_policies passive sustainable_power k_po k_pu integral_cutoff slope offset; do [ -f $z/$a ] && printf "%s: %s\n" $a "$(cat $z/$a 2>&1)"; done; for t in $z/trip_point_*_temp; do b=${t%_temp}; printf "%s: %s %s hyst %s\n" $(basename $b) "$(cat ${b}_type 2>&1)" "$(cat $t 2>&1)" "$(cat ${b}_hyst 2>&1)"; done; ls $z | tr "\n" " "; echo; done
  for c in /sys/class/thermal/cooling_device*; do echo "== $c"; for a in type cur_state max_state; do printf "%s: %s\n" $a "$(cat $c/$a 2>&1)"; done; cat $c/stats/time_in_state_ms 2>/dev/null | head -20; done
  for t in /sys/devices/10130000.tmuctrl_*; do echo "== $t"; ls $t | tr "\n" " "; echo; done ) > $O/thermal/thermal.txt 2>&1
for t in /sys/devices/10130000.tmuctrl_*; do for f in $t/*; do [ -f $f ] && [ "$(basename $f)" != uevent ] && printf "%s: %s\n" $f "$(cat $f 2>&1 | head -3)"; done; done >> $O/thermal/thermal.txt 2>&1
# ---- display
rd /sys/class/backlight/panel/brightness /sys/class/backlight/panel/actual_brightness /sys/class/backlight/panel/max_brightness /sys/class/backlight/panel/bl_power /sys/class/backlight/panel/type /sys/devices/14830000.decon_f/psr_info /sys/devices/14830000.decon_f/vsync /sys/devices/14830000.decon_f/graphics > $O/display/display-sysfs.txt
cat /sys/kernel/debug/decon/debug > $O/display/decon-debug.txt 2>&1
cat /sys/kernel/debug/decon/disp_dump > $O/display/decon-disp_dump.txt 2>&1
ls -R /sys/devices/14830000.decon_f /sys/devices/decon_board 2>&1 | head -80 > $O/display/decon-tree.txt
# ---- charger / power supply (attribute files only)
for d in /sys/class/power_supply/*; do echo "== $d"; for f in $d/*; do [ -f $f ] && case $(basename $f) in uevent|*_dump|reg*) ;; *) printf "%s: %s\n" $(basename $f) "$(cat $f 2>&1 | head -2 | tr '\n' ' ')";; esac; done; done > $O/charger/power_supply-idle.txt 2>&1
# ---- MFC and video nodes
for v in /sys/class/video4linux/*; do printf "%s: %s\n" $(basename $v) "$(cat $v/name 2>&1)"; done > $O/mfc/video-nodes.txt
ls -l /dev/video* /dev/m2m1shot* >> $O/mfc/video-nodes.txt 2>&1
ls -R /sys/devices/12c30000.mfc0 2>&1 | head -60 > $O/mfc/mfc-tree.txt
ls -l /vendor/firmware /vendor/etc/*mfc* /system/vendor/firmware 2>&1 | head -60 > $O/mfc/firmware-files.txt
# ---- system context
cp /sys/firmware/fdt $O/system/live.dtb 2>&1
cat /proc/cmdline > $O/system/cmdline.txt; cat /proc/interrupts > $O/system/interrupts.txt; cat /proc/version > $O/system/version.txt
cat /proc/iomem > $O/system/iomem.txt 2>&1; cat /proc/clocks > $O/system/clocks.txt 2>&1
dmesg > $O/system/dmesg-full.txt 2>&1
getprop > $O/system/getprop.txt 2>&1
cat /sys/kernel/debug/regmap/*/name 2>/dev/null | head -20 > $O/system/regmap-names.txt
ls /sys/kernel/debug/regmap > $O/system/regmap-dirs.txt
ls -R /sys/kernel/debug/pm_qos 2>/dev/null | head -20 > $O/system/pm_qos-tree.txt; cat /sys/kernel/debug/pm_qos/* 2>/dev/null | head -80 >> $O/system/pm_qos-tree.txt
for p in /sys/devices/system/cpu/cpu*/cpufreq; do echo "== $p"; for a in scaling_governor scaling_min_freq scaling_max_freq scaling_cur_freq scaling_available_frequencies scaling_available_governors cpuinfo_max_freq; do printf "%s: %s\n" $a "$(cat $p/$a 2>&1)"; done; done > $O/system/cpufreq-idle.txt 2>&1
echo done; du -sh $O
