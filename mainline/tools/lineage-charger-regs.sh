#!/system/bin/sh
# S2MU004 (i2c-7, 0x3d) register logger for LineageOS, run next to lineage-charger-log.sh (EVIDENCE 180/209).
# Samples every 2 s for N seconds into /data/local/tmp/ref/charger-regs.txt. READ-ONLY single i2cget reads; it skips the
# charger interrupt registers 0x00-0x03 and the MUIC register range 0x65-0x67 (clear-on-read as far as we know) so the
# vendor driver does not miss cable events during the capture. Charger: 0x0a-0x2f (SC_STATUS0..5 and the control block),
# MUIC: only 0x60 (REV_ID) and 0xca (SW_CTRL). ADC/DEVICE_TYPE1-3/CHG_TYPE/APPLE (0x61-0x64, 0x68, 0x69) are NOT polled:
# DEVICE_TYPE1 and CHG_TYPE read 0x04 once after the cable event and 0x00 on every read after that (cleared on read, EVIDENCE 209),
# so polling them would take the value away from the vendor driver's interrupt handler.
N=${1:-360}; B=${2:-7}; F=/data/local/tmp/ref/charger-regs.txt; mkdir -p /data/local/tmp/ref
R="0a 0b 0c 0d 0e 0f 10 11 12 13 14 15 16 17 18 19 1a 1b 1c 1d 1e 1f 20 21 22 23 24 25 26 27 28 29 2a 2b 2c 2d 2e 2f 60 ca"
echo "# start $(date) N=$N bus=$B" > $F
i=0
while [ $i -lt $((N/2)) ]; do
  { printf "t=%s %s |" $((i*2)) "$(date +%H:%M:%S)"
    for r in $R; do printf " %s=%s" $r "$(i2cget -f -y $B 0x3d 0x$r 2>&1 | sed 's/^0x//')"; done
    echo "| attached=$(cat /sys/devices/virtual/sec/switch/attached_dev 2>&1) ilim=$(cat /sys/class/power_supply/ac/current_max 2>&1)/$(cat /sys/class/power_supply/usb/current_max 2>&1)"
  } >> $F
  i=$((i+1)); sleep 2
done
echo "# end $(date)" >> $F
