# Galaxy A5 2017 (a5y17lte, Exynos 7880): mainline Linux / postmarketOS

Owner: Jimmy (GitHub android-a5y7lte). Read README.md (status) and
EVIDENCE.md (every hardware finding, in order) before changing anything.

## Device cheat-sheet (a5y17lte)
- RAM: 3 GB LPDDR4
- Screen: 1920x1080, 5.2" S6E3FA3 OLED
- Battery: 3000 mAh
- CPU: 8x Cortex-A53 up to 1872 MHz (Lineage parity via m22e)
- GPU: Mali-T830 MC3 via Panfrost (Mesa 26.3.1)
- MFC v10: HW decode for H.264/HEVC/VP8/VP9 bit-exact

## State (2026-10-19)
- Boot chain: Samsung S-Boot → mainline U-Boot v2026.10 → Linux v7.2 + our
  patches (mainline/patches) and DT (mainline/dts), FIT inside boot.img ramdisk.
- Passed on the phone: M1 console on screen, M2 keys, M3 eMMC read-only,
  M4 USB networking (NCM+ACM; phone 172.16.42.1, PC gets 172.16.42.2 by DHCP;
  `ssh root@172.16.42.1`, blank password; `scp -O` works; telnet on 23).
- M5a passed: distro kernel config, all partitions read-only (force_ro), SYSTEM = mmcblk0p19 (4848 MiB).
- Latest image: out/a5y17lte-mainline-m5a-boot.img (built by build-mainline.sh,
  reproducible: same commit -> same bytes).
- The MUIC (S2MU004, i2c-gpio on gpc1-0/1, addr 0x3d) must be switched to USB
  by `a5-diag muic` or the PC sees nothing (EVIDENCE 18c/18d).

