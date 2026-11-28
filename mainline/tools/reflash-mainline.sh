#!/bin/bash
# Re-flash the mainline port (BOOT + SYSTEM) from TWRP with the RAM-disk-in-pieces method (EVIDENCE 107d, 110).
#   reflash-mainline.sh check     only look: TWRP present, by-name sizes, image hashes (writes nothing)
#   reflash-mainline.sh boot      write BOOT (mmcblk0p10) and read it back
#   reflash-mainline.sh system    write SYSTEM (mmcblk0p19) in 3 pieces through /tmp on the phone, then read the whole thing back
# Writes the eMMC: only run it when Jimmy says so. Images: ~/a5-reflash (copies; hashes in SHA256SUMS).
set -u
R=${R:-$HOME/a5-reflash}
# BOOT_IMG / BOOT_SHA can be overridden: BOOT_IMG=~/a5-reflash/a5y17lte-mainline-m17a-boot.img BOOT_SHA=... reflash-mainline.sh boot
BOOT_IMG=${BOOT_IMG:-$R/a5y17lte-mainline-m16a-boot.img}; BOOT_SHA=${BOOT_SHA:-6321e56c6d80ad5da0a82d7d19ce39d852779c3c04e85214ae670f2f4e1b0339}
SYS_IMG=${SYS_IMG:-$R/samsung-a5y17lte-root.img};        SYS_SHA=${SYS_SHA:-a5841d237746d0222d06c5cffcc1e793d0f31423f3bcc161e5e454ee0fd52b46}
BY=/dev/block/platform/13540000.dwmmc0/by-name
BOOT_SIZE=33554432; SYS_SIZE=5083496448
die() { echo "STOP: $*" >&2; exit 1; }

pre() {
	[ "$(adb get-state 2>/dev/null)" = recovery ] || die "phone is not in a recovery with adb (TWRP)"
	for n in BOOT SYSTEM; do adb shell "test -e $BY/$n" || die "$BY/$n missing: partition layout changed, do not write"; done
	[ "$(adb shell "blockdev --getsize64 $BY/BOOT" | tr -d '\r')" = $BOOT_SIZE ] || die "BOOT size differs from $BOOT_SIZE"
	[ "$(adb shell "blockdev --getsize64 $BY/SYSTEM" | tr -d '\r')" = $SYS_SIZE ] || die "SYSTEM size differs from $SYS_SIZE (repartitioned?)"
	[ "$(sha256sum < $BOOT_IMG | cut -d' ' -f1)" = $BOOT_SHA ] || die "boot image hash wrong"
	[ "$(sha256sum < $SYS_IMG | cut -d' ' -f1)" = $SYS_SHA ] || die "rootfs image hash wrong"
	echo "pre-checks ok"
}

flash_boot() {
	local n; n=$(stat -c %s $BOOT_IMG)
	adb push $BOOT_IMG /tmp/boot.img >/dev/null || die push
	[ "$(adb shell "sha256sum /tmp/boot.img" | cut -d' ' -f1)" = $BOOT_SHA ] || die "hash on phone differs"
	adb shell "dd if=/tmp/boot.img of=$BY/BOOT bs=4M 2>&1; sync; rm /tmp/boot.img"
	[ "$(adb shell "head -c $n $BY/BOOT | sha256sum" | cut -d' ' -f1)" = $BOOT_SHA ] || die "BOOT read-back on the phone differs"
	[ "$(adb exec-out "dd if=$BY/BOOT bs=4M 2>/dev/null" | head -c $n | sha256sum | cut -d' ' -f1)" = $BOOT_SHA ] || die "BOOT read-back on the PC differs"
	echo "BOOT written and verified"
}

flash_system() {
	local size blk p1=152320 p2=152320 p3 off=0 n want got W
	size=$(stat -c %s $SYS_IMG); blk=$((size/4096)); p3=$((blk-p1-p2)); W=$(mktemp -d)
	for n in $p1 $p2 $p3; do
		dd if=$SYS_IMG of=$W/piece bs=4096 skip=$off count=$n status=none
		want=$(sha256sum < $W/piece | cut -d' ' -f1)
		adb push $W/piece /tmp/piece >/dev/null || die "push failed at block $off"
		got=$(adb shell "sha256sum /tmp/piece" | cut -d' ' -f1)
		[ "$want" = "$got" ] || die "hash mismatch on the phone at block $off"
		adb shell "dd if=/tmp/piece of=$BY/SYSTEM bs=4096 seek=$off count=$n 2>&1; sync; rm /tmp/piece"
		echo "piece at block $off ($n blocks) written"
		off=$((off+n))
	done
	rm -rf $W
	echo "read-back of the whole image (about 11 minutes, do not reboot the phone meanwhile) ..."
	got=$(adb exec-out "dd if=$BY/SYSTEM bs=4M 2>/dev/null" | head -c $size | sha256sum | cut -d' ' -f1)
	[ "$got" = $SYS_SHA ] || die "SYSTEM read-back differs: $got"
	echo "SYSTEM written and verified ($got)"
}

case "${1:-}" in
check) pre ;;
boot) pre && flash_boot ;;
system) pre && flash_system ;;
*) echo "usage: $0 check|boot|system" >&2; exit 2 ;;
esac
