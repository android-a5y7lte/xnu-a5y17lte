#!/system/bin/sh
# Charger / MUIC logger for LineageOS: samples every 2 s for N seconds into /data/local/tmp/ref/charger-log.txt (read-only), EVIDENCE 180
N=${1:-360}; F=/data/local/tmp/ref/charger-log.txt; mkdir -p /data/local/tmp/ref
P=/sys/class/power_supply; S=/sys/devices/virtual/sec/switch
echo "# start $(date) N=$N" > $F
i=0
while [ $i -lt $((N/2)) ]; do
  { echo "## t=$((i*2)) $(date +%H:%M:%S)"
    for s in ac usb otg wireless s2mu004-charger; do echo "$s: online=$(cat $P/$s/online 2>&1) type=$(cat $P/$s/type 2>&1) current_max=$(cat $P/$s/current_max 2>&1) voltage_max=$(cat $P/$s/voltage_max 2>&1) health=$(cat $P/$s/health 2>&1) status=$(cat $P/$s/status 2>&1) charge_type=$(cat $P/$s/charge_type 2>&1) input_current=$(cat $P/$s/input_current_limit 2>&1)"; done
    b=$P/battery
    echo "battery: status=$(cat $b/status) health=$(cat $b/health) cap=$(cat $b/capacity) volt_now=$(cat $b/voltage_now) cur_now=$(cat $b/current_now) cur_avg=$(cat $b/current_avg 2>&1) temp=$(cat $b/temp) charge_type=$(cat $b/charge_type 2>&1) src=$(cat $b/batt_charging_source 2>&1) cur_ua_now=$(cat $b/batt_current_ua_now 2>&1) cur_ua_avg=$(cat $b/batt_current_ua_avg 2>&1) inbat_v=$(cat $b/batt_inbat_voltage 2>&1) hicur_usb=$(cat $b/batt_high_current_usb 2>&1) tune_in=$(cat $b/batt_tune_input_charge_current 2>&1) tune_fast=$(cat $b/batt_tune_fast_charge_current 2>&1)"
    echo "switch: adc=$(cat $S/adc) attached_dev=$(cat $S/attached_dev) usb_state=$(cat $S/usb_state) usb_sel=$(cat $S/usb_sel) vbus=$(cat $S/vbus_value) afc_disable=$(cat $S/afc_disable)"
    fg=$P/s2mu004-fuelgauge; echo "fg: volt=$(cat $fg/voltage_now 2>&1) cur=$(cat $fg/current_now 2>&1) cap=$(cat $fg/capacity 2>&1)"
  } >> $F 2>&1
  i=$((i+1)); sleep 2
done
echo "# end $(date)" >> $F
