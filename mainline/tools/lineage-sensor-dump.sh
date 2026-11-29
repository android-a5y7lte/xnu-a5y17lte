#!/system/bin/sh
# Read-only dump of the S5K3P8 register space on LineageOS while its camera app streams (EVIDENCE 171).
# Usage (adb root shell, camera app open on the rear camera OR the front camera):
#   sh lineage-sensor-dump.sh rear  > /sdcard/sensor-rear.txt     # bus i2c-2, address 0x2d
#   sh lineage-sensor-dump.sh front > /sdcard/sensor-front.txt    # bus i2c-4, address 0x10
# Uses i2ctransfer (i2c-tools) if present; only READS (plus the 16-bit register address write that selects the read pointer).
case "$1" in
rear)  BUS=2; ADDR=0x2d ;;
front) BUS=4; ADDR=0x10 ;;
*) echo "usage: $0 rear|front"; exit 1 ;;
esac
command -v i2ctransfer >/dev/null || { echo "no i2ctransfer on this system"; exit 1; }
echo "# S5K3P8 on i2c-$BUS addr $ADDR, $(date)"
dump_range() {
	a=$(($1)); end=$(($2))
	while [ $a -lt $end ]; do
		hi=$(printf "0x%02x" $((a >> 8))); lo=$(printf "0x%02x" $((a & 255)))
		printf "%04x: " $a
		i2ctransfer -f -y $BUS w2@$ADDR $hi $lo r16 2>&1 | tr '\n' ' '
		echo
		a=$((a + 16))
	done
}
# identification, status, timing, exposure/gain, output size, PLL, test pattern, MIPI/format, vendor blocks
dump_range 0x0000 0x0040
dump_range 0x0100 0x0120
dump_range 0x0200 0x0240
dump_range 0x0300 0x0320
dump_range 0x0340 0x0360
dump_range 0x0380 0x03a0
dump_range 0x0400 0x0420
dump_range 0x0600 0x0620
dump_range 0x0800 0x0840
dump_range 0x0900 0x0920
dump_range 0x0b00 0x0b20
dump_range 0x1000 0x1020
dump_range 0x3000 0x3100
dump_range 0x3600 0x3700
dump_range 0xf400 0xf500
dump_range 0x6000 0x6040