## Next milestone: M5 postmarketOS install
- Target: SYSTEM partition (Jimmy's choice, 2026-10-19). Sailfish OS is
  installed (rootfs in USERDATA); Jimmy has the Sailfish boot.img and the
  original install files, and said it is fine if Sailfish breaks: he can
  reinstall. Still: don't touch USERDATA, and ask before each eMMC write.
- Start console-only (SSH + apk), UI (Phosh/Plasma Mobile) after touchscreen.

### Where we are (end of 2026-10-19)
- M5a PASSED on the phone (EVIDENCE 19a): SYSTEM = mmcblk0p19, 5083496448 B;
  EFS = mmcblk0p3, 20971520 B; USERDATA = mmcblk0p25.
- M5b rootfs (first build, 686817280 B, sha256 06e88091addeafbb…, written in
  M5c; superseded by the M5e rootfs below): ./build-pmos.sh -> ext4
  "pmOS_root", e2fsck clean, OpenRC (pinned: pmOS console UI now defaults to
  systemd), sshd + unudhcpd.usb0 + nftables, getty on ttyGS0, user "user" with
  ~/.ssh/id_ed25519.pub, password 147147 (placeholder; change with passwd).
  os-release says "Nura edge".
- M5c steps 1-2 DONE (TWRP, read-only): by-name
  /dev/block/platform/13540000.dwmmc0/by-name/{EFS,SYSTEM} -> p3/p19, sizes
  match. Backups in ~/a5-backup (NOT in git; EFS has the IMEI):
  EFS-p3.img sha256 5efb6122…, SYSTEM-p19.img sha256 17530cf1… (full list in
  ~/a5-backup/SHA256SUMS; phone and PC hashes match; e2fsck -fn clean).
- M5c step 3 DONE (EVIDENCE 21): root.img written to by-name/SYSTEM; read-back
  sha256 = 06e88091…, e2fsck 1.47 clean on the PC (TWRP's e2fsck 1.43 can't:
  orphan_file). EFS unchanged at 5f6cfe57… (it had changed before the write:
  modem nv_data, presumably a Sailfish boot; second backup
  EFS-p3-20261019-1440.img). TWRP mounts SYSTEM (/system_root) and EFS at
  startup, so later SYSTEM hashes change; check with e2fsck instead.
- M5e rootfs ON SYSTEM now (EVIDENCE 23, 23a): build/pmos/samsung-a5y17lte-root.img,
  688914432 B, sha256 bac1e0c6…, device-samsung-a5y17lte 3-r2, kernel pkg 7.2-r1.
  Written in M5e step 2b, read back and fsck'd clean. Restore point for the M5c
  rootfs: ~/a5-backup/SYSTEM-p19-pmos-m5c.img (first 686817280 B, sha256
  06e88091…, same as the M5c root.img).
- Rollback: `adb exec-in "dd of=<by-name>/SYSTEM bs=4M" < ~/a5-backup/SYSTEM-p19.img`
  (5 GB, won't fit in TWRP /tmp), then check for sha256 17530cf1….
- android-w0 merged into main (d3b6283).
- M5d PASSED (EVIDENCE 22a): Nura boots from SYSTEM read-only under a tmpfs overlay.
- M5e PASSED on the phone (EVIDENCE 24, 24b): out/a5y17lte-mainline-m5e-boot.img,
  sha256 e38f49cd… (commit 66ba460 fixed lock-except). Nura runs read-write on
  SYSTEM (mmcblk0p19) only; the other 24 partitions stay read-only, but the raw
  /dev/mmcblk0 node is writable then (no flag can avoid that). A 50 MB file
  (sha256 7558406d…f3b8) survived a hard reboot; SYSTEM pulled to the PC:
  e2fsck -fy clean. Known bug: `sudo reboot` in Nura hangs on the Samsung logo
  (recovery forces a reboot). TWRP automounts EFS, so its hash changes (now
  a65f32b8…) without Nura touching it.
- M5e steps 1-4 ALL DONE (EVIDENCE 23-25b): SYSTEM grown online from 168192 to
  1241088 blocks (4848 MiB), df -h / = 4.6G, 12% used; after a reboot the PC's
  e2fsck -fn on the pulled SYSTEM is completely clean (6802/532608 files,
  176027/1241088 blocks). resize2fs can't run on the live root (EBUSY:
  CONFIG_BLK_DEV_WRITE_MOUNTED is off), so use mainline/tools/ext4-grow.c
  (ioctl on the mount point; static binary build/ext4-grow-aarch64, not in git).
- Fixed bug: `sudo reboot` in Nura hung on the Samsung logo (repeatable);
  workaround: Volume Down + Power to force off, then power on. ROOT CAUSE FOUND
  (EVIDENCE 29, 2026-10-27): any DRAM write at 0x48000000-~0x48016000 makes the next
  plain reset hang S-Boot. Fix: DT reserved-memory sboot-reset@48000000 (128 KiB)
  and the kernel loaded at 0x48200000. m5f (out/a5y17lte-mainline-m5f-boot.img) PASSED:
  `sudo reboot` in Nura restarts cleanly. FIXED; the workaround is no longer needed.
- M5e step 5 PASSED (EVIDENCE 26): internet via PC NAT. PC: ip_forward, iptables
  MASQUERADE 172.16.42.0/24 -> wlp2s0 plus DOCKER-USER ACCEPTs for
  enx02a517000002 (Docker's FORWARD is DROP). Phone, RAM only, redo each boot:
  `ip route add default via 172.16.42.2 dev usb0`, a resolv.conf with
  nameserver 1.1.1.1 bind-mounted over /etc/resolv.conf (systemd-resolved stub
  conflict), clock via `date -u -s` (no RTC). `apk update` OK, 37182 packages.
  M5e (all 5 steps) is COMPLETE.
- Route/DNS/clock PERSISTENT (EVIDENCE 30, 2026-10-27): package 3-r3 has the
  a5y17lte-usbnet service (default route via the PC on usb0), real nameservers
  in resolv.conf; swclock + chronyd set the clock once the network works. Applied
  live on the phone and verified over `sudo reboot`; the PC's NAT is now
  a systemd service (tools/install-pc-nat.sh; a5y17lte-nat.service), untested over a
  PC reboot. Log in as `user` (sudo password
  147147), root SSH is off; no scp (use `ssh ... 'cat > f'`).
- M6 PASSED (EVIDENCE 31): touchscreen works on m6b (out/a5y17lte-mainline-m6b-boot.img,
  commit 867fa24): Zinitix ZT7538 as zinitix,bt538 at 0x20 on a bit-banged i2c-gpio
  bus (gpc2-0/1), supply tsp_avdd = gpd1-4, IRQ gpa0-5, /dev/input/event0, 2-finger
  multitouch checked with evtest. Also found: PMIC S2MPU05 at 0x66 on i2c-gpio
  gpm0-0/1 (not used by the touch IC on this board). Tools on the phone: i2c-tools,
  libgpiod, evtest (apk).
- M7 PASSED (EVIDENCE 32): Phosh 0.58 runs on Nura (m6c boot image, commit b6d5acd):
  greetd autologin of `user`, phoc pixman/software rendering on simpledrm, touch
  stable (touch IRQ must be level-triggered), scale 2 in /etc/phosh/phoc.ini,
  passcode = `user` password (147147). No trigger helper was needed (the panel
  refreshes by itself in HW TE mode). The phone's session files are copied to
  pmos/device-samsung-a5y17lte/phosh/ but NOT yet in the device package or
  build-pmos.sh; the phone's rootfs is now ahead of the one build-pmos.sh builds.
- ROOTFS WITH PHOSH PACKAGED AND ON THE PHONE (EVIDENCE 33, 2026-10-29): device package
  3-r4 (Phosh session, greetd autologin, phoc scale 2, services, tty1 getty off) ->
  build/pmos/samsung-a5y17lte-root.img (1483735040 B, sha256 fee7ccdb…4d52), written to
  SYSTEM from TWRP and verified by pulling it back (see EVIDENCE 33 about the zero
  tail), grown with ext4-grow to 1241088 blocks (4.6G, 3.3G free), `sudo reboot`
  tested: Phosh, route, clock, services all come back by themselves. Boot image is
  out/a5y17lte-mainline-m6c-boot.img. Writing SYSTEM: always compare a pull-back
  on the PC (TWRP's sha256sum disagreed on >1 GiB).
- WI-FI WORKS (EVIDENCE 35-36, 2026-10-29): Qualcomm QCA9377 over SDIO (mmc1), ath10k_sdio as a
  MODULE (CONFIG_MODULES=y; cfg80211, mac80211, ath10k are modules, rest built in), firmware from
  linux-firmware-ath10k and wireless-regdb in the rootfs. Boot image out/a5y17lte-mainline-m8c-boot.img
  (in git, no embedded firmware); rootfs built by build-pmos.sh (device package 3-r5, kernel package
  7.2-r2, 4a511b94…db38), written, grown to 4.6G and reboot-tested. Phone joined a 5 GHz AP
  (Jimmy entered the password in Phosh), udev autoloads the module, NM autoconnects, Wi-Fi is the
  default route and the USB/PC route is the fallback (metric 700). Not done: real MAC address (placeholder
  00:03:7f:50:00:01), board data (generic board.bin; Samsung's bdwlan30.bin is in the SYSTEM backup),
  host-wake IRQ, throughput/stability tests, power saving, Bluetooth (UART, hci_qca). The first
  boot after flashing m8c had no USB link (PC: error -71 enumeration), fixed by replug + restart;
  cause unknown. FWEMBED=1 in build-mainline.sh still embeds the firmware (image then not for git).
  The "for next session" list below stays paused until Jimmy resumes it.
- BUTTONS WORK (EVIDENCE 38, 2026-10-29): Home = gpio-keys KEY_LEFTMETA (Phosh overview);
  recents = KEY_APPSELECT and back = KEY_ESC from a new Abov A96T316 touch-key driver (kernel
  patches 0008 binding + 0009 driver, probed empirically then checked against the vendor driver,
  which Jimmy allowed us to read read-only from a Timeshift copy of the Sailfish tree; nothing
  was copied). It needed a real S2MPU05 PMIC node (7.2 mainline driver, bit-banged on gpm0-0/1,
  only ldo32 "vtouch_2.8v" = controller supply and ldo35 "vtouch_3.3v" = key LED supply
  described) and `regulator_ignore_unused` on the command line. The buttons light for ~1 s on a
  press via the a5y17lte-keyled service (python3). Boot image out/a5y17lte-mainline-m9c-boot.img
  (in git). The rootfs IMAGE (build/pmos, fd3c63ce…5fe8, device pkg 3-r7, kernel pkg 7.2-r3) has the
  service and is ON the phone (EVIDENCE 39): written, verified by pull-back, grown to 4.6G, reboot-tested.
- sleep-inhibitor FIXED (EVIDENCE 37): no CONFIG_SUSPEND, so it is out of the default runlevel.
- DISPLAY SURVEY DONE (EVIDENCE 40): DSIM is samsung-dsim-compatible (Exynos7870 offsets), DECON_F is a
  register family mainline lacks (new driver; map decoded in EVIDENCE 40), panel S6E3FA3 brightness is Samsung
  dynamic-AID (not DCS 0x51); backlight comes with the display driver. Jimmy allowed reading the vendor DECON
  register files and the S6E3FA3 panel driver read-only (nothing copied). Plan: DECON take-over DRM driver first,
  then DSIM + panel (brightness, power, AOD). AOD exists on this phone (ALPM/HLPM panel modes).
- BACKLOG (Jimmy): double-tap-to-wake with the screen off (touch IC wake mode, needs the panel/DECON work and suspend).
- PARKED (Jimmy, 2026-10-30): haptic vibration. The kernel side works (m9d: `gpio-vibrator` on gpd2-3, FF_RUMBLE device, the pad
  really goes high) but the motor never buzzes, not with LDO34/LDO35 on, and not under the vendor driver in TWRP
  either (EVIDENCE 45). Open: whether the motor is dead on this unit, or the vendor `sec_vib` driver (not read) switches
  something else. To resume: ask Jimmy whether the phone ever vibrated in Android/Sailfish, and whether reading the
  vendor sec_vib driver read-only is OK. The vibrator DT node and CONFIG_INPUT_GPIO_VIBRA stay in the tree.
- BACKLOG (Jimmy, 2026-10-30): DeX/Ubuntu-Touch-style desktop mode on an external screen, switching to a desktop layout
  automatically when connected. CHECKED FIRST (EVIDENCE 44): a wired USB-C display (DisplayPort Alt Mode) is NOT possible
  on this board (USB 2.0 only, no video-out IP, no USB-C PD/CC chip). Feasible variants: wireless display (Miracast over
  the QCA9377's Wi-Fi P2P, or a remote-desktop/streaming approach) and a desktop-style Phosh layout when a keyboard/mouse
  is attached over USB OTG (the port is already `dr_mode = otg`); both need the display driver and are far off.
  Also wanted (Jimmy): while docked the phone's own screen becomes a trackpad/mouse surface. That part does not depend
  on the video link: it is a touch-to-pointer mode (touchscreen events turned into relative pointer motion, taps
  and two-finger scroll, e.g. via a uinput virtual mouse or a compositor/Phosh feature), so it could be built
  and used with any second screen (wireless display) once the display driver and uinput exist (the kernel has no
  CONFIG_INPUT_UINPUT yet).
- BACKLOG (Jimmy, 2026-10-30): battery (fuel gauge and charger; Phosh shows a red/empty battery now). Vendor DT hint:
  the S2MU004 MFD at I2C 0x3d on the MUIC bus (i2c-gpio gpc1-0/1, IRQ gpa2-7, already used for the MUIC USB switch) contains
  the charger, the fuel gauge and the flash/torch gpios (flash gpc0-2, torch gpc0-3); mainline v7.2 has
  `s2mu005-fuel-gauge` (the next chip) but nothing for the S2MU004, so this is a new MFD + charger + fuel-gauge
  driver set, with the battery profile (capacity, curves) to get from the vendor sources; power_supply
  also feeds the Phosh battery icon and charge status; ties into the MUIC (cable detection).
- BACKLOG (Jimmy, 2026-10-30): Bluetooth. The QCA9377 combo's Bluetooth side: vendor DT `bluetooth { compatible =
  "qca,qca6174"; BT_EN gpd4-2, BT_WAKE gpd5-1, BT_HOST_WAKE gpa1-6 }`, powered with the Wi-Fi supply
  (cnss_dcdc_en); firmware files in the SYSTEM backup: `rampatch_tlv_tf_1.1.tlv`, `nvm_tlv_tf_1.1.bin`; mainline
  `hci_qca` (`qcom,qca6174-bt`) over a UART (which one is still to find), Rome-TF 1.1 firmware naming to check.
- BACKLOG (Jimmy, 2026-10-30, not urgent): try desktop GNOME Shell as an alternate session (instead of Phosh) for
  experimentation. Notes for later: greetd would need a second session entry/selection (today `/etc/greetd/config.toml`
  autologins `a5-phosh-session`); mutter/GNOME Shell wants working GLES (software llvmpipe on this phone will be slow, a
  GPU driver would help a lot); pmOS has `gnome-shell-mobile`/`mutter-mobile` forks (the vendored meta package conflicts
  with phosh's gnome-session pieces), and the touch layout is not meant for desktop GNOME, so expect to need
  the keyboard/mouse (USB OTG) or the trackpad idea above. Keep Phosh as the default.
- BACKLOG (Jimmy, 2026-10-30): all sensors (accelerometer, proximity, gyroscope, light, compass, ...). Vendor DT
  hint: they sit behind a sensor-hub MCU, `ssp,STM32F` on SPI 2 (spi@13930000, MISO/MOSI/SCK/SSN pins, reset
  `MCU_RST_N(SSP_RST)` on gpf4-2); mainline has no SSP/sensor-hub driver, so this is one hub driver
  (plus firmware loading questions) rather than one driver per sensor; ties into auto-rotate and
  proximity screen-off in Phosh.
- DISPLAY DRIVER WORKS (EVIDENCE 47-56, 2026-10-31): m10j (patches 0010/0011, `DECON=1 MILESTONE=... ./build-mainline.sh`) shows Phosh through
  our DECON hand-off driver: shmem shadow planes, damage rectangles copied (ARGB8888, offset to each rectangle's position) into S-Boot's
  framebuffer at 0x67000000; fast and clean, plus a **software-dimming backlight device** (`/sys/class/backlight/exynos7880-decon`, pixel scale
  applied in the copy) that Phosh's brightness slider drives (Jimmy confirmed). m9e = same config/DT with the driver off (simpledrm). Findings:
  the display DMA only reaches low RAM (< 0x80000000), a new IDMA base address needs IDMA +0x1c bit 0, `/dev/mem` maps managed RAM cacheable,
  Phosh blanks the CRTC after idle and wakes on the power button only. m10 images need the CMA module set in the rootfs (installed on SYSTEM).
  PANEL COMMANDS DO NOT WORK from Linux (EVIDENCE 52-55): S-Boot's DSIM/D-PHY config equals the vendor's bit for bit, a full DECON+DSIM+panel
  bring-up prototype (python via /dev/mem, vendor order, gpd3-4 = panel reset) gets every command to drain and the DECON to send frames (SW trigger),
  but the panel stays black and never answers reads (error report 0x8004); no command ever had a visible effect. Untested: panel supplies LCD_3P0/LCD_1P8
  (S2MPU05 LDOs, numbers unknown), the PCD pad pinctrl, D-PHY reset / PMU PHY power. So real brightness/AOD/power-off are open; software dimming is the stand-in.
- BATTERY WORKS (read-only) (EVIDENCE 57, 2026-10-31): m11b (patches 0012-0016): `s2mu004-fuel-gauge` (the mainline s2mu005-battery driver with an S2MU004 variant,
  gauge on its own bit-banged bus i2c-4 = gpc4-0/1 at 0x3b, alert gpa0-3) and `s2mu004-charger` (new driver, USB line power online, polled) show up in UPower and Phosh
  (icon, charging state, percentage, temperature, energy and time estimates from a `simple-battery` DT node: 3000 mAh, 4.35 V). The charger input limit stays at the USB
  default 500 mA (slow charging, ~10 h from empty): raising it per cable type needs cable detection (the MUIC type registers read 0 after the boot-time manual MUIC
  switch), still open and not safe to guess. Not verified: the unplug/replug transition. Battery was at ~1 % (3.5 V) when last seen: keep the phone charging.
- STATE (2026-11-24): SYSTEM = pmOS edge rootfs of EVIDENCE 100/101 (pmaports 7ebb67fe, Phosh 0.59, device pkg 3-r12, kernel pkg 7-r8; audio/Bluetooth packages now in the device package; grown to 4.5G, reboot-tested; Wi-Fi network must be re-entered, no 6-digit auto-unlock any more). Old rootfs image kept as build/pmos/samsung-a5y17lte-root-m14f-2026-11-07.img.zst (472 MB). The PC disk is 100 % full. Older state follows. (2026-11-07, end of day): BOOT = m14f (display, battery, Wi-Fi, Bluetooth, sensor-hub SPI test node, audio DMA/I2S/card; no DYNAMIC_DEBUG), SYSTEM = the packaged rootfs
  (device pkg 3-r11, kernel pkg 7-r7, Bluetooth + alsa-utils + pipewire-spa-bluez/-pulse/-tools hand-installed on top, not yet in the packages), Wi-Fi and Bluetooth work. Fallback BOOT images in git: m14c (no reset driver), m13b, m12b.
  `~/a5-backup` no longer exists (SYSTEM/EFS backups gone; the old rollback note does not work), rollback = rebuild with ./build-pmos.sh.
- AUDIO (EVIDENCE 80-98): the earpiece plays a tone: PipeWire -> card "A5-Test" (simple-audio-card, I2S0, dummy S/PDIF codec) -> PL330 (patches 0017-0020, reset controller for the audio blocks) -> mixer S1402X -> codec COD3026x (7-bit 0x04
  on i2c-1). The mixer routing, codec power sequences and the PMU pad-retention release are still userspace scripts (mainline/tools/audio-test.sh + codec-seq, pmu-aud-pad; run as root, tools pushed to /tmp, gone at every reboot; PipeWire keeps the ALSA device
  open, so play through PipeWire/paplay; one sudo per ssh command). The loudspeaker is an NXP TFA9896 amplifier (I2C bus gpc9-0 SDA / gpc9-1 SCL, 0x34, ID 0x1b96): it powers up and sees the I2S clocks, but stays silent until its DSP is started
  (container /vendor/etc/Tfa9896.cnt in the Timeshift copy of hadk; NXP's open driver would be the reference). No sound drivers for mixer/codec yet.
- STATE (2026-11-28): BOOT = m16a (out/a5y17lte-mainline-m16a-boot.img, 6321e56c...b0339: touch edge margin fix, patches 0030/0031, DT `zinitix,edge-margin = <30>`; the controller leaves 30 units unused at each edge, EVIDENCE 107), SYSTEM = rebuilt rootfs (device pkg 3-r14, kernel pkg 7.2-r10, Phosh 0.59, GNOME Software + apk plugin, Firefox ESR + mobile-config-firefox with DoH prefs because the home network tampers with plain DNS for this phone, EVIDENCE 116; sha256 a5841d23...52b46), grown to 4.5G, reboot-tested. Audio services start from a5-phosh-session (volume keys work). Re-flash from TWRP with `mainline/tools/reflash-mainline.sh check|boot|system` (images + hashes in ~/a5-reflash, not in git). PC builds need `sudo -v` first. Vibration PARKED again (EVIDENCE 109/113/147, pad-retention release of every group tried 2026-11-28, no buzz: the motor works under LineageOS 22.2, cause on our side unknown; next step would be dumping Lineage's live regulator/GPIO/PMU state while it vibrates). After every rootfs flash: ext4-grow, wallpaper, store catalogue, Wi-Fi password.
- STATE (2026-11-30, MFC hardware video decode DONE): the Exynos MFC v10 (mainline s5p-mfc + our patches 0056-0059; firmware s5p-mfc-v10.fw from Lineage, a Samsung blob NOT in git, copy in ~/a5-reflash/lineage-firmware; DT `mfc` node + 144 MiB shared-dma-pool at 0x53000000; the MFC SysMMU 0x12c90000 must be bypassed from userspace after every boot, see mainline/tools/mfc-bringup-phone.sh) decodes H.264, HEVC, VP8 and VP9 bit-exact against software (EVIDENCE 195-201); VP9 1080p runs at ~147 fps (6x real time) for 0.4 s of CPU per 500 frames. MPEG-4 untested (test file artefact). The VP8/VP9 bug was the dropped first buffer (patch 0058). YOUTUBE HARDWARE DECODE WORKING (EVIDENCE 207): Epiphany 50.6 (WebKitGTK/GStreamer 1.28.9) picks `v4l2vp9dec` (rank 257) on the MFC by itself; local 1080p60 VP9 file: 1 drop / 1174 frames (0.09 %), CPU ~7 % busy, GPU stays at 343 MHz; YouTube's own stutters are network-bound (~2 Mbps), not GPU/decoder. The old "Panfrost upload ceiling" only applies to mpv's `--vo=gpu --hwdec=v4l2m2m-copy` path (810 of ~1200 drops on the same file). BOOT = m23e (out/a5y17lte-mainline-m23e-boot.img, sha256 1c30e776...2b2) but its default `hide_nv21=1` BREAKS ffmpeg/mpv hardware decode (silent software fallback, EVIDENCE 206): run `echo 0 > /sys/module/s5p_mfc/parameters/hide_nv21` after boot, or use the fallback m23d (out/a5y17lte-mainline-m23d-boot.img, 8194a811...5def85, same driver, NM12+NM21 both listed). SYSTEM = rootfs r17 + mpv (hand-installed). Daily fallback BOOT m19f. Check every hwdec claim with `--msg-level=vd=v` or the MFC interrupt count.
- STATE (2026-12-01, CAMERA + FLASH WORK, supersedes the camera lines below): BOOT on the phone = m24m (out/a5y17lte-mainline-m24m-boot.img, sha256 02d767b8...067c1e; kernel patches 0001-0070, EVIDENCE 231-237), SYSTEM = rootfs r23 (still the old one: Wi-Fi password etc.). Rootfs r25 is BUILT, not flashed: ~/a5-reflash/samsung-a5y17lte-root-r25.img (sha256 75dd3247...bfdcd; kernel pkg 7.2-r26, device pkg 3-r24, megapixels 2.1.0-r13 from pmos/megapixels with 4 patches). Camera facts: both S5K3P8 sensors work (the "black frames" of earlier notes were a test artefact: changes appear 3-4 frames later, EVIDENCE 226); Bayer pattern is GBRG (0065); the CSIS delivers MIPI packed RAW10 (pGAA, stride 2896, 0064); exact buffer size (0062); rear PDAF tail disable (0063); CMA 128 MiB in the DT; rear lens motor AK7372 via ak7375.c (0067/0069, focus 0..1023, 0 = infinity, 380 = 50 cm, 740 = 20 cm; DT lens-motor@c on the rear ROM bus, supply gpd4-4) held by /usr/lib/a5y17lte/vcm-hold from the wrapper /usr/bin/a5y17lte-megapixels (FOCUS in /etc/a5y17lte/camera.conf); flash/torch LED = mainline leds-ktd2692 on gpd3-2 as `white:flash` (0066 pin as output, 0068 flash current 20 %, 0070 software flash-off timer: the chip never ends a flash by itself; DT: torch max ~100 mA, flash 0.5 s). Megapixels runs with software GL (launcher: LIBGL_ALWAYS_SOFTWARE=1; its GL preview faults the Mali, `Failed to choose spill node`), config BGGR->GBRG10P, rear Rotate 270, front Rotate 90 + Mirror (front orientation/mirror still to be confirmed by a test), patches: no abort on a missing thumbnail, exposure limit from the sensor range, DNG written without row padding, grey-world white balance + softer curve. The phone has no RTC: after every boot the date is Nov 29 until the network sets it, so new photos are named IMG20261129... (use ls -t carefully). Open: colour tint (needs a neutral target for a real calibration), front brightness, macro mode, volume-key shutter, CLI trigger, Wi-Fi/wallpaper/store catalogue after the r25 flash, the Mali shader faults (EVIDENCE 218), pushing the commits.
- CAMERA QUALITY CHECK (EVIDENCE 238, 2026-12-01 00:35): both cameras are usable for snapshots (sharp, upright, no streaks, front exposure fine), colour is still tinted (whites pink, skin blue-grey, shadows teal); `dcraw_emu -k 64` (the DNG has no BlackLevel, the pedestal is 64) improves contrast and should go into postprocess.sh; video does not work (no ffmpeg for mpegize.py). The phone clock was right again at 00:33 (network time).
- NEXT SESSION (camera, Jimmy 2026-12-01 night): do NOT flash r25 yet. First (1) front camera still dark: check the exposure cap/gain path and whether Megapixels' AE ramps on the front, confirm the front mirror with a photo of a paper with asymmetric letters (e.g. "FR7"), consider a brightness-adaptive tone curve in postprocess.sh for dark scenes; (2) rear green-cyan tint: white-balance calibration from a blank white sheet under a lamp (Jimmy offered), maybe the rear EEPROM AWB data (i2c-7 0x50, vendor cal map V002, vendor tree read-only) and tuning dcraw multipliers on the photos in ~/a5-camera/megapixels (not in git); (3) volume-key shutter (evdev grab + D-Bus/GAction capture, to check in Megapixels' main.c), a CLI/D-Bus shutter trigger, (4) macro toggle (vcm-hold: SIGUSR1 or a key toggles 380 <-> 740), (5) `-k 64` in postprocess.sh, (6) ffmpeg (or a gst muxer) for video. Only then flash r25 (SYSTEM) and redo Wi-Fi password/wallpaper/store catalogue. Commits are NOT pushed (9 ahead of origin/main at 9808202).
- STATE (2026-11-30, night; supersedes the 'late' note below where they differ): BOOT = m24b (patches through 0061), SYSTEM = rootfs r23 (device pkg 3-r23, kernel pkg 7.2-r18; sha256 99434ba2...c0fdbc; ~/a5-reflash/samsung-a5y17lte-root-r23.img; EVIDENCE 220), grown to 4.5G, cold-boot verified (mfc, charge, thermal, cpufreq, keyled, usbnet, btfw, greetd). Still to redo on it: Wi-Fi password, wallpaper, store catalogue. Next package bump is 3-r24 (adds v4l-utils; not built).
  - CAIRO FIX SHIPPED IN r23 (EVIDENCE 217/218/220): GTK4 apps drawing with GskGLRenderer fault the Mali-T830 (`panfrost js fault INSTR_INVALID_ENC`, a failed job leaves the old frame = the Settings -> About and GNOME Software scroll glitches). a5-phosh-session exports GSK_RENDERER=cairo (phoc stays on the GPU), so Settings and Software are clean (Jimmy confirmed). Epiphany keeps the GL renderer through an XDG launcher override (`env -u GSK_RENDERER epiphany`): cairo made its YouTube player unresponsive. Override via /etc/a5y17lte/session.conf.
  - OPEN, separate investigation: the INSTR_INVALID_ENC faults themselves (also seen from Epiphany/WebKit and Firefox GL; phoc and gnome-calculator never fault; same shader repeats inside a burst). Plan in EVIDENCE 218: capture the failing shader (PAN_MESA_DEBUG=trace,sync), rule out the shader cache, other Mesa versions, upstream reports.
  - YOUTUBE HW DECODE VIA EPIPHANY + MFC, measured: 1080p24 VP9 on r23: 0 dropped of 1800 (26 MFC irq/s, CPU ~31 %); on r22 0 of 2021/905/209/747; 1080p60 VP9 clean only in the earlier short samples on rootfs r17 (0/292, 0/236) and the local 1080p60 file (EVIDENCE 207); no long 1080p60 YouTube run on r22/r23 yet. gst-launch with fakesink is slow (CPU copy of every frame, EVIDENCE 216): benchmark with waylandsink, not fakesink.
  - FAST CHARGING: the time-based charge policy in the image was tested live with a wall charger (EVIDENCE 215): 1800/2100 mA after 6 s without a host, back to 500/450 mA when the PC returned (log-confirmed; battery current not captured that time, 1.66 A was measured in EVIDENCE 211). Open edge: a USB host with no traffic and no ping reply looks like a wall charger (`charge_mode=usb` overrides).
  - RAM (EVIDENCE 221): all 3072 MiB seen; MemTotal 2533 MiB. The 372 MiB `framebuffer@67000000` no-map carve-out (0x67000000-0x7e3fffff) is mostly unused: the DECON driver uses only 8 MiB at 0x67000000, 0x68000000-0x6f000000 (vendor modem_if) and 0x6fd00000-0x78000000 are zero, the rest is stale data of the previous OS. Up to ~356 MiB are reclaimable. m25a stage A (branch m25a-fb-shrink, out/a5y17lte-mainline-m25a-boot.img, sha256 2a8081b7...7990, copy in ~/a5-reflash) shrinks the carve-out to 16 MiB and releases 128 MiB (0x68000000-0x70000000); BUILT, NOT FLASHED, NOT TESTED: next session, BOOT only, then 10x `sudo reboot` + a cold boot (a display or reboot hang = TWRP, flash m24b back); stage B (the other 228 MiB) only after that. m24b is the fallback.
  - CAMERA WORKS ON THE FRONT SENSOR (EVIDENCE 226, 2026-11-30): the "flat black" frames were a test artefact. Register changes reach the output only 3-4 frames after the write (the old captures stopped after 3 frames) and the default exposure (coarse 0x200, gain 0x20) is nearly black in a dim room. With the vendor per-frame set (0x0104 hold, exposure 0x0202/0x021E, frame length 0x0340, gains 0x0204/0x020E, release) the level follows exposure and gain, the sensor test pattern shows up exactly (solid 0x2c0 = 704, bars, off = 64), and a long exposure (0xe00, 16x) gave a real front image (mainline/camera/front-first-image-2026-11-30.png: ceiling and lamp). The rear camera (PDAF setfile B) still gives banded garbage (surplus lines/geometry, EVIDENCE 165/167). Next: exposure/gain controls with the 4-frame delay in a real capture app (Megapixels/GStreamer), auto exposure, rear geometry. The EVIDENCE 183/223/224 matching work remains valid (nothing was wrong on the sensor or receiver side).
- STATE (2026-11-30, late): a5y17lte-mfc OpenRC service added as device package 3-r20 (MFC SysMMU bypass before greetd, hide_nv21=0 from /etc/conf.d/a5y17lte-mfc): hand-tested working on the phone, reboot verification pending (wait for battery above 30 %, it was 9 % at 500 mA). m24b (patches 0060 V4L2_FIELD_NONE + 0061 settable charger input/fast-charge current, EVIDENCE 209/210) built but UNFLASHED and untested (out/a5y17lte-mainline-m24b-boot.img, sha256 6ed8cc7e...fc87e8; supersedes m24a 123cb288...). FAST CHARGING WORKS (EVIDENCE 211): m24b + rootfs r17 are ON the phone; the a5y17lte-charge service (device pkg 3-r21, not built; script run by hand so far) raised a wall charger to 1800/2100 mA (battery +1.66 A) and kept a PC port at 500 mA; the policy keys on usb0 traffic / UDC changes / ping, not on the MUIC or the UDC state alone. The rootfs on the phone is r17 without the hand-installs of 2026-11-30; rootfs r22 (device pkg 3-r22 = charge + MFC services, MFC firmware, Epiphany/GStreamer/mpv/glmark2 in depends, kernel pkg 7.2-r18 with patches through 0061; sha256 e9d5d614...4b18, ~/a5-reflash/samsung-a5y17lte-root-r22.img, EVIDENCE 213; supersedes r21) is built but NOT flashed. build-pmos.sh now copies the MFC firmware (A5_MFC_FW, default ~/a5-reflash/lineage-firmware/mfc_fw.bin, a Samsung blob not in git) into the finished image; the 3-r20 rootfs is NOT built yet (needs `sudo -v` first) and NOT on the phone. The phone's SYSTEM has the init script and runlevel entry by hand. Always pass MILESTONE to build-mainline.sh (without it the git-tracked m5e image is overwritten).
- STATE (2026-11-28, night): after the Lineage dump (EVIDENCE 151-153) the phone was restored: BOOT = m19f, SYSTEM = rootfs r15 re-written (EVIDENCE 154: whole-image hash differs only in superblock/journal/metadata blocks, e2fsck on a complete pull NOT done), Nura booted. Not yet done on it: ext4-grow, wallpaper, store catalogue, Wi-Fi password; all phone-only leftovers are gone. Camera/sensor-hub/vibration facts from Lineage are in mainline/lineage-dump/ and EVIDENCE 147-153.
- STATE (2026-11-28, evening): BOOT = m19f (out/a5y17lte-mainline-m19f-boot.img, sha256 37320b07...d1d36, DECON=1; m19b + touch fix: lift-off debounce 50 ms plus EXIST-only frames kept alive, patches 0041/0042, numbers keypad confirmed clean by Jimmy, EVIDENCE 143-146; m19b = audio fix only): m18x CPU frequency scaling (cpufreq-dt, ondemand default, schedutil built in, OPPs up to 1482 MHz, EVIDENCE 126-132) plus the AUDIO CLOCK FIX: the I2S ran at 81.3 kHz (RCLK came from the 166.56 MHz APB clock, not AUD_PLL); the I2S is the exynos5420 (v6) register layout (RCLKSRC = IISMOD bit 10), DT `samsung,exynos5420-i2s` + assigned-clock-parents, patch 0040 (EVIDENCE 136-140). YouTube and tones are clean now (Jimmy confirmed). SYSTEM = rootfs r15 (kernel pkg built from 7.2-r12; the repo has 7.2-r15 with patches through 0040, device pkg 3-r15; build-pmos.sh adds the user to group `pipewire`, untested). Phone-only leftovers: alsa-lib-dev, /usr/bin/a5-phosh-session logs Phosh to /tmp/phosh-session.log (EVIDENCE 142, revert before the next rootfs), test tools in /tmp (RAM). Governor tuning (ondemand up_threshold 60, min clock) is live only.
- GPU (2026-11-28, EVIDENCE 118-122): BOOT = m17a (out/a5y17lte-mainline-m17a-boot.img, 4ce681f3...1511b: CMU_G3D + Mali-T830 nodes, Panfrost as a module loaded by hand); SYSTEM = rootfs r15 (sha256 1645fc52…, device pkg 3-r15, kernel pkg 7.2-r12), Panfrost autoloads and renders; the hang was CONFIG_PM=n leaving the MMU IRQ mask at 0 (patches 0034/0035). Phosh still software-rendered. S-Boot already leaves the G3D domain on and the GPU PLL at 343 MHz; no power-domain node on purpose. Test with mainline/tools/gpu-test.sh.
- AUDIO WORKS, PACKAGED (EVIDENCE 103-106, 2026-11-24): BOOT = m15f (out/a5y17lte-mainline-m15f-boot.img, sha256 1b47f840…, `DECON=1 MILESTONE=m15f ./build-mainline.sh`, commit ae6c90d), SYSTEM = the rebuilt rootfs (build/pmos/samsung-a5y17lte-root.img, sha256 56be787b…, kernel pkg 7.2-r9 with patches 0023-0029, device pkg 3-r12, Phosh 0.59), grown to 4.5G. Mixer driver (0021/0022), COD3026x codec (0023/0024, platform driver on the reserved I2C address 0x04), TFA9896 loudspeaker amp (0025/0026: mainline tfa989x with the DSP bypassed; 0027/0028: the codec powers it as a third output; 0029: all outputs start off). Earpiece, headphones and loudspeaker all play from PipeWire with NO userspace scripts; on a fresh user state PipeWire picks the "Speakers" port (it drives `Speaker Switch` / `Headphone Switch` itself), sink 40 %, unmuted. Speaker is mono (left channel) and runs without the DSP's speaker protection: keep levels moderate. Not done: headset detection (switch ports by hand in Phosh), the earpiece has no PipeWire port (only for calls), left/right.
- HANG RISKS (audio work froze the phone twice): never read or write an audio block while its reset bit is held (DISPAUD_CFG 0x148f1000), never poll the PL330 registers during playback; recovery = force power off, then the TWRP route (memory note).
- NEXT: (1) real drivers for the mixer and the COD3026x codec (earpiece/headphones first) plus a proper sound card and the 512 x fs I2S clock, (2) put the hand-installed packages, the pad release and the audio setup in the device package, (3) the TFA9896 start for the loudspeaker,
  (4) the sensor hub (SPI answers only junk, EVIDENCE 74/75), real panel brightness/AOD (panel commands do nothing yet), GPU, haptics (parked), brightness persistence, Bluetooth leftovers (wake lines, real address), a rootfs rebuild once more is in.

## Roadmap after M5 (Jimmy, 2026-10-19)
Two OSes on ONE mainline kernel + DT: Nura/postmarketOS (primary, on SYSTEM)
and, later, open-source Android (AOSP) — no Samsung vendor blobs, which only
work with Samsung's 3.18 kernel.
- Shared kernel milestones, in order: touchscreen → Phosh on Nura; real 7880
  CMU clock driver; display (DECON/DSI, mandatory for Android's
  drm_hwcomposer); GPU (Mali-T830 via Panfrost, after G3D power domain, clock
  and vdd_g3d — MrLu1z's gpu-test branch has the node values but does not
  build and lacks power-domain/clock/regulator); battery, audio, Wi-Fi.
- Then binder/Android kernel options → Waydroid on Nura (first Android apps).
- Then a GloDroid-style AOSP device for a5y17lte (Mesa/Panfrost,
  drm_hwcomposer, minigbm) on the same kernel, on a partition/SD card that
  does not replace Nura on SYSTEM.
- Known limits for both OSes: no modem (Shannon, no mainline driver → no
  calls/SMS/data) and no camera, for now.

## Rules
- Test images keep the eMMC read-only (/sys/block/mmcblk0/force_ro = 1;
  BLKROSET alone never covered the partitions, EVIDENCE 19). Any eMMC write
  needs Jimmy's explicit OK first.
- Never touch ~/hadk or ~/sfos (Sailfish build trees).
- Work in small milestones; each one is flashed and tested on the phone
  (TWRP → Install Image → Boot), with a photo/log recorded in EVIDENCE.md.
- Kernel patches: `Assisted-by: Claude:<model>` trailer, no AI Signed-off-by
  (Documentation/process/coding-assistants.rst); run checkpatch.
- Commits: author Jimmy <fakeandroit@gmail.com>.
- iOS/XNU direction is closed; don't resume it. uniLoader forbids AI agents
  (its AGENTS.md); don't modify it.

## Build
./setup.sh (clones upstream/: linux, u-boot, k7880 reference, xPack GCC,
unicorn, pmaports, pmbootstrap), then ./build-userspace.sh and
./build-mainline.sh (boot image, reproducible), then ./build-pmos.sh (pmOS
rootfs; needs sudo). U-Boot must be linked with GNU ld (xPack), not ld.lld.
