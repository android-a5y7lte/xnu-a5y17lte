# Galaxy A5 2017 (a5y17lte, Exynos 7880): evidence log

> **Direction change (2026-10-18):** the XNU/iOS investigation (sections 1–8) is closed. The project now targets **mainline Linux / postmarketOS** booted by mainline U-Boot (sections 13+). The hardware facts in sections 9–12 apply unchanged.

Every claim below was checked against source on 2026-10-18. Sources are in `upstream/`.

| Source | Version |
|---|---|
| Apple XNU | `apple-oss-distributions/xnu`, tags xnu-4570.1.46, xnu-6153.141.1, xnu-8792.81.2, xnu-12377.121.6 |
| UniLoader | `ivoszbg/uniLoader` @ bdc0f6d (2026-10-13) |
| Device kernel | `Exynos7880-Linux/android_kernel_samsung_universal7880`, branch hybris-17.1 (DTS + configs only) |

## 1. XNU has a Cortex-A53 target (BCM2837 / Raspberry Pi 3)

| Tag | Files mentioning BCM2837 |
|---|---|
| xnu-4570.1.46 (first public ARM64) | 0 |
| xnu-6153.141.1 | 11 |
| xnu-8792.81.2 | 10 |
| xnu-12377.121.6 (latest) | 0 — removed |

In xnu-8792.81.2:

- `makedefs/MakeInc.def:32` sets `SUPPORTED_ARM64_MACHINE_CONFIGS = BCM2837 T6000 T8101 T8103 VMAPPLE`.
- `pexpert/pexpert/arm64/board_config.h:90` defines a BCM2837 board: 4 CPUs, 1 cluster, KPC off.
- `pexpert/arm/pe_serial.c:493` contains the `PI3_UART` mini-UART driver.
- `osfmk/arm64/start.s:689` routes the BCM2837 timer interrupt to FIQ before the MMU is turned on.
- `#ifndef BCM2837` skips lines exist in `osfmk/kern/startup.c:729` and `iokit/Kernel/IOStartIOKit.cpp:81`.

**Conclusion:** use xnu-8792.81.2 as the base. It is the newest release that still has the A53 board path.

## 2. XNU already speaks the Samsung UART

`pe_serial.c` (`APPLE_UART`) programs `rULCON0` and `rUTRSTAT0`, the Samsung s3c/exynos UART register layout. It binds to the device-tree compatible string `"uart-1,samsung"` (line 877) when `enable-legacy-serial` is set.

The 7880 has two UARTs, both `samsung,exynos-uart`:

- `uart@13810000` (exynos7880.dtsi:335)
- `uart@13820000` (exynos7880.dtsi:348)

**Conclusion:** the serial driver should mostly work as-is once the device tree points at 0x13820000. This still needs proving on hardware.

## 3. The interrupt controller does NOT match — main porting work

- **Exynos 7880:** GICv2 (`arm,cortex-a15-gic`) at `0x106E1000` (distributor) and `0x106E2000` (CPU interface). Source: exynos7880.dtsi:270.
- **XNU:** the only GIC code is GICv3, under `HAS_GIC_V3` for VMAPPLE (`pexpert/arm/pe_fiq.c:15`, `VMAPPLE.h:40`). It uses redistributors, which GICv2 does not have.
- **XNU interrupt-controller drivers:** only abstract classes and examples ship (`IOInterruptController.h`, `PassthruInterruptController.h`, `Examples/drvGenericInterruptController`). Apple's real AIC driver is closed source.

**Required work:**

- Write a GICv2 backend for `pe_fiq.c`, which handles timer FIQs.
- Write a GICv2 `IOInterruptController` for device IRQs.
- **Risk:** Samsung's EL3 monitor may own GIC Group 0 (FIQ). If so, the timer must go through IRQ instead. Verify on hardware.

## 4. Timer, CPUs, power

- **Timer:** `arm,armv8-timer` at 26 MHz, using PPIs 13/14/11/10. XNU arm64 already uses the generic timer. Set `timebase-frequency` = 26000000 in the Apple device tree.
- **CPUs:** 8× `arm,cortex-a53` in two clusters (cpu@0..3 and cpu@100..), started via `enable-method = "psci"` with `method = "smc"`. BCM2837 is 4 CPUs in 1 cluster, so for the first boot use one CPU only. SMP later needs PSCI CPU_ON.

## 5. Memory and display

- **RAM:** `0x40000000` size `0x3E400000`, plus `0x80000000` size `0x80000000` (a5y17lte_common.dtsi:21,26). The gap at 0x7E400000 is reserved by firmware.
- **Display:** DECON at `0x14830000` (exynos7880.dtsi:1406), the same base UniLoader already uses for a3xelte (Exynos 7580). The A5 framebuffer is 1080×1920. Its physical address is unknown; read it from DECON window registers at runtime or from the device.

## 6. UniLoader

- Boots Linux only. A search for xnu, mach-o, boot_args and darwin found nothing.
- Supported Exynos SoCs: 7420, 7570, 7885, 8895, 9610, 9810, 990. There is no 7880 SoC or board.
- `board/samsung/board-a3xelte.c` is a close template: same DECON base and the same simplefb approach.

**Required work:**

- Add an Exynos 7880 SoC and an a5y17lte board.
- Add an XNU payload path: load the Mach-O, build `boot_args` (with Video = framebuffer), build an Apple-format flattened device tree from the facts above, then jump.

## 7. Samsung firmware

`hybris-a5y17lte_defconfig` has `CONFIG_TIMA_LKMAUTH=y` but no `CONFIG_UH*` or `CONFIG_RKP*`. That suggests no EL2 hypervisor sits in the way of a non-Linux kernel. Unconfirmed until tested on hardware.

## 8. iOS 7.1.2 kernelcache (experiment track)

- Not verified yet. That needs the iPhone 5s IPSW and reverse engineering.
- The expected blockers, still unconfirmed:
  - an Apple-format device tree from iBoot,
  - AIC-only interrupt handling inside closed kexts,
  - Cyclone implementation-defined system registers, which trap on a Cortex-A53.

## 9. Boot image and framebuffer facts used in step 1

- **Boot image packaging.** Mainline U-Boot packages for a5y17lte with:
  - `mkbootimg --base 0x40000000 --kernel_offset 0 --ramdisk_offset 0x01000000 --tags_offset 0x100 --pagesize 2048 --second_offset 0xf00000`
  - no dt.img
  - its docs say stock S-Boot ignores the offsets (docs.u-boot.org, board/samsung/axy17lte)
- **UART.** U-Boot's `exynos78x0.dtsi` uses UART2 at `0x13820000` (`samsung,exynos4210-uart`), matching section 2.
- **Framebuffer at `0x67000000`.** Every sibling Exynos S-Boot of this generation uses it:
  - uniLoader `board-j4lte.c` (7570) and `board-a3xelte.c` (7580)
  - mainline `exynos7870-j5y17lte.dts` (2026-03 patch)
  - U-Boot `exynos7870-on7xelte` (1080×1920, same as the A5)

  The 7870 J5 also has the identical DRAM bank `0x40000000 + 0x3e400000`.

  **Not yet confirmed on the A5.** The step 1 image prints the IDMA base-address registers to settle it.
- **DECON trigger.** `HW_SW_TRIG_CONTROL` is at offset `0x70` (`decon_7880/regs-decon.h:92`), the same as 7570/7885, so the same `0x1281` write is used.

## 10. Step 1 results (emulated, 2026-10-18)

- **Test setup.** The real `out/a5y17lte-step1-boot.img` runs in Unicorn 2.1.4 (QEMU CPU core, Cortex-A53 model).
- **Results:**
  - The image self-relocates to `0x47000000` and halts in `wfe` after 35.0M instructions.
  - Tested at load addresses `0x40000000`, `0x40080000` and `0x40001000`. The framebuffer is byte-identical in all three.
- **MMIO touched:** only DECON `0x14830070` (write `0x1281`), DECON WIN0-3, and IDMA0-5 `+0x74`. No other hardware.
- **Not proven by emulation:** real S-Boot entry state, real register values, and real scan-out. That is the phone test.

## 11. Hardware result 1 (phone, 2026-10-18 02:27)

**Result.** After flashing `a5y17lte-step1-boot.img`, the Samsung "Galaxy A5 / powered by android" logo stayed on screen for more than 2 minutes. There was no uniLoader text.

**Explanation.**

- The panel is **MIPI command mode with hardware TE trigger** (`exynos7880.dtsi` decon_f: `psr_mode = <2>`, `trig_mode = <0>`).
- In command mode the panel keeps its own frame memory and only updates when DECON is triggered (`decon_reg_7880.c:611` `decon_reg_set_trigger`).
- Step 1 wrote `0x1281` once, before drawing, and never triggered again. So any drawing could not reach the panel.

**Inconclusive.** This does not show whether the code ran.

**Fix (step 1b):**

- DECON is put in software trigger, with `TRIG_AUTO_MASK` and one `SW_TRIG` frame per printk line.
- Then the board reboots via PMU `SWRESET` (`0x106B0400` = 1, from `S5E7880-pmusfr.h:161` and `exynos-reboot.c:72,299`) after 30 s.
- A self-reboot proves execution even with no picture.

**Emulated:** 333 frames fired, all text drawn, the reset write reached, and no other MMIO touched.

## 12. Hardware result 2: step 1b WORKS on the phone (2026-10-18)

Photo: `evidence/hw-step1b-2026-10-18.jpg`. uniLoader built 02:28:46 (commit 79cdfbe) ran on the real a5y17lte. All text and the R G B W bars are visible.

**Display and loader**

| Reading | Meaning |
|---|---|
| Text visible on screen | S-Boot runs a raw uniLoader from the boot partition. The command-mode trigger fix works. |
| Bars appear in R G B W order | The framebuffer is `0x67000000`, 1080×1920, ARGB8888. **Confirmed.** |
| DECON TRIG = `0x1000` | The SW_TRIG bit self-clears after a frame. |
| WIN0 = `0xffff0121` (enabled); WIN1-3 = `0x300` (off) | Only window 0 is in use. |
| IDMA1 (`0x14822000`) ADDR_Y0 = `0x67000000`; IDMA0 = 0 | S-Boot scans out through **IDMA G1**, not G0. |

**CPU state at hand-off**

| Register | Value | Meaning |
|---|---|---|
| CurrentEL | **EL1** | We are handed control at EL1, the level XNU's `start.s` expects. EL2 is not available to us. |
| MIDR | `0x410fd034` | Cortex-A53 r0p4. |
| MPIDR | `0x80000000` | Boot CPU is cluster 0, core 0. |
| **CNTFRQ_EL0** | **0** | Firmware never set it, and EL1 cannot. XNU must take the 26 MHz timer from the device tree (`timebase-frequency`, `pexpert/arm/pe_identify_machine.c:85`), never from CNTFRQ. |
| DAIF | `0x2c0` | D, I and F masked; SError unmasked. |
| SCTLR_EL1 | `0x30c5183c` | MMU off (M=0); C and I bits set. Leftover cache state from S-Boot means XNU's entry must clean/invalidate before enabling the MMU. |
| TCR_EL1 | `0x0000002000000020` | Leftover from S-Boot; ignored because the MMU is off. |
| VBAR_EL1 | `0x43e00800` | S-Boot's vectors are at 0x43e00000. XNU and its device tree must not be placed over that region before XNU installs its own vectors. |
| ID_AA64PFR0 | `0x2222` | EL0-3 implemented. GIC field = 0, so no GICv3 system registers. **This confirms a memory-mapped GICv2 only** (section 3). |
| ID_AA64MMFR0 | `0x1122` | 40-bit physical addresses, 16-bit ASIDs. **TGran16 = 0, so the 16 KB page granule is unsupported**; only 4 KB and 64 KB work. |

**Page size check in XNU 8792**

- 16 KB pages come from `__ARM_16K_PG__`, defined only in `H13.h:73` and `VMAPPLE.h:44`.
- `BCM2837.h` does not define it, so the A53 target uses `ARM_PGSHIFT 12` (4 KB, `proc_reg.h:1149-1152`). This matches the hardware.
- The iOS 7.1.2 (A7) kernel also uses 4 KB pages.

**Reboot (confirmed by Jimmy, 11:37)**

- The phone reboots by itself about every 30 s and loops back into step 1b.
- This shows that PMU `SWRESET` (`0x106B0400` = 1) works from EL1.
- It also shows that the physical counter runs at about 26 MHz, so the 26 MHz timer from the device tree is correct.

## 13. Mainline Linux, milestone 1: sources and decisions (2026-10-18)

**Base versions:** Linux **v7.2** (8d3ae5928, 2026-08-16), U-Boot **v2026.10** (55084065).

**What mainline already has.** In v7.2 the 7870 sibling has:

- `exynos7870.dtsi`, `clk-exynos7870.c` and 7870 pinctrl
- five phones: a2corelte, j5y17lte, j6lte, j7xelte, on7xelte

There is no 7880 support yet.

**7880 compared with 7870.** Taken from the Samsung `pwrcal S5E78x0-sfrbase.h` files and the DTS.

| Block | Status |
|---|---|
| CMU PERI, FSYS, G3D, DISPAUD, ISP, MFCMSCL, CPUCL0/1 | Same addresses |
| UARTs, MMC, USB, I2C, DECON, pinctrl ALIVE/FSYS/TOUCH | Same addresses |
| CMU_MIF | 7870 has one at 0x10460000; 7880 has CMU_MIF0 at 0x10450000, CMU_MIF1 at 0x10550000 and CMU_CCORE at 0x10680000 |
| GIC | 0x104E1000 on 7870 vs **0x106E1000** on 7880 |
| PMU | 0x10480000 on 7870 vs **0x106B0000** on 7880 |
| MIF pinctrl | 0x10530000 on 7870 vs 0x10630000 on 7880 |

A full port needs a 7880 clock-driver variant. Milestone 1 needs no clocks.

**Cross-checks against independent sources:**

- **CNTFRQ.** Mainline `exynos7870.dtsi` hard-codes `clock-frequency = <26000000>` with the comment "Non-updatable, broken stock Samsung bootloader does not configure CNTFRQ_EL0". This matches our hardware reading CNTFRQ_EL0 = 0 (section 12).
- **Reboot modes.** On the 7880, Samsung `sec_ext.h` puts INFORM3 at PMU+0x80C, and `sec_reboot.c` uses prefix 0x12345670 with the codes download=1, recovery=4, bootloader=0xd. These are identical to the mainline 7870 `syscon-reboot-mode` values.

**Display.** The panel is MIPI command mode (`psr_mode = <2>`, `trig_mode = <0>`).

- Samsung `decon_reg_configure_trigger` (decon_reg_7880.c:384) sets HW_TRIG_EN, and `decon_reg_set_trigger` unmasks HW_TRIG_MASK.
- So the init writes HW_SW_TRIG_CONTROL = 0x10 (HW trigger, unmasked, no auto-mask). This is a **hypothesis to be confirmed on the phone**.
- The fallback is step 1b's software trigger (0x1000 then 0x1100) through /dev/mem.

**Memory.** Taken from Samsung `exynos7880-rmem.dtsi`.

- Bank 0 is 0x40000000 + 0x3E400000; bank 1 is 0x80000000 + 0x80000000.
- 0x7E400000–0x80000000 is secure DRAM.
- M1 marks every Samsung carve-out no-map, plus 0x67000000–0x7E400000 (framebuffer, modem, gnss and ION).

**U-Boot facts (v2026.10):**

- **DRAM banks.** `board/samsung/common/board.c` sizes DRAM as 12×256 MB from 0x40000000 using `get_ram_size()`.
- **Memory fixup.** U-Boot rewrites the kernel's `/memory` node to those banks, **including the secure hole**. M1's DTS therefore lists `secure-dram@7e400000` as no-map explicitly. This was confirmed in emulation: the fixed-up `/memory` has 12 contiguous banks, and every no-map node survives.
- **Boot command.** `bootcmd=source $prevbl_initrd_start_addr:bootscript` (include/configs/exynos78x0-common.h). S-Boot's ramdisk carries a FIT that contains the boot script.
- **Load address.** `a5y17lte_defconfig` is linked at 0x40001000 and is **not** position-independent. S-Boot's real load address is unknown, so M1 enables `CONFIG_POSITION_INDEPENDENT` ("almost any 4K aligned address").
- **Toolchain.**
  - **ld.lld cannot link U-Boot's arm64 image.** `arch/arm/cpu/armv8/u-boot.lds` places `.bss ADDR(.rela.dyn) (OVERLAY)`. ld.lld put `__bss_start` at 0x0, so U-Boot computed `Monitor len: c00086d0`, reserved about 3 GB, and wrote below RAM. This was found in emulation with a DEBUG build.
  - **GNU ld fixes it.** The xPack aarch64-none-elf GCC 14.2.1-1.1 (ld 2.43.1, sha256 a2c9731f…b117, matching the release .sha) gives `__bss_start` 0x40067a60 and `__bss_end` 0x40071120.

## 14. Milestone 1 build and emulation (2026-10-18)

**Image.** `out/a5y17lte-mainline-m1-boot.img` contains:

- **kernel:** u-boot.bin (491 KB)
- **ramdisk:** FIT (5.8 MB) holding the Linux 7.2 Image (6,078,472 B, sha256 33ebee32…), the DTB, the initramfs (nolibc init) and the boot script

**Emulation** (`tools/emulate_uboot.py`, log in `out/emulated-uboot-m1.log`):

- U-Boot was started at 0x40080000, 0x40001000 and 0x40000000, with the FIT at 0x41000000 and at 0x5A000000.
- In every combination U-Boot:
  - printed `DRAM: 3 GiB`
  - ran the FIT boot script and verified all sha256 hashes
  - loaded the kernel at 0x48000000 (`ARMd` magic), the initrd at 0x4FFFF000 and the FDT at 0x4FFFB000
  - jumped to Linux with x0 = the FDT

**Limit.** Unicorn cannot follow Linux past `__enable_mmu`: it raises an unhandled prefetch abort (exception type 3). Linux itself is therefore unverified until the phone test.

**What the phone test shows:**

- Text appearing before t = 15 means the TE hardware refresh works.
- Text appearing only at t = 15 means the software refresh works and TE does not.
- The phone landing in TWRP at t = 180 means the reboot-mode node works.
- If the screen shows nothing and the phone never reboots, Linux did not reach init.

## 15. Hardware result: mainline milestone 1 BOOTS on the phone (2026-10-18)

**Test.** Image `a5y17lte-mainline-m1-boot.img` (sha256 e51aeb39…cb778e). Photos:

- `evidence/hw-mainline-m1-phaseA-2026-10-18.jpg`
- `evidence/hw-mainline-m1-phaseB-2026-10-18.jpg`

A video was also taken.

| Observation | Meaning |
|---|---|
| S-Boot loaded U-Boot and the FIT, and Linux ran | The whole boot chain works on hardware. |
| `CPU: All CPU(s) started at EL1` | All CPUs started at EL1. |
| `cpus : 0-7` | All 8 Cortex-A53 cores came up via PSCI `smc`, both clusters. |
| `Memory: 2596712K/3145728K available (… 544660K reserved)`; MemTotal 2602468 kB | The no-map carve-outs are honoured. |
| `/soc@0/interrupt-controller@106e1000` probed | GIC at 0x106E1000 works. |
| `clocksource: Switched to clocksource arch_sys_counter` | The 26 MHz timer from the DT works. |
| `simple-framebuffer 67000000.framebuffer: fb0`, format a8r8g8b8, 1080x1920x32, linelength 4320; `Console: … 67x60` | The boot framebuffer works as a Linux console. |
| `Run /init as init process` | Userspace reached; no panics or oopses on screen. |
| **Phase A counter visible at t = 9 s**, before the software refresh started | **The panel refreshes by itself** with DECON HW_SW_TRIG_CONTROL = 0x10 (HW/TE trigger, unmasked, no auto-mask). The hypothesis in section 13 is **confirmed**. |
| At t ≈ 180 the phone **rebooted straight into TWRP** (Jimmy, 2026-10-19 00:27) | `syscon-reboot` (PMU+0x400) and `syscon-reboot-mode` (INFORM3 = 0x12345674) both work under Linux. |

**Still open:** the exact load addresses S-Boot uses (TWRP readings not taken yet). They didn't matter here, because position-independent U-Boot coped.

## 16. Milestone 2: keys (built and tested 2026-10-19)

**7880 pin control.** Taken from the Samsung universal7880 `drivers/pinctrl/samsung/pinctrl-exynos.c`, `exynos7880_pin_banks0..7`.

- The bank types are identical to the 7870's: `bank_type_5` for ALIVE, `bank_type_4` for the rest.
- Differences from the 7870:

| Controller | Difference |
|---|---|
| ALIVE (0x139F0000) | Adds `gpa3` (5 pins, 0x0a0, wake-up EINT 0x0c). `etc0`, `etc1` and `gpq0` have no EINT. |
| TOP | Adds `gpd5` (5 pins, 0x180, EINT 0x30). |
| Controller 1 | CCORE (gpm0, 0x10630000) replaces the 7870's MIF. |

- **Kernel patches** in `mainline/patches/`, applied to v7.2 on branch `a5y17lte`:
  1. `dt-bindings: pinctrl: samsung: add exynos7880 compatibles`
  2. `pinctrl: samsung: add Exynos7880 support` (full 8-controller table)

  Both pass `checkpatch.pl`; the only flag is the intentional missing Signed-off-by. They follow `Documentation/process/coding-assistants.rst`: an `Assisted-by:` tag, and no AI sign-off.
- **Wake-up interrupts.** Taken from the Samsung `exynos7880.dtsi` pinctrl_0 node:
  - SPI 0–15 serve as the per-pin interrupts for gpa0 and gpa1
  - SPI 16 is the muxed wake-up interrupt for gpa2 and gpa3

  This matches the mainline 7870 layout.
- **Keys.** Taken from the Samsung `exynos7880-a5y17lte_common.dtsi`:
  - Power gpa0-0 (KEY_POWER 116)
  - Volume Down gpa2-1 (114)
  - Volume Up gpa2-0 (115)
  - Home gpa1-7 (KEY_HOMEPAGE 172)
  - All pins use function 0xF (EINT), pud 0, drv 0.

  These match mainline `exynos7870-j5y17lte.dts`.
- **Checks so far:**
  - The DTB builds with W=1 and no warnings.
  - The emulated U-Boot path reaches Linux with an 8 KB FDT that contains the pinctrl node.
- **Phone test:**
  - The screen should list `input: event0 = gpio-keys`.
  - Each key should print pressed and released.
  - Holding Power for 3 s should reboot into TWRP.

### 16a. Hardware result (2026-10-19 00:48)

Photos: `evidence/hw-mainline-m2-{boot,keys,twrp}-2026-10-19.jpg`.

**Working:**

- `input: gpio-keys as /devices/platform/gpio-keys/input/input0`; init lists `event0 = gpio-keys`.
- **Power** (gpa0-0, per-pin SPI 0): 9 presses, each pressed and released.
- **Volume Up** (gpa2-0, muxed SPI 16): 5 presses.
- **Volume Down** (gpa2-1, muxed SPI 16): 4 presses.

  So both interrupt paths work: the per-pin GIC SPI and the muxed wake-up EINT.
- **Holding Power for 3 s rebooted into TWRP** (photo).
- All 8 CPUs online; MemTotal 2602388 kB.

**Not seen:**

- **Home** (gpa1-7, SPI 15). No Home events appear in the photo, and it isn't yet known whether Home was pressed.

**Kernel warning:**

- `samsung-pinctrl 139f0000.pinctrl: Failed to create device link (0x180) with supplier soc@0 for /soc@0/pinctrl@139f0000/wakeup-interrupt-controller`
- This is fw_devlink. It is non-fatal: the wake-up interrupts work, as Volume Up/Down prove.

**Cosmetic:**

- `^[[26~` echoes before Volume Down lines.
- Cause: the VT keyboard turns the key into an escape sequence, and the console tty echoes it.
- Fix: turn off tty echo in init.

## 17. Milestone 3: eMMC (read-only), PASSED 2026-10-19

**Same block as the 7870.** In the Samsung universal7880 kernel, the 7880 dwmmc0 and the 7870 dwmmc0 share:

- the driver (`samsung,exynos-dw-mshc`)
- the address 0x13540000 and interrupt SPI 245
- the clock IDs (310, 313, 602)
- `clock-frequency` 800 MHz and `ciu-div` 3
- the DDR timing

The only difference is the SDR drive phase: 2 on the 7880, 4 on the 7870.

**Timing conversion:**

- Samsung's driver reads `<div fine-drive drive sample>` (`dw_mmc-exynos.h:145`).
- Mainline reads `<sample drive>` (`dw_mmc-exynos.c:401–413`).
- Converting Samsung's 7870 values reproduces mainline `exynos7870-j5y17lte`'s `<0 4>`/`<2 4>` exactly, which confirms the mapping.
- So the A5 gets SDR `<0 2>` and DDR `<2 4>`.

**Kernel patch 0003.** `dt-bindings: mmc: samsung,exynos-dw-mshc: add exynos7880`, with `exynos7870-dw-mshc-smu` as the fallback. It passes checkpatch, and no driver change is needed.

**Temporary clocks:**

- There is no 7880 CMU driver yet, so the `biu` and `ciu` clocks are fixed clocks (200 and 800 MHz).
- S-Boot leaves the eMMC clocks running, since it loads the boot image from this eMMC.
- 800 MHz is Samsung's maximum CIU rate, so if the real rate is lower the card runs *slower* than requested. That is the safe direction.
- To limit risk further: 52 MHz high-speed SDR only, with no DDR, HS200 or HS400 (those need tuning plus the 1.8 V regulator), and no pinctrl or regulator handling.

**Data safety:**

- The init sets `/dev/mmcblk0` read-only (`BLKROSET`) before reading anything.
- It only reads LBA 1 (the GPT signature) and the sysfs partition names.
- No filesystems are mounted.

**Expected on screen:**

- `emmc : mmcblk0 set READ-ONLY`
- the card name with about 29,800 MiB (32 GB eMMC)
- `GPT header OK`
- a list of Samsung partition names (BOOT, RECOVERY, SYSTEM, USERDATA and so on)

### 17a. Hardware result for M3 (2026-10-19 00:58)

Photo: `evidence/hw-mainline-m3-emmc-2026-10-19.jpg`. After pressing Power, the phone returned to TWRP, so the hold-Power exit still works.

**Working:**

- `mmcblk0: mmc0:0001 BJNB4R 29.1 GiB` (the init shows `BJNB4R, 29820 MiB`).
- `mmcblk0boot0`, `mmcblk0boot1` (4 MiB each) and `mmcblk0rpmb` all registered.
- The read-only lock took effect (`mmcblk0 set READ-ONLY`).
- So command transfers work, and so does the EXT_CSD data read: the size comes from EXT_CSD SEC_COUNT. That was at about 300 kHz.

**Failing:**

- `mmc0: error -110 whilst initialising MMC card` on the first attempt; the retry succeeded.
- At HS 52 MHz (`Bus speed = 200000000Hz (req 52000000Hz, actual 50000000HZ div = 2)`):
  - `switch to bus width 8 failed` and `switch to bus width 4 failed`
  - every data read gives `I/O error ... sector 0`
  - `unable to read partition table`
- The init reports `read of LBA 1 FAILED` and `0 partitions`.

**Interpretation:**

- The data path works slowly and fails at 50 MHz.
- With fixed clocks the driver assumes a 200 MHz `cclk_in` and divides by 2 in CLKDIV. Mainline Exynos normally sets the CIU clock to exactly `wanted × (ciu_div + 1)` (`dw_mci_exynos_adjust_clock`) and leaves CLKDIV bypassed. So the drive/sample phase settings are applied under conditions the real driver never uses.
- **The real CIU rate is unknown.**

**Samsung's clock path for MMC0.** Taken from `S5E7880-cmu.c:308,400,545` and `-cmusfr.h`:

- The mux is CMU_CCORE+0x288, bit 12, selecting BUS_PLL/2 or MEDIA_PLL/2.
- The divider is CMU_CCORE+0x488, bits 0–9.
- PLL_CON0 is at +0x140 (BUS) and +0x120 (MEDIA).
- The pll141xx formula is f = 26 MHz × M / (P << S), with M in bits 16–25, P in bits 8–13, S in bits 0–2, and enable in bit 31.

**Next build: M3b (diagnostic, still read-only):**

- It shows the real MMC0 CIU rate from those registers.
- It sweeps the card clock through debugfs (0.4 to 52 MHz) and does an uncached 64 KiB read plus a GPT check at each step.
- It keeps the fastest passing rate and lists the partitions.

### 17b. Hardware result for M3b (2026-10-19 01:08)

Photos: `evidence/hw-mainline-m3b-{clock,keys}-2026-10-19.jpg`.

**Real eMMC clock** (CMU_CCORE registers read on the phone):

| Register | Value | Meaning |
|---|---|---|
| BUS_PLL_CON0 | `0xa0f60400` | M=246, P=4, S=0 → **1599.0 MHz** |
| MEDIA_PLL_CON0 | `0xa0cd0400` | M=205, P=4, S=0 → 1332.5 MHz |
| MMC0 mux | `0x00200000` | bit 12 = 0, so BUS_PLL/2; bit 21 is the mux gate enable |
| MMC0 div | `0x1` | ÷2 |

- So the **MMC0 CIU is 399.75 MHz**, not the 800 MHz assumed in M3.
- Every card clock in M3 was therefore half the requested one: slower, which is the safe direction.
- The DT fixed clock is now 399750000.

**Clock sweep:**

- `0.4:FAIL 1.0:FAIL 5.0:FAIL 10.0:FAIL 20.0:FAIL 26.0:FAIL 40.0:FAIL 52.0:FAIL`, giving `no frequency passed`.
- **Sector reads fail regardless of clock.**
- Card identification and the EXT_CSD read still work (BJNB4R, 29820 MiB).

**Keys:** **Home works** (code 172). With this, all four keys are confirmed on hardware. Holding Power for 3 s still reboots into TWRP.

**Suspect: the SMU sector-access policy.**

- Mainline `dw_mci_exynos_config_smu` writes `MPSCTRL0 = SECURE_WRITE | NON_SECURE_READ | NON_SECURE_WRITE | VALID` (0x71), which leaves out SECURE_READ.
- Samsung's `DWMCI_MPSCTRL_BYPASS` (`dw_mmc-exynos.h:212`) sets all four access bits plus VALID (0xF1).
- If the 7880 FSYS DMA master is secure, 0x71 blocks every sector *read*. EXT_CSD reads are not sector-checked, which fits the observations.
- **M3c** shows the SMU registers, writes 0xF1, and repeats the sweep.

### 17c. Hardware result for M3c: eMMC READS WORK (2026-10-19 01:15)

Photos: `evidence/hw-mainline-m3c-{smu,keys}-2026-10-19.jpg`.

**SMU registers:**

| | SEC | CTRL0 | BEGIN0 | END0 |
|---|---|---|---|---|
| found | `0xdfe26492` | `0x00000071` | `0x00000000` | `0xffffffff` |
| after the Samsung bypass write | `0xdfe26492` | `0x000000f1` | `0x00000000` | `0xffffffff` |

- The found value is exactly mainline's write (0x71, no SECURE_READ).
- The bypass write from EL1 took effect.

**Clock sweep:** **0.4, 1, 5, 10, 20, 26, 40 and 52 MHz all pass**. The init used 52 MHz and rescanned the partitions.

**eMMC:**

- `GPT header OK ("EFI PART" in LBA 1)`
- **25 partitions:** BOTA0 BOTA1 EFS CPEFS m9kefs1 m9kefs2 m9kefs3 CARRIER PARAM BOOT RECOVERY OTA RADIO TOMBSTONES DNT PERSISTENT STEADY RESERVED2 SYSTEM CACHE HIDDEN CP_DEBUG NAD_FW NAD_REFER USERDATA

**Clock:** the kernel log shows `Bus speed = 99937500Hz (req 400000Hz, actual 399750HZ div = 125)`. That is the measured 399.75 MHz CIU divided by `ciu-div + 1` = 4, so the fixed-clock value is consistent.

**Keys:** all four (Power, Volume Up/Down, Home) work again.

**Root cause, confirmed.** On the Exynos7880 the eMMC DMA reads are checked by the SMU as *secure* accesses, so they need MPSCTRL0.SECURE_READ.

**Kernel patch 0004:** `mmc: dw_mmc-exynos: allow secure reads through the SMU on Exynos7880`.

- It sets SECURE_READ for `samsung,exynos7880-dw-mshc-smu` only.
- It passes checkpatch.
- **M3d** checks that the kernel alone (with no userspace SMU write) gives 0xf1. It also reports bus width/timing and a 32 MiB read speed.

### 17d. Hardware result for M3d: the kernel fix alone, at full speed (2026-10-19 01:25)

Photos: `evidence/hw-mainline-m3d-{emmc,keys,ghosting}-2026-10-19.jpg`.

| Observation | Meaning |
|---|---|
| `smu : kernel SEC 0xdfe26492 CTRL0 0x000000f1` (init no longer writes the SMU) | **Patch 0004 works on its own.** |
| GPT OK, 25 partitions (same list as 17c) | Partition table read correctly. |
| `ios : clock 52000000 Hz, actual clock 49968750 Hz` | The measured 399.75 MHz / 4 / 2 = 49.97 MHz, so the fixed-clock value is exactly right. |
| `ios : bus width 3 (8 bits)` | The 8-bit bus switch now passes: the M3 failure was the same SMU issue, because the bus test reads also go through the IDMAC. |
| `ios : timing spec 8 (mmc DDR52)` | The mmc core chose DDR52 by itself. The Exynos dw_mmc capabilities include 1.8V DDR, and the card supports it. |
| `ios : signal voltage 1 (1.80 V)` | No vqmmc regulator is described; the I/O rail is already at 1.8 V from S-Boot. |
| `speed : read 32 MiB in 390 ms = 82.0 MiB/s` | Uncached sequential read at about 80% of the DDR52 8-bit theoretical maximum (~104 MB/s). |
| All four keys work; holding Power reboots into TWRP | Keys and exit unaffected. |

**Cosmetic.** One photo (`…-ghosting-…`) shows two console frames overlapping, so text looks doubled while the screen redraws. Two possible causes:

- the camera caught a moment mid-refresh, or
- the TE refresh scanned out while fbcon was scrolling.

Watch for it, but it doesn't affect function.

**Status:**

- **Milestone 3 (eMMC read) passes.**
- The fixed clocks stay until a 7880 CMU driver exists.
- HS200/HS400 (up to ~200 MB/s) would need tuning and a real clock driver.

## 18. Milestone 4: USB networking (built 2026-10-19, not yet tested on the phone)

### The 7880 USB block is the 7870's

Every point below comes from the Samsung universal7880 kernel unless marked.

| Item | Exynos7880 (Samsung) | Exynos7870 (mainline v7.2) |
|---|---|---|
| Controller | `udc: usb@13600000`, `samsung,exynos7870-dwusb2`, DWC3 at SPI 230 | `usb@13600000`, `samsung,exynos7870-dwusb3`, SPI 230 |
| PHY | `usbphy@135c0000`, `samsung,exynos7870-usbdrd-phy`, PMU syscon | `phy@135c0000`, same compatible |
| PMU PHY control | `PMU_USBDEV_PHY_CONTROL` = PMU + 0x704 (`S5E7880-pmusfr.h:197`) | `EXYNOS5_USBDRD_PHY_CONTROL` 0x704, enable bit 1 |
| No VBUS pad | `is_not_vbus_pad` (7880 **and** Samsung's own 7870 DT) | mainline 7870 PHY init forces VBUSVALID/BVALID and sets VBUSVLDEXT |
| USB PLL | pll1418x, `usb_pll_rates` = 50 MHz (M 400, P 13, S 4) | pll_1417x/1418x share the same 0822x formula |

**CMU_FSYS (0x13730000).** Compared register by register between Samsung's `S5E7870-cmusfr.h` and `S5E7880-cmusfr.h`:

- All 32 Exynos7870 registers sit at the same offsets on the 7880; the 7880 adds one (`CLK_ENABLE_CLK_FSYS_BUS_SECURE_INTMEM`, 0x840).
- In `-cmu.c`, every FSYS gate has the same register and bit. The only difference is the parent's home: CMU_MIF on the 7870, CMU_CCORE on the 7880.

So the **mainline Exynos7870 CMU_FSYS driver can drive the 7880's**. Its inputs from CMU_CCORE are fixed clocks for now, given the clock names the 7870 driver looks up.

**USB supplies.** In `exynos7880-a5y17lte_common.dtsi`, the s2mpu05 PMIC supplies:

- LDO8 (vdd33)
- LDO1 (vdd10)
- LDO3 (dwc3-vbus)

All three are `regulator-boot-on` and `regulator-always-on`, so they are described here as always-on fixed regulators.

**Open risk: the USB PLL may be off.**

- Mainline's pll_1417x has no rate table, so it only gets recalc ops and **cannot enable the PLL**. It relies on S-Boot.
- Samsung's kernel calls `vclk_disable(p1_usb_pll)` at boot (`S5E7880-vclk.c:854`), which suggests S-Boot leaves it on. Not confirmed.
- The M4 `a5-diag usb` step therefore prints USB_PLL_CON0, the FSYS gates, the CCORE FSYS_BUS/USB20DRD mux/div/enable and the PMU 0x704 state.
- If the PLL or a CCORE gate is off, it programs Samsung's 50 MHz values or turns the gate on, then `/init` re-binds the PHY and DWC3.

### Kernel patches 0005–0007

All three are binding-only and checkpatch-clean:

- `dt-bindings: clock: samsung,exynos7870-cmu: add exynos7880 CMU_FSYS`
- `dt-bindings: phy: samsung,usb3-drd-phy: add exynos7880`
- `dt-bindings: usb: samsung,exynos-dwc3: add exynos7880`

Each uses the 7870 compatible as fallback. **No driver change is needed.**

Not checked: `dt_binding_check`. dtschema can't be installed here (PyPI is unreachable); the edited YAML parses.

### Userspace

Static aarch64 binaries built with clang against musl 1.2.5 (`build-userspace.sh`):

- busybox 1.36.1
- dropbear 2026.94
- `a5-diag`

They were smoke-tested in a Unicorn user-mode runner (`tools/uemu.py`): musl long-double printf, `busybox echo`, `busybox sh -c`, `dropbear -V`.

### Gadget and services

- Composite gadget: **NCM** network + **ACM** serial (VID 0x1d6b, PID 0x0104).
- The phone is 172.16.42.1 (postmarketOS convention); udhcpd gives the PC 172.16.42.2 with no router, so the PC keeps its normal internet route.
- Services:
  - dropbear on port 22: root, empty password, `-B`
  - telnetd on port 23
  - a shell on the ACM port
- The eMMC stays read-only (BLKROSET).

### Checks so far

- Kernel builds; every config option applied.
- DTB builds with W=1 and no warnings.
- The initramfs contains busybox, dropbear and a5-diag.
- The emulated U-Boot path reaches the Linux entry with a 12 KB FDT.

### 18a. Hardware result for M4 (2026-10-19 03:05)

Photo: `evidence/hw-mainline-m4-usbclk-2026-10-19.jpg`.

**USB clocks as S-Boot left them:**

| Register | Value | Meaning |
|---|---|---|
| CCORE FSYS_BUS | mux `0x00200000`, div `0x2`, en `0x1` | BUS_PLL/2 ÷ 3 = **266.5 MHz**; the DT fixed clock is now 266500000 |
| CCORE USB20DRD | mux `0x00200000`, div `0xf`, en `0x1` | BUS_PLL/2 ÷ 16 = **49.969 MHz**, matching the DT value |
| FSYS USB_PLL_CON0 | `0xa1900d04` | M 400, P 13, S 4, enabled + locked = **50.000 MHz**: **S-Boot leaves the USB PLL on**, at exactly Samsung's rate |
| FSYS mux_usb_pll / phyclk_user | `0x00201000` / `0x00201000` | Gate (bit 21) and select (bit 12) set by the 7870 CMU driver's critical gates |
| FSYS en_bus | `0x07ffffff` | All bus gates on |
| FSYS en_ref | `0x00000001` | Reference gate on |
| PMU USBDEV_PHY_CONTROL | `0x00000002` | PHY enable bit set (not isolated) |

**Bug in /init:**

- `busybox --install -s` failed for every `/usr/bin` and `/usr/sbin` applet because those directories did not exist. That left no `head`, `udhcpd`, `telnetd` or `setsid`.
- `UDC=$(ls /sys/class/udc | head -1)` therefore came out empty: `/init: line 41: head: not found`, then `UDC = NONE`, then `usb0 missing`.
- The re-bind branch did **not** run, so `/sys/class/udc` was **not** empty: **the DWC3 controller probed.**

**Fix (M4b):**

- `/usr/bin` and `/usr/sbin` are added to the initramfs and created before `--install`.
- `head` is no longer needed.
- The FSYS_BUS rate is set to the measured value.

### 18b. Hardware result for M4b, phone side (2026-10-19 03:08)

Photo: `evidence/hw-mainline-m4b-usb-2026-10-19.jpg`.

**Working:**

- `UDC = 13600000.usb`: the DWC3 gadget controller runs on the 7880 using the mainline 7870 drivers, with no driver changes.
- `gadget bound (NCM + ACM)`.
- `usb0 172.16.42.1`, with udhcpd, dropbear and telnetd started.
- `serial : shell on the PC's /dev/ttyACM0`.
- Kernel log: `exynos5_usb3drd_phy 135c0000.phy` probed; its only messages are the expected dummy `vbus`/`vbus-boost` regulators.
- Clocks are identical to 18a.

**Side effect:**

- An `a5y17lte:~#` prompt appeared on the phone's own screen.
- Likely cause:
  - busybox `cttyhack` falls back to `/sys/class/tty/console/active` (tty0) when it can't identify ttyGS0.
  - The PC (ModemManager) opening `/dev/ttyACM0` then starts that shell.
- To fix next build: start the serial shell with `setsid -c` on ttyGS0 directly, without cttyhack.

**Pending:** the PC side (lsusb, DHCP, SSH).

### 18c. PC side of M4b: no enumeration; M4c built (2026-10-19 03:13)

**What the PC saw:**

- PC `lsusb`: only its own root hubs.
- `sudo dmesg -w` while replugging the cable with M4b running: **no USB events at all**, not even an enumeration error.
- The same PC port and cable enumerated TWRP shortly before (`18d1:4ee2 SAMSUNG_Android` on usb 3-5).

So the PC never sees the D+ pull-up.

**Suspect: the S2MU004 MUIC.** From Samsung `exynos7880-a5y17lte_common.dtsi`:

- `s2mu004@3d` on `i2c@13870000`, pins `gpc1-1`/`gpc1-0`, `muic` enabled.
- The MUIC switches D+/D- between OPEN, USB and UART through `SW_CTRL` (0xCA).
  - Fields `[7:5]` DM and `[4:2]` DP: 1 = USB, 2 = UART.
- `CTRL1` (0xC7) bit 2 selects 1 = auto or 0 = manual switching (`set_manual_sw`).
- Samsung's driver routes to USB with `com_to_usb()`.
- S-Boot's MUIC state is unknown.

**M4c changes:**

- The TOP pin controller is added (SPI 438, 19 banks including the 7880-only `gpd5`).
- An `i2c-gpio` bus is placed on gpc1-0 (SDA) and gpc1-1 (SCL), since the 7880 CMU_PERI clock for the hardware I2C isn't supported yet.
- `a5-diag muic` reads REV_ID, ADC, DEVICE_TYPE1–3, CHG_TYPE, CTRL1 and SW_CTRL.
  - If D+/D- isn't on USB, it sets manual mode with DM = DP = USB, and `/init` re-attaches the gadget.
- `a5-diag usbregs` shows:
  - the UDC state
  - DWC3 GCTL/GSTS/GUSB2PHYCFG/DCFG/DCTL/DSTS
  - PHY LINKSYSTEM/UTMI/CLKRST/HSPHYCTRL/PLLTUNE
- The serial shell now uses `setsid -c` on ttyGS0 instead of cttyhack.

### 18d. Hardware result for M4c: THE PC ENUMERATES THE PHONE (2026-10-19 03:19)

Photos: `evidence/hw-mainline-m4c-{muic,pc-dmesg}-2026-10-19.jpg`.

**Phone side:**

- **MUIC as S-Boot left it:** `rev 29 adc 00 dev 00 00 01 chg 00`, `CTRL1 17 (auto switching) SW_CTRL 00 (D+/D- = OPEN)`.
  - **S-Boot leaves the USB data lines disconnected.** That was the M4/M4b failure.
- **After a5-diag:** `CTRL1 13 (manual) SW_CTRL 24 (D+/D- = USB)`, then the gadget was re-attached and `udc : state configured`.
- **The GPIO I2C (gpc1-0 SDA, gpc1-1 SCL) to the S2MU004 at 0x3d works.**

**Register dump:**

| Block | Values |
|---|---|
| DWC3 | GCTL 30c12004, GSTS 3e800000, GUSB2PHYCFG 40102540, DCFG 00a00888, DCTL 80f00a00 (RUN_STOP set), DSTS 0003f388 |
| PHY | LINKSYSTEM 080001c0, UTMI 00000660, CLKRST 800000e9, HSPHYCTRL 00150430, PLLTUNE 0000000e |

**PC side** (Linux Mint, `dmesg`, xhci port 3-5):

- `New USB device found, idVendor=1d6b, idProduct=0104, bcdDevice= 7.02`
- `Product: Galaxy A5 2017 (mainline Linux)`, `Manufacturer: a5y17lte mainline`, `SerialNumber: a5y17lte-m4`
- `cdc_acm 3-5:1.2: ttyACM0: USB ACM device`
- `cdc_ncm 3-5:1.0 usb0: register 'cdc_ncm' ... 02:a5:17:00:00:02`, renamed `enx02a517000002`

**USB gadget mode works at high speed on the Exynos7880 under mainline Linux.**

## Open items

1. ~~Phone test of milestone 1~~: passed in full (section 15).
2. **TWRP readings** (`/proc/iomem`, `/proc/cmdline`, `/proc/device-tree`, `chosen/linux,initrd-start`):
   - where S-Boot really loads the ramdisk (FIT), to confirm it cannot overlap the kernel at 0x48000000
   - the real memory map
3. **Shrinking the carve-outs:** decide which M1 no-map regions are truly secure and which can return to Linux.
4. **Next milestones:**
   - 7880 clock driver (MIF0/MIF1/CCORE)
   - pinctrl, then gpio-keys
   - UART
   - MMC (eMMC/SD)
   - USB gadget networking
   - touch
   - DSI/DECON (Linux 6.18+ has the 7870 DSIM)
   - postmarketOS device package
5. ~~Framebuffer address~~ confirmed in section 12. ~~UART cable~~ not needed; the screen is the console.

## 18e. M4c on hardware: USB network up, telnet login; dropbear flag bug (M4d)

User test of M4c (2026-10-19), PC side:
- `ip addr show enx02a517000002` → `inet 172.16.42.2/24` (DHCP lease from udhcpd)
- `ping 172.16.42.1` → 3/3 received, ~2 ms
- `telnet 172.16.42.1` → busybox root shell `~ #` (first interactive login)
- On the phone: `uname -a` → `Linux a5y17lte 7.2.0+ #2 SMP PREEMPT … aarch64`,
  8 CPUs in /proc/cpuinfo, `free -m` total 2539 MiB.
- `ssh root@172.16.42.1` → Connection refused. `/tmp/dropbear.log`:
  `Invalid option -E` + usage text. In dropbear 2026.94, `-E` exists only
  when syslog support is compiled in; we build `--disable-syslog`, so it
  already logs to stderr and rejects the flag. The default pidfile
  `/var/run/dropbear.pid` also had no directory.

M4d fix: drop `-E`, pass `-P /var/run/dropbear.pid`, add /var, /var/run,
/var/log to the cpio and to init's mkdir. Image
`out/a5y17lte-mainline-m4d-boot.img`, sha256
`5cd13ecb78e97869ac72feaec6e559965c8ec5d4440f113555a3872bebc8f291`.

Manual start in telnet (`mkdir -p /var/run && dropbear -R -B -p 22`) then
showed the second bug: on connect, `Early exit: Non-multiuser Dropbear
requires a non-multiuser kernel` (PC: `kex_exchange_identification: Connection
reset by peer`). `DROPBEAR_SVR_MULTIUSER 0` needs CONFIG_MULTIUSER=n; our
kernel has it =y, so M4d builds the default multi-user dropbear (root from
/etc/passwd, blank password via -B).

## 18f. M4d on hardware: SSH works (M4 passed)

Photo: `evidence/hw-mainline-m4d-ssh.jpg`. PC side:
- `enx02a517000002` 172.16.42.2/24 (DHCP), ping 3/3, 1.9–3.6 ms.
- `ssh root@172.16.42.1` → ED25519 key `SHA256:TDbU+Wc8HhspWRKQvoCM8nO7D+N58FtthHgajBi5xnE`,
  login banner "Galaxy A5 (2017) - mainline Linux 7.2.0+. eMMC is read-only
  in this image.", prompt `a5y17lte:~#`.
- `/tmp/dropbear.log`: "Waiting for kernel randomness to be initialised…"
  (~9 s at boot), host key generated on first connect, "Auth succeeded with
  blank password for 'root'".
- `scp` fails: `sh: /usr/libexec/sftp-server: not found`. OpenSSH 9+ scp
  uses SFTP by default, and dropbear has no sftp-server. The legacy protocol
  (`scp -O`) runs `scp -t` on the phone, which the image also lacked.
  M4e adds dropbear's own `scp` to dropbearmulti (+ /bin/scp symlink), so
  `scp -O` works; a real sftp-server comes with postmarketOS (OpenSSH).

## 18g. M4e on hardware: scp works

Photo: `evidence/hw-mainline-m4e-scp.jpg`. New host key
`SHA256:p3WHFClYT++zz/SdX4A+J5EEEgQNCT08xVfTPv+l/g4` (generated per boot, eMMC
read-only). `scp -O test.txt root@172.16.42.1:/tmp/` → 100%, 6 bytes;
`ssh root@172.16.42.1 cat /tmp/test.txt` → `hello`. PC dmesg on the
TWRP→mainline switch: 18d1:4ee2 (TWRP) disconnects, then 1d6b:0104
"Galaxy A5 2017 (mainline Linux)", Mfr "a5y17lte mainline", serial
"a5y17lte-m4", cdc_ncm usb0 → enx02a517000002, cdc_acm ttyACM0.

## 19. Milestone 5a: distro kernel config, SYSTEM probe (PASSED on the phone 2026-10-19, see 19a)

**Read-only lock correction.** Since M3, `a5-diag info` locked the eMMC with
`BLKROSET` on `/dev/mmcblk0`. In v7.2 that only marks the whole-disk device:
`blkdev_roset()` (`block/ioctl.c:530`) sets `BD_READ_ONLY` on the bdev it is
called on, the mmc driver has no `set_read_only` hook, and
`bdev_read_only()` (`include/linux/blkdev.h:833`) checks that bdev's flag or
the disk's `GD_READ_ONLY`. So `mmcblk0p1..p25` were never read-only. Nothing
wrote to them: no image mounted a filesystem and no partition was written over
SSH. M5a also writes `/sys/block/mmcblk0/force_ro` = 1 (`set_disk_ro()`,
`drivers/mmc/core/block.c:327`), which covers every partition, and checks
each partition's `ro` attribute: `emmc : ..., all READ-ONLY`.

**Kernel config** (`mainline/config/a5y17lte.config`, M5 block). Based on the
pmaports `kconfigcheck.toml` (pmaports f3f92690) categories default, nftables
and zram, all built in (still no modules), plus what a root filesystem needs:
EXT4, INOTIFY_USER, FANOTIFY, AUTOFS, SYSVIPC, POSIX_MQUEUE, SECCOMP, cgroups,
namespaces, dm-crypt, zram (needs `BLK_DEV`, which allnoconfig turns off) and
nftables. Deferred: module compression (no modules), BTF/kprobes/ftrace/LSM,
DRM fbdev emulation (no DRM driver yet), udmabuf, iptables-legacy.

**SYSTEM probe.** `a5-diag system` finds the partition by GPT name
(`PARTNAME=SYSTEM` in its uevent, no hard-coded number), prints its size and
reads only the ext4 superblock (magic, label, filesystem size).

**Checks so far:**
- All 159 fragment options applied.
- Kernel Image 11.3 MiB (in memory 11.7 MiB, 0x48000000-0x48bb0000), below
  the ramdisk U-Boot places at 0x4feff000.
- Emulated U-Boot with the FIT at 0x41000000 and at 0x5A000000: hashes OK,
  `reached Linux entry 0x48000000`, FDT magic OK.
- Builds are reproducible (same commit, clean trees: same image bytes).
- Image `out/a5y17lte-mainline-m5a-boot.img`, sha256
  `12cf73579ddff07bca2a16090314c3d6e7f4c87ad6ddd637d709925a82af93ce`.

**Expected on the phone:** M4 behaviour unchanged (keys, USB network, SSH),
plus `emmc : BJNB4R, 29820 MiB, 25 partitions, all READ-ONLY` and
`system : mmcblk0pN, ... MiB, ro=1` with the ext4 superblock line.

### 19a. Hardware result for M5a (2026-10-19)

Jimmy flashed `a5y17lte-mainline-m5a-boot.img` (sha256 `12cf7357…`): the
screen console and SSH work as in M4. Readings taken over SSH (read-only):

| Reading | Meaning |
|---|---|
| `uname -v`: `#1 SMP PREEMPT Mon Oct 19 01:25:32 UTC 2026` | The reproducible build (epoch = commit 510ecc6) |
| `emmc : BJNB4R, 29820 MiB, 25 partitions, all READ-ONLY`; `/sys/class/block/mmcblk0p*/ro` = 1 for all 25 | `force_ro` now covers every partition |
| `system : mmcblk0p19, 9928704 sectors = 4848 MiB, ro=1` | SYSTEM is p19, 4848 MiB (5,083,496,448 bytes) |
| `system : ext4, label "/", 4296 MiB filesystem` | Holds the LineageOS system image Sailfish uses; the filesystem is 552 MiB smaller than the partition |
| EFS = `mmcblk0p3`, 40960 sectors (20 MiB); USERDATA = `mmcblk0p25`, 50110464 sectors | By GPT name, for the M5c backup |
| `/proc/config.gz`: 697 options `=y` | The M5 config is running |

All 8 CPUs online; MemTotal 2597040 kB (the extra built-in code costs about 5 MB against M2's 2602388 kB).


## 20. W0: Waydroid kernel options and simpledrm (built, not yet tested on the phone)

First milestone of the open-Android path (ANDROID-ROADMAP.md, branch
android-roadmap). Branch `android-w0`, kept off `main` until it passes.

**Kernel config** (`mainline/config/a5y17lte.config`, W0 blocks):
- Binder: ANDROID_BINDER_IPC, ANDROID_BINDERFS, ANDROID_BINDER_DEVICES =
  "binder,hwbinder,vndbinder". With binderfs on, v7.2 `binder_init()`
  (drivers/android/binder.c:7134) creates no /dev/binder misc nodes; the three
  devices appear inside every binderfs mount instead.
- LXC: VETH (needs NET_CORE, which allnoconfig leaves off), CPUSETS, FUSE_FS.
- waydroid-net.sh (waydroid/waydroid main): bridge `waydroid0`, NAT to the
  host. It defaults to iptables, legacy binary first, with a mangle CHECKSUM
  rule for DHCP replies; nftables only when LXC_USE_NFT=true. So: BRIDGE,
  NETFILTER_XTABLES(_LEGACY), IP_NF_IPTABLES(_LEGACY), IP_NF_FILTER/NAT/MANGLE,
  IP_NF_TARGET_MASQUERADE, NETFILTER_XT_NAT, XT_TARGET_MASQUERADE,
  XT_TARGET_CHECKSUM, NFT_COMPAT (iptables-nft). In v7.2 every IP_NF_* table
  depends on IP_NF_IPTABLES_LEGACY, which depends on NETFILTER_XTABLES_LEGACY.
- Display: FB_SIMPLE replaced by DRM + DRM_SIMPLEDRM + DRM_FBDEV_EMULATION.
  The same simple-framebuffer node (0x67000000, 1080x1920) becomes
  /dev/dri/card0 for phoc and Waydroid; fbcon runs on DRM's fbdev client.
  simpledrm only writes the buffer; the panel refresh still comes from
  `a5-diag panel` (DECON HW_SW_TRIG_CONTROL = 0x10, sec. 15), unchanged.
- **pmaports check (W0b).** Jimmy's copy of pmaports f3f92690
  kconfigcheck.toml, category waydroid, showed what W0 lacked: static
  devices binder/hwbinder/vndbinder, BLK_DEV_LOOP, SQUASHFS (+XATTR, XZ;
  MISC_FILESYSTEMS), TUN, VLAN_8021Q, BRIDGE_VLAN_FILTERING,
  CROSS_MEMORY_ATTACH, NETFILTER_XT_MATCH_COMMENT. All added, built in.
  **One deliberate difference:** pmaports asks ANDROID_BINDERFS = n; we keep
  y, because AOSP R and later requires binderfs (phase A), and Waydroid uses
  binderfs when /dev/binder is absent. Everything else in the category is
  satisfied (m accepted as y). BOOT partition = 33,554,432 B (TWRP,
  `blockdev --getsize64`).

**Checks so far** (Linux v7.2 8d3ae5928 + patches 0001-0007, clang 18):
- `allnoconfig` + fragment: all 181 options applied, none overridden.
- Image builds: 12,879,880 B on disk (M5a: 11.3 MiB), in memory 0xcb0000 =
  13,303,808 B, so 0x48000000-0x48cb0000, still below the ramdisk at
  0x4feff000. Raw Image sha256 b03c6287… (not the reproducible build; that
  is build-mainline.sh on the PC).
- DTB unchanged, W=1 clean.
- `a5-diag android` compiles with -Wall -Werror (musl 1.2.5, v7.2 uapi).
- W0 (first build) boot image on Jimmy's PC: 14,419,984 B, sha256
  5be8bfa3…; kernel 12,879,880 B, the same size as here. Superseded by W0b
  (not flashed).

**`a5-diag android`** (called from /init after `a5-diag usb`): prints the
driver behind /dev/dri/card0 (DRM_IOCTL_VERSION) and the connector modes,
mounts binderfs at /dev/binderfs, creates device `a5test` through
binder-control (BINDER_CTL_ADD), checks BINDER_VERSION, reads
/proc/pressure/memory, then `w0 : PASS` or `FAIL`. No eMMC access.

**Expected on the phone:**
- Console text as before, now via simpledrm (dmesg: `[drm] Initialized
  simpledrm`); no change in the TE refresh.
- `drm : /dev/dri/card0 OK, driver simpledrm` and `card0-Unknown-1 connected,
  modes 1080x1920` (connector name may differ).
- `binder : binderfs OK, device N:M, protocol 8 (want 8)`, then
  `/dev/binderfs/{binder,hwbinder,vndbinder} OK, protocol 8`, a `psi` line,
  `w0 : PASS`.
- Keys, USB networking, SSH unchanged.

### 20a. Hardware result for W0b: W0 PASSED (2026-10-19 14:35)

Jimmy flashed `a5y17lte-mainline-w0b-boot.img` (14,487,568 B, sha256
`86ce1e4e…13b9aa`, built on his PC from 52661c4). Photos:
`evidence/hw-mainline-w0b-{android,net}-2026-10-19.jpg`.

| Reading | Meaning |
|---|---|
| Kernel log and console fully visible, refreshing | **simpledrm + fbdev emulation keep the command-mode panel working**: the TE refresh from `a5-diag panel` is unaffected (main W0 risk, sec. 20). |
| `drm : /dev/dri/card0 OK, driver simpledrm`; `card0-Unknown-1 connected, modes 1080x1920` | KMS device for phoc/Waydroid on the boot framebuffer. |
| `binder : binderfs OK, device 250:4, protocol 8 (want 8)` | binderfs mounts; BINDER_CTL_ADD and BINDER_VERSION work. |
| `/dev/binderfs/{binder,hwbinder,vndbinder} OK, protocol 8` | The three default devices from ANDROID_BINDER_DEVICES appear in the mount (minors 1-3; the test device took 4). |
| `psi : some avg10=0.00 … total=0` | PSI available for Android's lmkd. |
| `w0 : PASS` | |
| Boot log: `loop: module loaded`, `tun: Universal TUN/TAP device driver`, `8021q: 802.1Q VLAN Support` | The W0b options are built in. |
| emmc `all READ-ONLY`; SYSTEM p19 ro=1; USB (UDC, NCM+ACM, MUIC switch, `udc : state configured`), `usb0 172.16.42.1` | M3-M5a behaviour unchanged. |
| MemTotal 2,595,984 kB (M5a: 2,597,040 kB) | W0b's extra code costs about 1 MB. |

Over SSH (new per-boot host key `SHA256:tLcqUhen…fYg`):
- `dmesg`: `[drm] Initialized simpledrm 1.0.0 for 67000000.framebuffer on
  minor 0` at 0.055 s, then `fb0: simpledrmdrmfb frame buffer device`.
- `/dev/binderfs`: binder-control 250:0, binder 250:1, hwbinder 250:2,
  vndbinder 250:3, a5test 250:4, plus `features/`.

The banner says "W0" (the W0b build reused W0's init text).

**Next:** W1, Waydroid headless on Nura, after M5d. It needs these W0 options in
the kernel Nura boots, so `android-w0` merges into `main` once the Nura
session has finished M5c/M5d.

## 21. Milestone 5b/5c: postmarketOS rootfs built and written to SYSTEM (2026-10-19)

**M5b.** `./build-pmos.sh` (pmaports f3f92690, pmbootstrap 7d23010; our
`pmos/` device and kernel packages): `samsung-a5y17lte-root.img`, 686,817,280
bytes, sha256 `06e88091addeafbb295de4d6dd45428f14e46cc49676d10bc2b2cbf2c63b676b`.
ext4 `pmOS_root` (features include `metadata_csum`, `64bit`, `orphan_file`),
e2fsck 1.47 clean. OpenRC (pinned: the console UI now defaults to systemd),
inittab getty on ttyGS0; runlevels have `sshd`, `unudhcpd.usb0`, `nftables`,
`chronyd`. `/usr/lib/os-release`: `PRETTY_NAME="Nura edge"`. pmbootstrap's
`/etc/fstab` had a `/boot` line for a pmOS_boot partition this phone doesn't
have, and was owned by the build user (1000:1000); build-pmos.sh drops the
line and makes the file 0:0. The `/` line keeps `defaults`, so OpenRC would
remount root read-write.

**M5c steps 1-2 (TWRP, read-only).** TWRP's by-name links
(`/dev/block/platform/13540000.dwmmc0/by-name`) map EFS → mmcblk0p3 (20,971,520 B)
and SYSTEM → mmcblk0p19 (5,083,496,448 B), the same as mainline (19a).
Backups in `~/a5-backup` (not in git): EFS `5efb6122…`, SYSTEM `17530cf1…`;
phone and PC hashes match, and e2fsck -fn on the SYSTEM copy is clean.

**Before step 3 (re-check).** EFS had changed to `5f6cfe57…`: mount count
333 → 337, plus the superblock, journal and the contents of `nv_data.bin` and
`nv_data.bin.md5`. Those are the modem's NV data, which only an OS with the
modem stack writes (not TWRP, not our images), so presumably Sailfish booted
after 04:35. A second backup, `EFS-p3-20261019-1440.img`, was saved. SYSTEM
had also changed (`fd8b3f19…`), but only in mount metadata: mount count
71 → 79, last mounted on `/system_root`, with free blocks/inodes and lifetime
writes unchanged. **TWRP mounts SYSTEM (`/system_root`) and EFS at startup**;
it did so 3 s before the first backup too. So the SYSTEM backup is still a
valid rollback.

**M5c step 3: the first eMMC write (Jimmy's OK).** `adb push` to TWRP's tmpfs
`/tmp` (18.3 MB/s), sha256 on the phone `06e88091…`, then
`dd if=/tmp/root.img of=/dev/block/platform/13540000.dwmmc0/by-name/SYSTEM bs=4M && sync`:
686,817,280 bytes, exit 0.
- After `blockdev --flushbufs` + `drop_caches`, `head -c 686817280` of SYSTEM
  gives sha256 `06e88091…`, the same as root.img.
- TWRP's e2fsck 1.43.3 can't check it: `unsupported feature(s): FEATURE_C12`
  (orphan_file, e2fsprogs 1.47). A read-back checked with e2fsck 1.47.0 on the
  PC is clean: `pmOS_root: 6751/83904 files, 134672/167680 blocks`.
- EFS is unchanged by the write (`5f6cfe57…`).
- The rest of SYSTEM (after the 655 MiB image) still holds old data;
  `resize2fs` in M5e grows the filesystem over it.

## 22. Milestone 5d: boot Nura from SYSTEM, read-only under a RAM overlay (PASSED on the phone 2026-10-19, see 22a)

Includes W0 (merged, section 20). After the M5a/W0 checks, the gadget, the
MUIC switch and `usb0 = 172.16.42.1`, `/init` waits 3 s for Volume Down
(`a5-diag held 3000`, key state via `EVIOCGKEY`). Without it, `/init` does this:
- **Find and mount SYSTEM.** It finds the partition by GPT name, refuses to
  continue unless `/sys/block/mmcblk0/force_ro` is 1, and mounts it ext4
  `ro,noload`. It requires `/sbin/init` and `/usr/lib/os-release` there.
- **Overlay.** It puts a tmpfs (size 50% of RAM) overlay on top
  (`CONFIG_OVERLAY_FS`). Writes in Nura go to RAM only and are lost at reboot.
- **RAM-layer settings.** It writes two files into the RAM layer:
  `/etc/NetworkManager/conf.d/90-a5y17lte-usb0.conf` (usb0 unmanaged, so our
  address stays) and `/etc/conf.d/unudhcpd.usb0` (`UNUDHCPD_SERVER=172.16.42.1`;
  the OpenRC script's default is 172.16.41.1, unudhcpd 0.5.0).
- **Hand-off.** It moves the layers to `/mnt/system-ro` and `/mnt/overlay-rw`,
  moves /dev, /proc and /sys (configfs with the gadget comes along), and runs
  `switch_root /newroot /sbin/init` (busybox init + OpenRC). Nura's own getty
  on ttyGS0 and sshd take over from our dropbear and serial shell.

If any step fails, or Volume Down is held, the rescue services start as in
M4/W0 (dropbear root, telnet, udhcpd, serial shell, hold Power -> TWRP).

**Checks so far:**
- All fragment options applied (OVERLAY_FS, DRM_SIMPLEDRM, ANDROID_BINDERFS, ...).
- `/init` passes `dash -n` and `bash -n`. Not run anywhere yet: the
  host can't run aarch64 binaries (binfmt points to a missing
  qemu-aarch64-static) and `tools/uemu.py` lacks `openat`.
- Kernel 12.9 MiB in memory (ends 0x48ce0000), below the ramdisk at 0x4feff000.
- Emulated U-Boot with the FIT at 0x41000000 and 0x5A000000: hashes OK,
  `reached Linux entry 0x48000000`.
- Image `out/a5y17lte-mainline-m5d-boot.img`, 14622736 bytes, sha256
  `7ab5ddd7b9be221693293c6f3758b059474ee7be6dd51ca69b5f12b6022be3a3`.

**Expected on the phone:**
- `nura : /dev/mmcblk0p19 PRETTY_NAME="Nura edge", read-only`, then
  `switch_root`, then OpenRC, then a login prompt on tty1.
- PC: DHCP 172.16.42.2 from unudhcpd; `ssh user@172.16.42.1` (key login;
  the host key is new on every boot); a getty on /dev/ttyACM0.
- In Nura, `cat /sys/block/mmcblk0/force_ro` gives 1 and `findmnt /` shows overlay.

### 22a. Hardware result for M5d: NURA BOOTS (2026-10-19)

Jimmy flashed `a5y17lte-mainline-m5d-boot.img` (sha256 `7ab5ddd7…`).
Photos: `evidence/hw-mainline-m5d-init.jpg` (initramfs screen: `M5d`,
`system : ext4, label "pmOS_root", 655 MiB filesystem`, all M5a/W0/M4 lines,
`net : usb0 172.16.42.1`, the Volume Down prompt) and
`evidence/hw-mainline-m5d-nura-openrc.jpg` (OpenRC boot: `ssh-keygen:
generating new host keys`, `Starting sshd ... ok`, `Welcome to Nura!`,
`Kernel 7.2.0+ on an aarch64 (/dev/tty1)`, `a5y17lte login:`).

| Observation | Meaning |
|---|---|
| OpenRC boots, "Welcome to Nura!" | `switch_root` from our initramfs into busybox init + OpenRC on SYSTEM works |
| `ssh user@172.16.42.1` with Jimmy's key | Gadget and usb0 survive `switch_root`; Nura's sshd, unudhcpd (172.16.42.2 to the PC) and nftables (usb* accepted) work |
| `findmnt /`: overlay, `lowerdir=/nura/ro,upperdir=/nura/rw/upper` | Root is the RAM overlay over the read-only SYSTEM |
| `/sys/block/mmcblk0/force_ro` = 1 | The eMMC stays read-only under Nura |
| Over SSH (Claude): `id`: user in `wheel` (10); `free -m`: 2535 MiB total | |

**OpenRC errors seen (Jimmy):**
- `hwclock`: no RTC driver yet (the S2MPU05 RTC needs the PMIC on I2C).
- Clock skew: the clock starts at Jan 1 with no RTC; file times are newer.
- `logbookd.db` restore: every boot is a first boot (RAM overlay).
- No wireless: no Wi-Fi driver yet.
- `postmarketos-zram-swap failed to start`.

**Root access.** `doas: not found` and `su` (root is locked) are expected:
this pmaports commit uses sudo, not doas (postmarketos-base depends on
`sudo-virt`, `_pmb_recommends="sudo-rs"`). `sudo-rs 0.2.15` is installed
setuid root; `sudo -S id` with the user password gives `uid=0(root)`.

**zram root cause.** `/usr/sbin/zramstart` runs under `set -e` and calls
`modprobe -q zram num_devices=1` before `zramctl`. Our kernel has no modules
and the rootfs has no `/lib/modules/7.2.0+`, so kmod exits 1 with
`modprobe: FATAL: Module zram not found in directory /lib/modules/7.2.0+`,
even though zram is built in: `/sys/block/zram0` exists and `comp_algorithm`
offers `lzo-rle lzo lz4 zstd`. Fix: ship `modules.builtin` (+ `.modinfo`,
depmod output) for the running kernel release, so modprobe treats built-in
drivers as present. The release strings must match first: the FIT kernel says
`7.2.0+` (untagged git tree), the pmOS package would say `7.2.0` (tarball).


**Fix, built 2026-10-19 (not on the phone yet).**
- **Kernel release.** Both kernels are now `7.2.0-a5y17lte`
  (`CONFIG_LOCALVERSION`, empty `LOCALVERSION`). The kernel package (r1)
  ships `modules.builtin`, `modules.builtin.modinfo` and an empty
  `modules.order`.
- **Two traps on the way.**
  - Without `modules.order`, Alpine's `kmod-34.2-r1.trigger` treats
    `/usr/lib/modules/<rel>` as uninstalled and deletes the depmod files.
    With it, the trigger runs `depmod`.
  - mkinitfs 2.12.0 (`internal/filelist/modules/modules.go:146`) needs
    `modules.dep` to exist once the modules directory exists. It accepts
    missing (built-in) modules.
- **Checked on the image.** Host `modprobe -n -d <copy> -S 7.2.0-a5y17lte`
  exits 0 for zram, ext4 and dm_crypt (1 for a made-up name).
- **doas** added next to sudo-rs (`/etc/doas.d/10-postmarketos.conf`:
  `permit persist keepenv :wheel`).
- **New root.img:** 688,914,432 B, sha256 `ef09f3b78962f52b999bc38dee79febb213347eb1a53b23771be12b488a07d72`, e2fsck clean.
- **Still needed:** the boot image must also be rebuilt (the M5d FIT kernel
  is still `7.2.0+`); that comes with M5e.

## 23. Milestone 5e: Nura read-write on SYSTEM (built 2026-10-19, not yet tested on the phone)

**Boot image** `out/a5y17lte-mainline-m5e-boot.img` (14,624,784 B, sha256
`bc0ab7679a415460c125ed853fcd73e38d4d2c397379ae39c8b4b64797dddd66`, from 69d8a95).
- Kernel `7.2.0-a5y17lte`; all fragment options applied.
- 3 s prompt: no key → `a5-diag lock-except SYSTEM`, then SYSTEM mounted rw
  (`errors=remount-ro`) and `switch_root`. The lock sets BLKROSET on the raw
  disk and the other 24 partitions, then sets force_ro to 0, then checks each
  partition's `ro` attribute and BLKROGET on the disk; `/sys/block/mmcblk0/ro`
  can't be used, because `disk_ro_show` shows only the disk flag. Volume Up
  → M5d RAM mode; Volume Down → rescue. Any failure → force_ro 1 → rescue.
- Checks: busybox (aarch64, qemu-user) `sh -n` on the init; the real
  key-dispatch block with a stub `a5-diag` (exit 10 → rescue, 11 →
  `boot_nura ram`, 1 → `boot_nura rw`); emulated U-Boot with the FIT at
  0x41000000 and 0x5A000000 reaches the Linux entry, all hashes OK. Kernel
  ends 0x48ce0000. `lock-except` itself only runs on the phone (no
  `mmcblk0` on the PC).

**Rootfs** `build/pmos/samsung-a5y17lte-root.img` (688,914,432 B, sha256
`bac1e0c63d11bcfdddf29cf2048e08333c933e72893dfea59b0a7e7e1f30bccc`).
- Packages: device-samsung-a5y17lte 3-r2 (+ -openrc),
  linux-postmarketos-exynos7880 7.2-r1, doas, sudo-rs.
- Checked on the image: e2fsck clean; `/usr/lib/modules/7.2.0-a5y17lte`;
  `modprobe -n` exits 0 for zram and ext4; the boot runlevel has `swclock`
  and no `hwclock`; the usb0 settings for NetworkManager and unudhcpd;
  `authorized_keys` = Jimmy's key; sshd enabled (`/usr/sbin/sshd.pam`).
- pmbootstrap installs into a fresh rootfs each build (`--zap`).
  `postmarketos-base-openrc`'s post-install adds hwclock back after ours;
  build-pmos.sh removes the link.
- **Host side effect:** `pmbootstrap shutdown` unregisters the host's
  qemu-aarch64 binfmt; `sudo systemctl restart systemd-binfmt` restores it.

### 23a. M5e step 2a-2c: new rootfs written to SYSTEM (2026-10-19, TWRP)

- **2a (read-only).** By-name EFS → p3, SYSTEM → p19 (5,083,496,448 B), USERDATA
  → p25; nothing mounted. Backup `~/a5-backup/SYSTEM-p19-pmos-m5c.img` (first
  686,817,280 B): sha256 `06e88091…` on the phone and the PC, identical to the
  M5c root.img. So the pmOS SYSTEM was byte-unchanged through M5d (ro,noload)
  and every TWRP start: TWRP doesn't mount this filesystem.
- **EFS.** `211aaf7b…`, where after M5c it was `5f6cfe57…`. Compared with
  `EFS-p3-20261019-1440.img`, one 4K block differs: the superblock (mount
  count 337 → 338, last mount 16:00:18), i.e. one TWRP start. No file
  changed.
- **2b.** `adb push` to TWRP `/tmp` (18.5 MB/s), phone sha256 `bac1e0c6…`;
  `dd if=/tmp/root.img of=/dev/block/platform/13540000.dwmmc0/by-name/SYSTEM
  bs=4M && sync`: 688,914,432 B in 8.0 s, exit 0.
- **2c.** After `blockdev --flushbufs` + `drop_caches`, `head -c 688914432`
  of SYSTEM: sha256 `bac1e0c6…`. The PC copy of the read-back gives the
  same hash; e2fsck 1.47.0 clean (`pmOS_root`, UUID `9394aaf4…`, matching
  its fstab). EFS still `211aaf7b…`. `/tmp/root.img` removed.
- Next: Jimmy flashes the M5e boot image (2d) and does the first boot (2e).

## 24. M5e boot test: "lock : check FAILED (1)" and the fix (2026-10-19)

**Phone result.** Kernel and SYSTEM (`pmOS_root`) fine; normal boot → `lock : check
FAILED (1), force_ro back to 1` → rescue. Nothing was unlocked.

**Cause (kernel source, v7.2, and reproduced on the PC).** `bdev_read_only(bdev)`
= `BD_READ_ONLY` of that bdev **or** `get_disk_ro(disk)`, and `get_disk_ro()` =
`BD_READ_ONLY` of the *whole-disk* bdev (`disk->part0`) or `GD_READ_ONLY`
(`include/linux/blkdev.h:827-836`). So BLKROSET on `/dev/mmcblk0` makes every
partition read-only, including the kept one; the M5e check `ro[SYSTEM] == 0`
could never pass (the one failure), and the earlier "whole disk BLKROGET = 1"
check can't hold together with a writable partition. Loop-device test on the
PC (6 partitions-style: disk setro, p1/p3 setro, p2 setrw): p2 stays ro=1; with
the disk flag cleared instead: disk 0, p1/p3 1, p2 0.

**Fix.** `lock-except` now clears the whole-disk flag (BLKROSET 0; `a5-diag info`
had set it), sets BLKROSET 1 on every other partition and 0 on the kept one,
sets force_ro 0, and checks each partition's `ro` plus BLKROGET disk = 0. It
prints every step (device, ioctl, value, errno); init saves it to
`/tmp/lock.log` and shows it. **Consequence:** the raw `/dev/mmcblk0` node is
writable in the rw boot; no flag can avoid that while one partition is
writable. The other 24 partitions are read-only; mmcblk0boot0/1 keep their own
force_ro = 1.

### 24b. M5e step 3: write/reboot test PASSED (2026-10-19)

Image `out/a5y17lte-mainline-m5e-boot.img` (sha256 `e38f49cd…`, commit 66ba460).
- **Write test.** A 50 MB file written in Nura (read-write SYSTEM) has sha256
  `7558406d…f3b8` and was still intact after a hard reboot.
- **Reboot bug.** `sudo reboot` in Nura hangs on the Samsung logo; the reboot
  had to be forced through recovery. Not diagnosed yet (no reset/poweroff
  driver for the 7880 in our tree is the likely area; unverified).
- **Filesystem.** SYSTEM pulled to the PC: `e2fsck -fn` reports only the
  orphan_file flag (expected with -n); `e2fsck -fy` confirms clean, zero real
  errors.
- **EFS.** Now `a65f32b894a23b331cb990a4b76c5b715e8542f9e522ec3ca023a40d0f4b2378`,
  changed again. Cause: TWRP automounts EFS, not Nura (Nura keeps it read-only).
- Not started: resize2fs, apk via PC NAT.

## 25. M5e step 4: resize2fs fails with EBUSY on the mounted root (2026-10-19)

**Symptom (phone, Nura rw).** `resize2fs /dev/mmcblk0p19` (1.47.4, as root):
`Resource busy while opening /dev/mmcblk0p19`, also with `-d 1`. `/proc/mounts`
and `/etc/mtab` correctly show p19 on `/` ext4 rw; `/dev/root` → mmcblk0p19.
`fuser -m` lists every process (it is the root filesystem), so it can't help.

**Cause.** The built kernel `.config` has `# CONFIG_BLK_DEV_WRITE_MOUNTED is not
set` (`block/Kconfig:77`, default y, but our allnoconfig base leaves it off).
With it off, the kernel refuses any write-open of a block device that a
filesystem has mounted (`BLK_OPEN_RESTRICT_WRITES`, `block/bdev.c`) with EBUSY.
resize2fs opens the device read-write even for an online resize. No process
holds the node; lock-except closes its fds and never uses O_EXCL.

**Workaround, no kernel change.** `mainline/tools/ext4-grow.c` issues
`EXT4_IOC_RESIZE_FS` on the mount point (what resize2fs does after the open;
no device open needed). Static aarch64 binary: `build/ext4-grow-aarch64`
(not in git, git-ignored). PC test on a loop-mounted copy of the M5e root.img
extended to 5,083,496,448 B: `ext4-grow mnt 1241088` → `done: 1202956 blocks`
(statfs, overhead excluded), 1024369 blocks free, unmount, `e2fsck -fn` clean
(1241088 blocks). Not yet run on the phone.

Keeping the option off also blocks raw writes to the mounted SYSTEM node, which
is a useful guard; the alternative (CONFIG_BLK_DEV_WRITE_MOUNTED=y) needs a new
boot image.

### 25a. M5e step 4: root grown online on the phone (2026-10-19)

Binary `build/ext4-grow-aarch64` (sha256 `55d8e7c1…`), run in Nura as root:
`sudo /tmp/ext4-grow / 1241088`.
- Output: `/: block size 4096, now 158492 blocks, growing to 1241088` →
  `done: 1202956 blocks` (statfs counts, overhead excluded; same numbers as the
  PC test).
- `df -h /`: 4.6G total, 538.6M used, 3.9G available, 12%.
- dmesg: `EXT4-fs (mmcblk0p19): resized filesystem from 168192 to 1241088
  blocks`, then `resized filesystem to 1241088`.
- resize2fs itself stays blocked by CONFIG_BLK_DEV_WRITE_MOUNTED being off
  (EVIDENCE 25).
- Not yet done: reboot and `e2fsck -fn`/`-fy` of the pulled SYSTEM on the PC
  to confirm the grown filesystem is clean.

### 25b. M5e step 4 PASSED: grown, rebooted, verified clean (2026-10-20)

- **Reboot.** `sudo reboot` hung on the Samsung logo again; repeatable. Same
  workaround: forced power-off (Volume Down + Power), then a normal power-on
  into TWRP/recovery. Still undiagnosed.
- **Check.** SYSTEM pulled to the PC after the reboot; `e2fsck -fn` on the grown
  filesystem: completely clean, zero errors, and not even the orphan_file
  flag this time. 6802/532608 files, 176027/1241088 blocks used.
- M5e steps 1-4 are all done: boot image with the lock fix (EVIDENCE 24, 24b),
  write/reboot test, online grow (25, 25a), reboot and fsck (25b).

## 26. M5e step 5: internet through PC NAT, `apk update` works (PASSED 2026-10-20)

**PC side** (runtime only, gone at PC reboot): `ip_forward` = 1; iptables
MASQUERADE for 172.16.42.0/24 out `wlp2s0`; two ACCEPT rules in `DOCKER-USER`
for `enx02a517000002` ↔ `wlp2s0` (Docker's `FORWARD` policy is DROP, so
MASQUERADE alone is not enough).

**Phone side** (RAM only, repeat after every boot):
- Default route `via 172.16.42.2 dev usb0`.
- DNS: a resolv.conf with `nameserver 1.1.1.1` bind-mounted over
  `/etc/resolv.conf`; this got round the conflict with the systemd-resolved
  stub resolv.conf that Jimmy reported.
- Clock set by hand (`date -u -s`): Nura has no RTC and the forced power-off
  never saves the time, so it must be set after each boot before TLS works.
- `a5-diag` is not in Nura (only in the init and rescue image); the MUIC was
  already on USB from the boot, so nothing was needed there.

**Results.** `ping 172.16.42.2` OK, `ping 1.1.1.1` OK, `nslookup
dl-cdn.alpinelinux.org` OK, `sudo apk update` OK: `37182 distinct packages
available`. The apk index cache under `/var/cache/apk` is the only write to
SYSTEM so far; no package was installed.

**Not made persistent yet:** route, DNS and clock live in RAM; the PC rules are
lost at PC reboot. Making them permanent belongs in the device package (an
OpenRC script), through a rootfs rebuild.

## 27. The `reboot` hang: diagnosis so far, and screen banners (2026-10-20)

**Symptom.** `reboot` in Nura: the gadget tears down cleanly, the screen stays
on the Samsung logo, forced power-off (Volume Down + Power) needed. Seen three
times, repeatable.

**Reset path checked (read-only).** `syscon-reboot` (PMU+0x400 = 1) is in the DT
and `POWER_RESET_SYSCON=y`; the reset does happen (logo returns) and the init's
3 s Power hold reboots into TWRP through the same node. No watchdog node, no
power-off handler (separate, not hit yet), PSCI v0.1 without SYSTEM_RESET.
`reboot-mode` writes INFORM3 only for a known command; a plain `reboot` (cmd
NULL) writes nothing. Samsung's `sec_reboot()` writes INFORM2 = 0x12345678 and
INFORM3 = 0x12345670 first.

**Registers** (`mainline/tools/pmu-peek.c`, read-only mmap; `dd` on /dev/mem
gives EFAULT for MMIO on arm64): before the reboot PMU+0x404 = 0x20000000,
INFORM2 (0x808) = 0x12345678, INFORM3 (0x80c) = 0; after the forced power-off
and a normal boot, identical. INFORM2 already holds Samsung's value, INFORM3 = 0
is also the state of a boot that works, so the INFORM theory is unlikely but not
fully excluded (0x12345670 vs 0 is untested).

**USB.** `18d1:4ee2 SAMSUNG_Android` is TWRP (see EVIDENCE 6 and 18), not a
download mode. A first run suggested a slow boot (TWRP at +180 s, then Nura);
that was the forced recovery trip. Hands-off test, `reboot` at 01:20:08 and
6+ minutes untouched: only the gadget teardown, then no USB device at all until
the forced power-off. So it is a real hang before our gadget exists: S-Boot,
U-Boot before `bootm`, or early Linux. Screen: the Samsung logo (first runs;
the last run's description was not given).

**Open.** (1) Plain `reboot -f` from rescue (nothing mounted): not run, the
Volume Down hold missed. (2) If rescue works, `mount -o remount,ro /` + `reboot
-f` in Nura. (3) If rescue hangs too, write INFORM3 = 0x12345670 (PMU only)
before the reboot.

**Banners.** First version (13-row banners at top and bottom, big text
`KERNEL ALIVE`/`RESCUE MODE`, image `b6732974…`): on the phone the green banner
was bigger than wanted, and when Nura's boot output took over the bottom copy
scrolled away (init reset the scroll region before `switch_root`), leaving the
lower part of the login screen blank (old photo
`evidence/hw-mainline-m5e-nura-rw-login-2026-10-19.jpg`: the boot text and
login prompt end about two thirds down the 60-row console).

Second version: one compact banner pinned at the bottom, 7 rows: Tux (11
columns) beside one block-letter word, green `ALIVE` or red `RESCUE`, with a
blank row above. The log scrolls in a scroll region above it (rows 1-52) and
the region is **never reset**, not even at `switch_root`, so the banner should
stay through OpenRC and the login prompt. The top copy and the words `KERNEL`
and `MODE` are gone for compactness. In rescue the banner is repainted in red
without clearing the log. Checked with busybox under qemu: `sh -n` and a crude
screen emulator (rows 54-60, no overflow past 67 columns). **Not verified:**
that nothing in Nura resets the region or clears the screen (busybox `getty`,
OpenRC's consolefont service); a full-screen program on the console that resets
the region can overwrite the banner. If it disappears, the fallback is a
repaint loop started from init (chrooted into the new root, since the
initramfs root is gone after `switch_root`) or an OpenRC service in the
device package.
New image `out/a5y17lte-mainline-m5e-boot.img`, sha256 `661b68aa3582c18193db592822547adadf12901eeae06bcf3cd4a3c0013a732c`
(14,626,832 B; replaces `b6732974…`, `a4eb48ec…` and `e38f49cd…`, all in git
history).

Third version (Jimmy's mockup): the banner is a pixel-art Tux 13 rows tall
(2 console cells per pixel: rounded head, two eye holes, yellow beak, hollow
belly, flippers, yellow feet) with the label to its right in block letters,
two stacked words vertically centred beside it: `KERNEL` / `ALIVE` (green) or
`RESCUE` / `MODE` (red; the penguin is red too in rescue). Two copies: one
drawn at rows 1-13 right after the screen is cleared at init start (it scrolls
away with the log), one pinned at rows 48-60 with the log in a scroll region
above it (rows 1-46, never reset, so it should stay through Nura's boot as in
the second version, still unverified on the phone). Deviations from the
mockup: the belly is a black hole, not white, and the beak and feet are the
console's yellow-brown, because "the whole penguin green" was also asked (the
console has no orange; the belly could be white, at the cost of a green-only
penguin). Checked with busybox under qemu: `sh -n`, a screen emulator
rendering both copies (widest column 64 of 67; drawing takes about 0.8 s under
qemu, so far less on the phone). Image `out/a5y17lte-mainline-m5e-boot.img`,
sha256 `2cd79c35dc22e0e48ad3049b1b2e2c0831ebdce26aa768ffd92d839adbeca4eb` (14,626,832 B), replacing `661b68aa…`.

Phone result for the third version: penguin, colours and the `KERNEL ALIVE`
text look right, but each copy (13 rows) takes too much of the screen. A
garbled a5-diag info block in one photo was a frame caught mid-update (Jimmy),
not a bug.

Fourth version: each copy is 7 rows (was 13): Tux 12 pixels wide at 1 console
cell per pixel (head, two eye holes, yellow beak, flippers, hollow belly,
yellow feet) and the label on one line beside it in 3x5 block letters (5 rows,
vertically centred), `KERNEL ALIVE` green or `RESCUE MODE` red, about 62
columns wide in all. Same layout otherwise: a copy at rows 1-7 right after the
clear, one pinned at rows 54-60, the log in a scroll region (rows 1-52) that
is never reset. Checked with busybox under qemu: `sh -n` and the screen
emulator (both copies render, letters legible). Image
`out/a5y17lte-mainline-m5e-boot.img`, sha256 `2156feb8149ad1b6512cb7319f821c95144521947a0911243cc0bb87b3b0a9c8 (built from commit 2980aa8; the build time stamp comes from the HEAD commit, so rebuilding at a later commit gives other bytes)` (14,626,832 B), replacing
`2cd79c35…`.

Fifth version (Jimmy: same colours, about half the size again, and the label
`KERNEL ALIVE` renamed `KERNEL MODE`): each copy is 4 rows (was 7): a Tux 10
pixels wide at 1 console cell per pixel (head with two eye holes, yellow beak,
flippers with a hollow belly, yellow feet) and the label on one line beside
it, at the face row, in plain bright white text on a green (`KERNEL MODE`) or
red (`RESCUE MODE`) bar, about 36 columns wide in all. The 3x5 block letters
are gone (5 rows tall, too big for 4 rows), so the label is now ordinary
console text, not block letters. Layout otherwise unchanged: a copy at rows
1-4 right after the clear, one pinned at rows 57-60, the log in a scroll
region (rows 1-56) that is never reset. Checked with busybox under qemu: `sh
-n` and the screen emulator (both copies render). Image
`out/a5y17lte-mainline-m5e-boot.img`, sha256 `88aa19ce34967cd6b200f55e5a5eaf524d1750e4e7db5b46f4dd770f904593c8` (14626832 B), built at commit
869f03c (the build time stamp comes from the HEAD commit), replacing `2156feb8…`.

Sixth version (Jimmy: penguin 6 rows tall instead of 4, the rest the same): the
Tux is 10 pixels wide and 6 rows tall (rounded head, two eye holes, yellow
beak, flippers around a hollow belly, yellow feet); the banner is therefore 6
rows: copies at rows 1-6 and 55-60, scroll region rows 1-53. The label stays
on one line beside it, now at the beak row (row 3 of 6, was row 2 of 4), same
text and colours. Checked with busybox under qemu: `sh -n` and the screen
emulator. Image `out/a5y17lte-mainline-m5e-boot.img`, sha256 `996ed3645d518f97b9b89f78443083e3b40e582a1bad3cb0e906555836f494c9` (14626832 B),
built at commit a970597, replacing `88aa19ce…`.

Seventh version (Jimmy: penguin 10 rows tall instead of 6, the rest the same):
the Tux is 12 pixels wide at 2 console cells per pixel (24 columns, so the
pixels stay square) and 10 rows tall; the banner is therefore 10 rows: copies
at rows 1-10 and 51-60, scroll region rows 1-49. Shape: head, two eye holes,
yellow beak, flippers around a hollow belly, yellow feet. The label stays on
one line beside it at the beak row (row 4 of 10), same text and colours.
Checked with busybox under qemu: `sh -n` and the screen emulator (widest
column 53 of 67). Image `out/a5y17lte-mainline-m5e-boot.img`, sha256 `4b6fe1b0fef7061a852aca6d692d62f12ad0a3684008cb2ad04bc7197fa55116`
(14626832 B), built at commit 55ed892, replacing `996ed364…`.

## 28. Reboot hang: INFORM breadcrumb test, and `reboot recovery` also hangs (2026-10-22/23)

**Test A: breadcrumb through the rescue-mode Power hold.** In rescue mode
`pmu-poke` wrote PMU+0x81c = 0xdeadbeef. Then Power was held 3 s. That is not a
hardware reset: `mainline/init/init.c:113-120` (and `a5-diag.c:466-471`) call
`reboot(LINUX_REBOOT_CMD_RESTART2, "recovery")`, so it goes through
reboot-mode (INFORM3 = 0x12345674) and syscon-reboot (PMU+0x400). **It worked
and the phone reached TWRP** (the same result as in EVIDENCE 27). TWRP has no
/dev/mem node, so the registers could only be read after TWRP -> Reboot ->
System into Nura:

| Register | Value after TWRP and a boot to Nura |
|---|---|
| PMU+0x81c (breadcrumb) | 0x00000000 (written 0xdeadbeef: **did not survive**) |
| PMU+0x404 | 0x20000000 (same as EVIDENCE 27) |
| INFORM2 (0x808) | 0x12345678 (Samsung's sec_reboot() marker, not written by us; same as EVIDENCE 27) |
| INFORM3 (0x80c) | 0x00000000 |

Two resets (rescue -> TWRP, TWRP -> Nura) and two Samsung-side stages (S-Boot,
TWRP) sit between the write and the read, so the cleared breadcrumb does not say
which of them cleared it. Not informative about the hang.

**Test B: `sudo reboot recovery` inside Nura.** Same syscall as the Power hold in
Test A. **It hung at the Samsung logo**, like plain `reboot`; forced power-off
needed.

**Reading.** The reset path is the same in A and B (RESTART2 "recovery" ->
reboot-mode -> syscon-reboot), and A works while B hangs. So this does not
contradict EVIDENCE 27: that entry only showed that the path works from the
rescue init, and never that a named command works from Nura. What differs is
the state of the system at reset time (Nura: OpenRC, rw ext4 on mmcblk0p19, more
drivers bound, other shutdown callbacks), not the reset mechanism or the
reboot-mode value. The INFORM3 theory is now close to excluded: the value
0x12345674 is written in A and B alike. The breadcrumb test cannot decide it
further.

**Untested from EVIDENCE 27's open list:** (1) plain `reboot -f` from rescue;
(2) `mount -o remount,ro /` + `reboot -f` in Nura.

**Addendum (2026-10-23): plain `reboot -f` from rescue mode also hangs.** Samsung
logo for about 5 minutes, forced off with Volume Down + Power 10 s. (EVIDENCE 27
lists this test as not run; Jimmy says an earlier session had already seen it,
but it is recorded here as a run result.) Matrix so far:

| Where | Command | Result |
|---|---|---|
| rescue | `reboot(RESTART2, "recovery")` (Power hold) | works, TWRP |
| rescue | plain / `-f` (cmd NULL, INFORM3 untouched) | hangs |
| Nura | plain `reboot` | hangs |
| Nura | `reboot recovery` | hangs |

So the environment is not the only variable: a named command works in rescue
and a plain reboot does not. The earlier statement "INFORM3 theory close to
excluded" is withdrawn; it only held for the recovery case. Nura + recovery
hanging is still unexplained by that alone.

**Addendum 2 (2026-10-23): INFORM3 = 0x12345670 written from rescue, then `reboot -f`: still hangs at the Samsung logo.**
Forced off. The INFORM3-marker theory is disproven for the plain reboot. Only
RESTART2 "recovery" from rescue has been seen to work (INFORM3 = 0x12345674, and
S-Boot then boots TWRP). Not yet known whether the hang is in S-Boot or in our
U-Boot/Linux on a warm start: step 1b's uniLoader rebooted by PMU SWRESET every
30 s and came back each time (EVIDENCE 12), and TWRP -> Reboot -> System boots
our image, so a warm start of our payload can work; what is different after Linux
has run is the hardware state it leaves behind.

## 29. `reboot download` was a no-op: busybox `reboot` cannot pass a command (2026-10-25)

**Observation (Jimmy).** In rescue mode `reboot download` did nothing: no
reboot-mode notifier output in dmesg, and the phone stayed in rescue mode.

**Reading of the sources.**
- `mainline/init/init.c` has no reboot-mode notifier. It only calls
  `reboot(RESTART2, "recovery")` (init.c:113-120). The notifier is the kernel's
  `syscon-reboot-mode` from `mainline/dts/exynos7880.dtsi:197-203`:
  bootloader = 0x1234567d, download = 0x12345671, recovery = 0x12345674, written
  to INFORM3 (PMU+0x80c). Any other string, or NULL, writes nothing.
- The busybox build (`upstream/userspace/busybox/.config`, 1.36.1 defconfig) has
  `# CONFIG_FEATURE_CALL_TELINIT is not set`. Then `reboot` without `-f` does
  `kill(1, SIGTERM)` and ignores its argument. PID 1 (init.c, a5-diag keys)
  installs no signal handler, so nothing happens. This matches the no-op. I
  recalled busybox's halt behaviour from memory and did not read its source.
- Consequence: no busybox `reboot <cmd>` has ever passed a command. The
  Nura `reboot recovery` hang in EVIDENCE 28 Test B may have been a plain
  reboot. Not checked (Nura's reboot is not busybox).

**Change.** `a5-diag reboot CMD` (CMD = download, recovery or bootloader) calls
`reboot(RESTART2, CMD)` directly. Built as
`out/a5y17lte-mainline-m5f-boot.img`, sha256 `de085b24…a60f24`. The tracked
m5e image is unchanged. NOT yet run on the phone.

**Planned test.** (1) `a5-diag reboot recovery` from rescue (control; the Power
hold already reaches TWRP). (2) `a5-diag reboot download`: Odin screen means
S-Boot download mode works; a hang at the logo means S-Boot or the hardware
state after Linux, not the mode string.

**Result (Jimmy, 2026-10-25): `a5-diag reboot download` PASSED.** From rescue mode on
`m5f`, the phone went to S-Boot's real Odin screen ("Downloading... Do not turn
off target", teal background, download icon). So RESTART2 "download" ->
reboot-mode (INFORM3 = 0x12345671) -> syscon-reboot (PMU+0x400) works, and
S-Boot runs normally after our Linux has run.

Photo: `evidence/hw-mainline-m5f-odin-download-2026-10-25.jpg` (the Odin download screen).

**Reading.** A warm reset after our Linux is not a general hardware or S-Boot
failure: S-Boot starts and acts on INFORM3 (download here, recovery -> TWRP in
EVIDENCE 27/28). The hang (plain reboot, `reboot -f`, INFORM3 = 0x12345670 in
EVIDENCE 28) is on the path where S-Boot boots our own boot.img (our U-Boot and
Linux), after Linux has run. TWRP -> Reboot -> System starts the same image
fine, so what matters is the hardware state our Linux leaves behind, or what
S-Boot does for a normal boot given that state. Not yet separated: whether the
hang is in S-Boot before it hands over, in U-Boot, or in the kernel early boot.
The control `a5-diag reboot recovery` (run before the download test, Jimmy) landed in TWRP, same as the Power-hold path.

**Odin exit test (Jimmy, 2026-10-25): hangs too.** On the "Downloading..." screen
Volume Down did nothing (that screen has no cancel; the cancel key belongs to
the warning screen, which `reboot download` skips). Volume Down + Power held
together rebooted the phone to the Samsung logo, where it stayed about 5
minutes; forced off again. Matrix addition:

| Where | Command | Result |
|---|---|---|
| Odin (S-Boot download mode) | Volume Down + Power | hangs at the logo |

Caveat: the keys may still have been held when S-Boot sampled them after the
reset, so this is not a clean "normal boot" test. What it does show: the hang
does not need our Linux's shutdown path, since S-Boot itself was running between
our Linux and this boot. Whatever our Linux leaves behind survives an Odin
session (PMIC/MUIC registers, eMMC card state, DRAM contents, PMU INFORM
registers), or S-Boot's normal-boot path breaks after any reset that is not a
power cut. A forced power-off followed by power-on boots fine.

**Baseline PMU dump after a clean cold boot into rescue (Jimmy, 2026-10-25),
`pmu-peek`:** 0x404 = 0x20000000, 0x800 = 0, 0x804 = 0, INFORM2 0x808 =
0x12345678, INFORM3 0x80c = 0, 0x810 = 0, 0x814 = 0x00003100 (new, meaning
unknown), 0x818 = bus error (pmu-peek died there; 0x81c not read). The fault is
probably a secure-world-only register; not verified.

**Unplugged-cable test (Jimmy): hangs too.** USB cable pulled before
`reboot -f` from rescue: still the Samsung logo for the usual time. So cable
and charger detection are not the cause. The MUIC *register* state (manual mode
set by `a5-diag muic`) survives a reset and is not excluded by this.

**Next: U-Boot-only reset test** (`mainline/boot-reset-test.cmd`: banner, 8 s,
`reset`, no Linux). Loops back to the banner: Linux leaves the bad state, then
bisect drivers. Hangs at the logo: U-Boot or the reset is at fault.

**U-Boot-only reset test v1 (Jimmy, 2026-10-25): Samsung logo from the first
reset on, banner never seen. INVALID as a test, my mistake.** The built U-Boot
(`build/u-boot/.config`) has no video driver (no CONFIG_VIDEO), `# CONFIG_SYSRESET
is not set`, and on arm64 `reset_cpu()` in `arch/arm/mach-exynos/soc.c` is empty
(it only writes SWRESET `#ifdef CONFIG_CPU_V7A`). So `echo` shows nothing on the
screen, and `reset` did not reset: the phone most likely sat in U-Boot with the
Samsung logo still up. The conclusion "not Linux" does not follow. (Not run
after: whether the phone was really still in U-Boot.)

**Consequence for the real hang.** In the real image the screen also stays on
the Samsung logo until Linux draws its console, so "logo for 5 minutes" does
not say where the boot stopped: S-Boot, our U-Boot, or early Linux.

**v2 (`mainline/boot-reset-test.cmd`, image `ubreset2`, not yet flashed).** Draws
a red band into S-Boot's framebuffer (0x67000000), `dcache off` (CMD_CACHE is
enabled only for test builds, via BOOTCMD), waits 8 s, then does the PMU
SWRESET write (`mw.l 0x106b0400 1`). A band after the logo means our U-Boot ran.

**v2 result (Jimmy, 2026-10-25): no red band at all, only the Samsung logo.
INVALID again: my script never triggered DECON.** The panel is MIPI command mode
(EVIDENCE 11): it only shows new framebuffer content after a DECON trigger
(`HW_SW_TRIG_CONTROL` 0x14830070 = 0x10 in `a5-diag panel`, proven EVIDENCE 13).
v2 wrote the framebuffer and flushed the cache but did not trigger, so no band
could appear whether or not U-Boot ran. It says nothing about the hang. EVIDENCE
11 already had this; I should have applied it.

**v3 (`ubreset3`).** Same script plus `mw.l 0x14830070 0x10` after the draw. Same
reading of outcomes as v2. Note the panel keeps its own frame memory: if S-Boot
never redraws after the reset, a stale band stays instead of the Samsung logo.

**v3 result (Jimmy, 2026-10-25): an orange/red band at the top, together with the
Samsung logo, completely static for about 5 minutes; never cycled, never
vanished, never came back.** Forced off. Reading, with the limits: U-Boot ran
(the band exists) and `dcache off` + DECON trigger work, so the framebuffer
method is good. But the picture does not tell whether the reset happened. (a)
The SWRESET write from U-Boot did not reset and U-Boot sat at its prompt after
the script ended; or (b) it reset, S-Boot drew its logo without clearing the
framebuffer in DRAM (which still held our band), and then never started our
U-Boot again. Both look identical. Not concluded.

**v4 (`ubreset4`)** separates them: green stripes every second for 10 s after the
reset write (stripes = no reset), and a DRAM marker that turns the next boot's
band blue (blue = S-Boot started our U-Boot again).

**v4 result (Jimmy, 2026-10-25): red band, no green stripes, then frozen; no second
boot and no logo return. Forced off.** The mapping in my table ("reset happens,
S-Boot never restarts us, no Linux involved") is too strong. Established: U-Boot
ran and the SWRESET write stopped U-Boot (no stripes). Not established: that
the SoC reset. A frozen picture is also what a command-mode panel shows after a
dead reset path, or after an abort in U-Boot's write. One detail does not match
the Linux hangs: there the Samsung logo came back (S-Boot ran), here it did not.

Contrast to keep in view: step 1b's uniLoader did a plain PMU SWRESET from EL1
every 30 s and S-Boot started it again each time (EVIDENCE 12). So a plain
SWRESET is not poison by itself; U-Boot and Linux both leave something
different behind. Candidates: DRAM use (U-Boot relocates to the top of DRAM and
`dram_init()` probes every 256 MB bank with `get_ram_size()`, which writes;
uniLoader stays at 0x47000000), MMU/cache state, secure-monitor calls. Not
tested.

**v5 (`ubreset5`)**: stage stripes, then INFORM3 = recovery before SWRESET.

**v5 result (Jimmy, 2026-10-25): red band, one green stripe, then frozen; no blue,
no white stripes, no reboot; Samsung logo visible with the stripes. Forced off.**

**Correction: v3, v4 and v5 told us nothing about reset, and my v5 guide was
wrong.** The green stripe is drawn *after* the INFORM3 write, so it proves the
PMU write works; "stripes up to green = INFORM3 write failed" was my error. What
stops U-Boot after green is the next command, `sleep 3`. This U-Boot has no
working timer: CNTFRQ_EL0 = 0 at EL1 (EVIDENCE 11), `CONFIG_ARMV8_CNTFRQ_BROKEN`
is not set (`build/u-boot/.config:222`), and `get_tbclk()`
(`arch/arm/cpu/armv8/generic_timer.c:19-28`) just returns the register. So the
tick-to-time division gives 0, `get_timer()` never advances, and `sleep` loops
forever (derived from the source, not observed). That fits every run: v3 (band +
logo, static, sat in `sleep 8`), v4 (no stripes, `sleep 8`), v5 (hung in `sleep
3`). The SWRESET write was never executed in any of them, and the Samsung logo
stayed because no reset ever happened. The earlier "S-Boot never restarts us" and
"MMU mapping problem" readings are both withdrawn.

Side finding: U-Boot's `sleep`/`udelay` do not work on this board. Harmless
while U-Boot only boots Linux; fix later with `CONFIG_ARMV8_CNTFRQ_BROKEN` and
a rate from the DT.

**v6 (`ubreset6`)** has no `sleep`: it waits by filling scratch DRAM, then
INFORM3 = recovery and SWRESET as in v5.

**v6 result (Jimmy, 2026-10-25): red, green, blue stripe, then the phone RESET and
landed in TWRP; no hang.** So a PMU SWRESET written from our U-Boot (no Linux),
with INFORM3 = 0x12345674, works, and S-Boot runs the recovery path. Timing:
the `for` loop delays work where `sleep` did not.

Limits of this result. It was a *named* reset (recovery). The plain reset from
U-Boot is not tested, so "plain reset hangs in S-Boot" is still the old
Linux-side observation, not something v6 shows. And uniLoader's plain SWRESET
loop worked (EVIDENCE 12), so a plain reset is not poison for every payload.

**v7 (`ubreset7`)**: same as v6 but INFORM3 = 0 (plain), with the DRAM marker
(second boot draws blue). Loops if it works.

**v7 result (Jimmy, 2026-10-25): PLAIN reset from our U-Boot, no Linux, LOOPS.**
The red band, the green stripe and the white stripe appeared fresh on every
cycle (about one cycle per second, which is faster than I expected; Jimmy
confirmed the bands, so it is our U-Boot running each time, not S-Boot looping
alone). The Samsung logo showed between cycles; no hang. The marker did not
turn the band blue, so S-Boot or the reset clears that DRAM/framebuffer word.

**Conclusion so far.** A plain SWRESET (INFORM3 = 0) into our U-Boot image works
every time when Linux has not run. The hang in EVIDENCE 27/28 needs Linux to
have run before the reset. The reset mechanism, S-Boot's normal-boot path and
our U-Boot image are not the cause by themselves. What Linux changes is open:
hardware registers that survive SWRESET (PMIC/MUIC, eMMC card state, PMU
scratch), DRAM contents, or the way Linux stops.

**Bisect (this entry onward).** `mainline/rootfs/init` has `stage_check N`:
with `a5.stage=N` on the kernel command line, init stops after step N and runs a
plain `reboot -f`. Build with `STAGE=N MILESTONE=stageN ./build-mainline.sh`
(adds `setenv bootargs "<DT bootargs> a5.stage=N"` to the boot script).
Stages: 0 = kernel up + `a5-diag panel` only; 1 = after `a5-diag info/system`
(eMMC read, lock); 2 = after `a5-diag usb` (USB PLL/PHY pokes); 3 = after
`a5-diag android`; 4 = after the USB gadget bind; 5 = after muic + usbregs.
Reading: loops every few seconds = this stage is fine; Samsung logo for a
minute or more = the hang is at or before stage N. Start with 0: if it hangs,
the kernel's own drivers are enough and userspace is innocent; if it loops, go
to 2, then 4, then 5.

**Stage 0 result (Jimmy, 2026-10-25): "STAGE 0 reached" printed, then the plain
`reboot -f` HUNG at the Samsung logo (no loop, no recovery). Forced off.** So the
hang needs only the kernel plus init's mounts and `a5-diag panel`; the later
userspace steps (`usb`, `muic`, ...) are not needed. (Not strictly "userspace
innocent": init's mounts and the panel trigger are still in the picture, but
they touch no hardware that survives a reset, as far as I know.)

**Kernel bisect, by `initcall_blacklist=` (no DT change).** `build-mainline.sh`
now takes `BARGS` (extra kernel arguments, added to the DT bootargs by the boot
script) next to `STAGE`. Names from `upstream/linux/System.map`. Stage 0 needs
no disk, so the storage and USB drivers can be left out.

Test `bl1` (STAGE=0): blacklist `dw_mci_exynos_pltfm_driver_init`,
`dw_mci_pltfm_driver_init` (eMMC), `dwc3_exynos_driver_init`,
`dwc3_driver_init`, `exynos5_usb3drd_phy_init` (USB), `gpio_keys_init`,
`i2c_gpio_init`. Loops = the cause is among those; then split (eMMC / USB /
rest). Still hangs = core drivers (pinctrl, CMU, PMU, power domains, timers) or
DRAM use; then DT node bisect and a `mem=` test.

**bl1 result (Jimmy, 2026-10-25): "STAGE 0 reached" printed, then the plain reboot
HUNG at the Samsung logo again.** eMMC (dw_mci), USB (dwc3 + PHY), gpio-keys
and i2c-gpio are not needed for the hang (their initcalls were blacklisted).

What is left at stage 0 is small (`mainline/dts/exynos7880*.dts*`): 8 Cortex-A53
CPUs brought up by PSCI v0.1 (calls into Samsung's secure monitor), GIC, arch
timer, the two pinctrl blocks, CMU_FSYS, the PMU syscon (syscon-reboot and
-mode), fixed clocks/regulators, simpledrm/fbcon, and all of DRAM.

Next, one change at a time, cheapest first:
- `nosmp` (image `nosmp`): no secondary CPU is started, so no PSCI CPU_ON.
  Linux stops the other cores with an IPI at restart but never powers them off
  through PSCI, which Samsung's own kernel may do. Loops = SMP/PSCI is the cause.
- `mem=512M` (image `mem512`): Linux only touches the first 512 MB of DRAM.
  Loops = Linux scribbles on a DRAM area the next boot needs; then bisect by size.
  Caveat: a named reset (recovery/download) works after Linux, so any theory
  must explain why only the plain path breaks.

**nosmp result (Jimmy, 2026-10-25): "STAGE 0 reached" printed, then the plain reboot
hung at the Samsung logo (about 5 minutes, forced off). Same as stage 0 and bl1.**
Photo: `evidence/hw-mainline-nosmp-2026-10-25.jpg`.

**Correction to my earlier message.** Jimmy first described the photo as a
"second boot attempt" (a second KERNEL MODE banner and an mmc_host line). I
treated that as a change in behaviour. That was wrong. The photo shows ONE boot:
init draws a banner at the top and pins a second copy at the bottom
(`mainline/rootfs/init`, banner comment), the "STAGE 0 reached: plain reboot -f
in 3 s" line sits below the top banner, and the mmc_host line is stamped
`[ 0.304065]`, an early kernel message of the same boot, shown on the last row of
the scroll region. The frame was taken before the reboot; no Samsung logo is in
it. So `nosmp` did not change anything: the first plain reboot hangs.

**Reading.** Starting no secondary CPU does not help, so PSCI CPU_ON and the
parked secondaries are not the cause (the boot CPU still runs, and the
PSCI/monitor path is otherwise unchanged). Still open: DRAM use (`mem512`,
built), and the core drivers (CMU, pinctrl, PMU, GIC/timer, simpledrm/fbcon,
regulators).

**mem512 result (Jimmy, 2026-10-25): the usual single-boot screen (STAGE 0 line +
pinned banner), then the plain reboot hung at the Samsung logo.** So Linux using
DRAM above 512 MB is not the cause. (It still uses the first 512 MB, including
S-Boot's own area around 0x43e00000, EVIDENCE 11; that stays open.)

**Why bisect inside the kernel instead of by driver.** Facts so far: plain reset
from U-Boot alone loops (v7); a named reset (recovery, download) after Linux
works; a plain reset after Linux hangs, with every driver group tried so far
removed (eMMC, USB, keys, i2c, SMP) and with DRAM use cut to 512 MB. One more
hint from the code: `reboot -f` and the named resets run the same
`kernel_restart()` path in Linux (device shutdown, syscon-reboot), so that path
is not what differs; INFORM3 is.

**Checkpoint bisect.** `mainline/debug/a5-rstlvl.patch` (debug only, applied for
the build when `RSTLVL=N` is set, then reverted; never committed to the kernel
branch) adds `a5rst=N` to the kernel command line: the kernel writes PMU SWRESET
itself (0x106b0400 = 1, after a 300 ms delay) at checkpoint N: 10 = start of
`kernel_init_freeable()`, 0-7 = after initcall level N (core, postcore, arch,
subsys, fs, device, late), 8 = after all initcalls, before userspace. INFORM3 is
left alone (plain reset). Build: `RSTLVL=N MILESTONE=rstN ./build-mainline.sh`.
Loops (logo, then the console banner again, repeatedly) = fine up to there;
hang at the logo = the cause is at or before checkpoint N. Start with 8
(everything in the kernel, no userspace, no `reboot` syscall).

**rst8 v1 result (Jimmy, 2026-10-25): nothing readable on screen, a brief
flash/flicker, then straight to the Samsung logo, stuck (about 5 minutes, forced
off). INVALID, the same trap as v2 of the U-Boot test.** The panel is
command-mode and only updates after a DECON trigger (EVIDENCE 11, 13); that
trigger is set by `a5-diag panel` in init, and checkpoint 8 runs before
userspace. So nothing could be seen whether or not the checkpoint was reached,
and a logo that stays does not show a reset happened.

**rst8 v2** (image `rst8`, sha256 `cc11bd9a…fa18d4`, replaces v1): at the
checkpoint the kernel draws a white stripe into S-Boot's framebuffer
(0x67000000, row 130 + 70 * N, 40 rows; row 60 for checkpoint 10), writes the
DECON HW trigger (0x14830070 = 0x10), waits 2 s, then writes PMU SWRESET. A
stripe on screen = the checkpoint was reached. A loop = a stripe, the logo,
the console, a stripe, ... (the U-Boot band does not appear here; only the
kernel's stripe).

**rst8 v2 result (Jimmy, 2026-10-25): checkpoint 8 REACHED, then the plain reset
hung at the Samsung logo (no loop).** Photo `evidence/hw-mainline-rst8-checkpoint8-2026-10-25.jpg`:
the kernel log shows `[0.179777] a5rst: checkpoint 8, PMU SWRESET in 2 s`, after
all initcalls (`clk: Not disabling unused clocks` just before it) and before any
userspace. The eMMC was probed on another CPU meanwhile (0.24-0.31 s: "new high
speed DDR MMC card", mmcblk0 p1-p25). No white stripe is visible in the photo;
likely the console scroll repainted over it (not checked), so the log line is
the proof. The whole kernel boot, from entry to this point, takes 0.18 s.

**Conclusion.** Booting the kernel to the end of its initcalls, with no
userspace and no `reboot` syscall, is enough: a plain SWRESET after it hangs,
while a plain SWRESET from U-Boot alone loops (v7). The cause is therefore
inside the kernel's own boot, between U-Boot's `bootm` and checkpoint 8.
INFORM3 is not the issue for a plain reset here; the `reboot -f` path is not
either.

**Next checkpoints** (`mainline/debug/a5-rstlvl.patch` extended): 11 = in
`start_kernel()` right after `setup_arch()` (fixmap mappings, counter-based
2 s wait), 10 = start of `kernel_init_freeable()`, 0-7 = after initcall level N.
Images `rst10` and `rst11` are built. Order: 10 first (midpoint). Hang at 10:
test 11, then head.S. Loop at 10: bisect levels 0-7 (all within about 0.15 s of
boot).

**rst10 result (Jimmy, 2026-10-26): white stripe appeared (checkpoint 10
reached, start of `kernel_init_freeable()`), then the plain reset hung at the
Samsung logo, no loop.** So the cause is at or before checkpoint 10, i.e. in
head.S / `start_kernel()` / `setup_arch()` up to `rest_init()`. Next: `rst11`
(checkpoint right after `setup_arch()`). Hang at 11: cause is in head.S or
`setup_arch()` (or what U-Boot leaves behind); loop at 11: cause is between
`setup_arch()` and `kernel_init_freeable()`.

**rst11 result (Jimmy, 2026-10-26): white stripe appeared (checkpoint 11, right
after `setup_arch()`), then the plain reset hung at the Samsung logo, no loop.**
The cause is at or before checkpoint 11.

**Next: `rststub`, U-Boot's hand-off without any kernel.** v7 reset from the
start of U-Boot, before `bootm`, so it never tested the state `bootm` leaves
(device removal, cache/MMU cleanup, DT fixups). `rststub` (`STUB=1 MILESTONE=rststub
./build-mainline.sh`) replaces the kernel Image in the FIT with a 192-byte arm64
stub (`mainline/debug/rst-stub.S`): `bootm` runs unchanged and jumps to it; the
stub draws a white stripe (row 600), triggers DECON, waits 2 s and writes PMU
SWRESET (plain). Loops (stripe, logo, console, stripe, ...) = the hand-off is
fine, the cause is in the kernel's early boot (head.S, `setup_arch()`). Hangs at
the logo = `bootm`'s hand-off state is the cause; the kernel is innocent.

**rststub result (Jimmy, 2026-10-26): white stripe appeared, then the plain reset
hung at the Samsung logo, no loop.** With no Linux code at all, U-Boot's `bootm`
hand-off followed by a plain SWRESET hangs, while a plain SWRESET from U-Boot
before `bootm` loops (v7). So the cause is in what `bootm` does: the
kernel is innocent (all the kernel checkpoints 8, 10, 11 hang for the same reason).

**Bisect inside `bootm`** (`mainline/debug/a5-ubrst.patch`, debug only, applied for
the build when `UBRST=N` is set, then reverted): `boot_jump_linux()` resets itself
(stripe at row 130 + 70 * N, DECON trigger, 2 s counter wait, PMU SWRESET) at point
N. 1 = start of `boot_jump_linux()` (everything before it is done: FIT load and
hash, DT fixups, ramdisk relocation); 2 = after `bootm_final()` (device removal,
`board_quiesce_devices`); 3 = after `cleanup_before_linux()` (interrupts, icache
and dcache off, MMU off). Not covered by 1-3: PSCI/EL switch and the jump (the
stub reached its stripe, so they work). Build: `UBRST=N MILESTONE=ubrstN
./build-mainline.sh`. Loop = fine up to there; hang = the cause is at or before N.
Order: 2 first (midpoint). Hang at 2: test 1; loop at 2: test 3.

**ubrst2 result (Jimmy, 2026-10-26): stripe appeared (higher on screen, as
expected for row 270), the screen went briefly black, then the plain reset hung
at the Samsung logo, no loop.** The cause is at or before `bootm_final()`: the
cache/MMU cleanup and the jump are not needed. Next: `ubrst1` (start of
`boot_jump_linux()`, i.e. after FIT load, hash, DT fixups and ramdisk
relocation). Hang at 1: the cause is in `bootm`'s preparation (memory written
by the load/relocation, DT fixups). Loop at 1: the cause is in `bootm_final()`
(`board_quiesce_devices`, `dm_remove_devices_active`).

**ubrst1 result (Jimmy, 2026-10-26): stripe (higher up, as expected), black,
then the plain reset hung at the Samsung logo, no loop.** The cause is in
`bootm`'s preparation, before `boot_jump_linux()`: FIT load and hash, DT fixups
or ramdisk relocation. (v7 never loaded or relocated anything.)

**Bisect of the preparation, from the boot script** (`bootm` has sub-commands, so
no U-Boot patch is needed): `mainline/boot-prep{C,A,B}.cmd` run part of `bootm`,
then the v7 reset test (stripes, plain SWRESET), all with the stub FIT (STUB=1).
C = `bootm start` + `loados` (FIT parse, hashes, kernel copy to 0x48000000);
A = C + `ramdisk` (relocation); B = A + `fdt` (copy, fixups). Loop = fine up to
there; hang = cause at or before. Order: A first. Hang at A: test C. Loop at A:
test B. Build: `STUB=1 BOOTCMD=boot-prepX.cmd MILESTONE=ubprepX ./build-mainline.sh`.

**ubprepA result (Jimmy, 2026-10-26): red, green and white bands appeared, then
the plain reset hung at the Samsung logo, no loop.** The cause is in `bootm
start`, `loados` or `ramdisk` (relocation); the DT step is not needed. Next:
`ubprepC` (start + loados). Hang at C: FIT parse/hash or the kernel copy; loop at
C: the ramdisk relocation.

**ubprepC result (Jimmy, 2026-10-26): red, green, white bands, then the plain
reset hung at the Samsung logo, no loop.** The cause is in `bootm start` or
`loados` (FIT parse and hash, kernel copy to 0x48000000). `ramdisk` and `fdt` are
not needed.

**Next: what does `loados` touch?** Candidates: (1) the write to DRAM at
0x48000000 (the FIT's load address; DRAM may hold something that survives a
reset, or secure/S-Boot data); (2) the FIT parse and hash (reads only). Images
(v7 reset test after one command, `mainline/boot-mem{1,2,3}.cmd`):
`ubmem1` = `mw.l 0x48000000 ... 0x30` (192 bytes, like the stub), `ubmem2` = the
same at 0x50000000, `ubmem3` = `iminfo` of the FIT (hashes, read only). Order: 1.
Hang at 1: DRAM at 0x48000000 is off limits, then 2 shows whether it is only that
region. Loop at 1: test 3 (hash) and then `bootm start` alone.

**ubmem1 result (Jimmy, 2026-10-26): red, green, white bands, then the plain
reset hung at the Samsung logo, no loop.** A 192-byte DRAM write at 0x48000000,
with no `bootm` at all, is enough to make the next plain reset hang. This is the
cause of the whole EVIDENCE 27-29 hang (the kernel's own first words land at
0x48000000 too). Next: `ubmem2` (same write at 0x50000000) to see whether only
that region is affected.

**ubmem2 result (Jimmy, 2026-10-26): LOOPS (red, green, white bands repeating,
no hang).** The same 192-byte write at 0x50000000 is harmless; the one at
0x48000000 is not. Side note: with the loop running, Volume Down + Power did not
power the phone off (it did on the hanging images) and the loop just carried on;
a loop can only be left through the recovery key combo at the logo (or by
flashing from another way).

**Mapping the edges** (same test, other addresses; `mainline/boot-mem{4..7}.cmd`):
`ubmem4` 0x4c000000, `ubmem5` 0x49000000, `ubmem6` 0x48100000, `ubmem7`
0x47fff000 (just below the known-bad address). Known: 0x48000000 bad, 0x50000000
ok. Order: 4 first, then bisect the bracket with 5/6; 7 shows whether the region
starts exactly at 0x48000000.

**ubmem4 result (Jimmy, 2026-10-26): LOOPS.** The write at 0x4c000000 is fine, so
the bad region's upper edge is between 0x48000000 and 0x4c000000. Next: `ubmem5`
(0x49000000).

**ubmem5 result (Jimmy, 2026-10-26): LOOPS.** The write at 0x49000000 is fine, so
the bad region lies within 0x48000000-0x49000000. Next: `ubmem6` (0x48100000).
How the loop was left: Download mode on purpose, then Volume Down (cancel); that
reboot stuck on the plain Samsung logo (no bands, same kind of hang); forced off
with Volume Down + Power, then Volume Up + Power into TWRP.

**ubmem6 result (Jimmy, 2026-10-26): LOOPS.** The write at 0x48100000 is fine, so
the bad region lies within 0x48000000-0x48100000 (1 MiB). The recovery combo
(Volume Up + Home + Power) at the logo left the loop cleanly into TWRP this time.
Next: `ubmem7` (0x47fff000) for the lower edge.

**ubmem7 result (Jimmy, 2026-10-26): LOOPS.** The write at 0x47fff000 is fine, so
the bad region starts at 0x48000000 or just above it, and ends before
0x48100000.

**Bisect inside 0x48000000-0x48100000** (`mainline/boot-mem{8..11}.cmd`): `ubmem8`
192 B at 0x48001000, `ubmem9` 192 B at 0x48010000, `ubmem10` 192 B at
0x48080000, `ubmem11` only 96 B (0x18 words) at 0x48000000 (is the bad part within
the first half of the 192 bytes?). Order: 9 first. Loop at 9: the region is
below 0x48010000 (then 8, then narrow); hang at 9: it extends past 64 KiB (then
10).

**ubmem9 result (Jimmy, 2026-10-26): HANG** (bands, then the plain Samsung logo,
no loop; forced off with Volume Down + Power). The write at 0x48010000 is bad, so
the bad region reaches past 64 KiB; it ends before 0x48100000 (ubmem6 loops).
Next: `ubmem10` (0x48080000).

**ubmem10 result (Jimmy, 2026-10-26): LOOPS.** The write at 0x48080000 is fine, so
the bad region ends between 0x48010000 and 0x48080000 (it starts at or just
above 0x48000000; 0x47fff000 is fine). Probes: `ubmem12` 0x48040000 (midpoint),
`ubmem13` 0x48020000, `ubmem14` 0x48060000. Order: 12 first.

**ubmem12 result (Jimmy, 2026-10-26): LOOPS.** The write at 0x48040000 is fine, so
the bad region ends between 0x48010000 and 0x48040000. Next: `ubmem13`
(0x48020000).

**ubmem13 result (Jimmy, 2026-10-26): LOOPS.** The write at 0x48020000 is fine, so
the bad region ends between 0x48010000 and 0x48020000. Probes: `ubmem15`
0x48018000 (midpoint), `ubmem16` 0x48014000, `ubmem17` 0x4801c000. Order: 15 first.

**ubmem15 result (Jimmy, 2026-10-26): LOOPS.** The write at 0x48018000 is fine, so
the bad region ends between 0x48010000 and 0x48018000 (0x48010000 itself is bad,
ubmem9). Next: `ubmem16` (0x48014000).

**ubmem16 result (Jimmy, 2026-10-26): HANG** (bands, then the plain logo; forced
off). The write at 0x48014000 is bad, so the bad region ends between 0x48014000
and 0x48018000. Known: bad at 0x48000000, 0x48010000, 0x48014000; fine at
0x47fff000, 0x48018000, 0x48020000, 0x48040000, 0x48080000, 0x48100000,
0x49000000, 0x4c000000, 0x50000000.

**Don't pin the last 16 KiB; use the result.** Linux's memory node covers this
region, so the kernel was writing there anyway (not only through the load
address). Change (`reloc0`): a no-map reserved-memory entry
`sboot-reset@48000000` (128 KiB, covers the bad region with margin) in the DT, and
the FIT's kernel load/entry moved from 0x48000000 to 0x48200000 (the arm64 Image
is relocatable at any 2 MiB-aligned address). `reloc0` = `STAGE=0` (kernel up +
panel, then a plain `reboot -f`): if the DRAM theory is complete, it LOOPS (the
first time a plain reset after Linux does). Hang = another bad region exists
(e.g. in the initrd/FDT placement or in what Linux writes elsewhere); then bisect
with the checkpoints again.

**reloc0 result (Jimmy, 2026-10-27): LOOPS. THE RESET HANG IS FIXED.** "STAGE 0
reached: plain reboot -f in 3s" on the console, then the phone rebooted by itself
and cycled logo, console banner, logo, repeatedly. Left with Volume Up + Home +
Power into TWRP.

**Root cause (EVIDENCE 27-29).** A write into DRAM at 0x48000000-about 0x48016000
(bad at 0x48000000, 0x48010000, 0x48014000; fine at 0x47fff000, 0x48018000 and
every other probe up to 0x50000000) makes the next plain SWRESET hang S-Boot at
the Samsung logo. The same reset after a named reset (recovery, download) worked,
and a plain reset from U-Boot without any write worked, which is why the hunt went
through the kernel, U-Boot's `bootm` and the drivers first. What lives there is
unknown (S-Boot state that it re-reads after a warm reset). Fix: a no-map
reserved-memory entry (128 KiB at 0x48000000) in the DT, and the kernel loaded at
0x48200000 instead of 0x48000000. Not yet checked: the exact end (between
0x48014000 and 0x48018000, covered by the 128 KiB margin), other bad regions that
a full boot did not touch.

Next: `m5f` = the normal Nura boot image with this fix; test `sudo reboot` in Nura.

**m5f result (Jimmy, 2026-10-27): PASSED.** `sudo reboot` from Nura restarted the
phone cleanly, no hang at the Samsung logo, and `ssh user@172.16.42.1` worked right
after (welcome banner). The reboot-hang fix is confirmed on the real boot image
(`out/a5y17lte-mainline-m5f-boot.img`, sha256 `8a560001…5f84`, commit 8381b93).
The root cause stays as written under reloc0 (DRAM at 0x48000000-~0x48016000).

## 30. Persistence of route, DNS and clock (2026-10-27)

What the rootfs already has: `swclock` (boot runlevel; restores the time of the
last clean shutdown), `chronyd` (default; `pool pool.ntp.org iburst`, `makestep 1
-1`, so it steps the clock whenever NTP is reachable), `routewrangler` and
NetworkManager (usb0 unmanaged). `/etc/resolv.conf` is the systemd-resolved stub
(`nameserver 127.0.0.53`) with nothing behind it under OpenRC.
So the clock needs only a route and DNS: chronyd sets it by itself once the
network works. Package `device-samsung-a5y17lte` 3-r3 (in git, rootfs not yet
rebuilt): `a5y17lte-usbnet` (+ OpenRC service, default runlevel, after
unudhcpd.usb0, before chronyd) adds `default via 172.16.42.2 dev usb0 metric 600`
whenever usb0 is 172.16.42.1 and nothing else provides a default route (polls
every 5 s, so a cable plugged in later works); post-install writes real
nameservers (1.1.1.1, 9.9.9.9) when resolv.conf is the stub; `build-pmos.sh`
repeats that on the image (post-install ordering trap, like hwclock).

**Applied live and tested (2026-10-27, Jimmy OK'd).** On the running Nura rootfs
(files only, via `sudo`): `/usr/bin/a5y17lte-usbnet`, `/etc/init.d/a5y17lte-usbnet`,
`rc-update add a5y17lte-usbnet default`, `/etc/resolv.conf` with 1.1.1.1/9.9.9.9
(the same files as package 3-r3; the rootfs image on the PC is still 3-r2 and
gets them at the next `build-pmos.sh`). The PC's NAT rules from EVIDENCE 26 had
been lost (PC side, runtime only) and were re-added (MASQUERADE 172.16.42.0/24 ->
wlp2s0, DOCKER-USER ACCEPT for enx02a517000002).
Result: the service added the default route by itself within 5 s; ping 1.1.1.1
and name resolution worked; `chronyd` stepped the clock by 604069 s (the stale
swclock date, 19 Oct) as soon as it could reach NTP. Then `sudo reboot` (clean
restart, thanks to m5f): after boot, with no manual step, `default via
172.16.42.2 dev usb0`, resolv.conf kept, clock right (swclock + chronyd), service
started, DNS and ping to dl-cdn.alpinelinux.org OK. PERSISTENCE PASSED.
Remaining caveats: the PC's NAT rules are not persistent (PC side); a phone
without the cable gets no time beyond swclock's last-shutdown time; the user "user"
has a password (placeholder 147147), `sudo` asks for it, root login by SSH is off.

**PC side persistent (2026-10-27, Jimmy OK'd).** `tools/install-pc-nat.sh` (sudo)
installs `/usr/local/sbin/a5y17lte-pc-nat` (from `tools/pc-usbnet-nat.sh`:
`ip_forward=1`, MASQUERADE for 172.16.42.0/24 to anywhere outside it, so any uplink
works, and ACCEPTs for enx02a517000002 in DOCKER-USER, or FORWARD if Docker is not
running; idempotent), `/etc/systemd/system/a5y17lte-nat.service` (oneshot, enabled,
`After=docker.service`, `PartOf=docker.service` so a Docker restart re-applies it),
and `/etc/sysctl.d/99-a5y17lte-forward.conf`. Checked: the manual rules deleted,
the service recreated them, a restart adds no duplicates, the phone pings
1.1.1.1 and resolves names. Not tested: an actual PC reboot (the service is
enabled; check after the next one with `systemctl status a5y17lte-nat`). Undo: see
the header of the install script.

## 31. Touchscreen: findings from the vendor tree (2026-10-27, no hardware yet)

Sources: `upstream/k7880` `exynos7880-a5y17lte_common.dtsi`, `..._eur_open_0N.dts`,
mainline v7.2 `drivers/input/touchscreen/zinitix.c`.

- **The touch IC depends on the board revision.** Rev 00 (`_00.dts`): Samsung
  `sec,sec_ts` at I2C 0x48 (firmware `mc44_a7x.bin`, supply LDO34 "vdd_ldo34");
  the Zinitix node is disabled there. Revs 01-03 (and the common dtsi):
  Zinitix ZT7538, `zinitix,bt532_ts_device` at 0x20, supply LDO34 (rev 01/02) or
  a fixed "tsp_avdd" regulator (rev 05/08). Which revision our phone is: unknown.
- **Mainline has the driver for Zinitix**: `zinitix.c` lists bt532 and bt538
  (and bt541). No mainline driver for `sec_ts`. So a Zinitix revision is a
  DT-only job; a `sec_ts` revision would need a new driver.
- **Wiring** (vendor DT): touch I2C = `i2c@13890000` (`i2c_2`, pins gpc2-0 SDA,
  gpc2-1 SCL, function 2; pin controller NFC), IRQ gpa0-5 (ALIVE, already in our
  DT), supply = S2MPU05 LDO34 (3.3 V), the PMIC at 7-bit 0x66 on
  `hsi2c@10610000` (HSI2C_CCORE_AP, gpm0-0 SDA, gpm0-1 SCL; pin controller CCORE),
  IRQ gpa0-2. Mainline v7.2 has S2MPU05 support (`sec-i2c.c`, `s2mps11.c`,
  `samsung,s2mpu05.yaml`), so the PMIC can be a normal node. The pin driver
  already has the banks (gpm0 in CCORE, gpc2 in NFC); our DT has only the ALIVE
  and TOP controllers, so CCORE and NFC need nodes. No CMU_PERI driver yet
  (I2C clocks): as with the MUIC, bit-banged `i2c-gpio` buses are the first step.
- **Plan**: (a) `i2c-gpio` buses on gpm0-0/1 (PMIC) and gpc2-0/1 (touch) in the
  DT with the CCORE and NFC pin controllers; in Nura use `i2c-tools`: read the
  PMIC ID, read/enable LDO34 (RAM only, a PMIC register write), then scan the
  touch bus for 0x20 or 0x48 to learn the revision. (b) If 0x20: Zinitix node
  (`zinitix,bt538`, size 1080x1920, IRQ gpa0-5, supply from the PMIC node) with
  the mainline driver, then `evtest`. If 0x48: decide between a new driver and
  something else. (c) Then Phosh.

**m6a probe (Jimmy booted it, 2026-10-27): the bit-banged buses work.** The kernel
registered `i2c-gpio-muic` (i2c-0), `i2c-gpio-pmic` (i2c-1), `i2c-gpio-touch`
(i2c-2); the new CCORE and NFC pin controllers probed without a hang (the
gate_pinctrl clock was left on by S-Boot).
- **PMIC found**: 0x66 on i2c-1; register 0x00 (ID) = 0x82. Register numbers are the
  `enum S2MPU05_reg` indices: L32CTRL 0x4e, L34CTRL 0x50, L35CTRL 0x51. At boot
  all three read 0x28 / 0x3c / 0x3c (the voltages 2.8 / 3.3 / 3.3 V are already
  set, the enable bits [7:6] are 00 = off). Writing 0xe8 / 0xfc / 0xfc turned
  them on, and the touch bus still showed nothing at 0x08-0x77; the values were
  written back afterwards (RAM state only).
- **The touch IC is powered by a GPIO, not the PMIC**: with gpd1-4 driven high
  (the "tsp_avdd" regulator-fixed of the rev 05/08 DTs, 3.3 V) a device
  ACKs at **0x20** on i2c-2 (gpc2-0/1). So this phone has the rev >= 05 wiring and
  the Zinitix address 0x20 (not Samsung's `sec_ts` at 0x48).
- **Odd readback**: register reads return the pointer then 1, 2, 3 (little-endian 16-bit words):
  `w2 0x80 0x00 r8` -> `80 00 01 00 02 00 03 00`, `w2 0x34 0x12 r4` -> `34 12 01 00`,
  and every register tried (0x00, 0x11, 0x12, 0x14, 0xc0, 0xc1, 0xcc, 0x121) gave
  its own address. Not a real Zinitix register file (chip revision, resolution
  would differ). Possibly the IC is in its bootloader/ROM state or needs a
  reset/enable sequence first; the mainline driver's init (SWRESET, then
  reads) is the real test. Tools used: `i2c-tools`, `libgpiod` (installed on the phone
  with apk). Next: `m6b` = Zinitix node (bt538, 1080x1920, IRQ gpa0-5), tsp_avdd
  regulator-fixed on gpd1-4, kernel config TOUCHSCREEN_ZINITIX.

**m6b result (Jimmy, 2026-10-27): TOUCHSCREEN WORKS.** `Zinitix-TS 2-0020` probed on
the first try (the only message: "supply vcca not found, using dummy regulator",
harmless); input device "Zinitix Capacitive TouchScreen" on /dev/input/event0
(1080x1920, 5 slots, BTN_TOUCH + multitouch), IRQ `bt538` on gpa0-5. The odd
register readback seen with `i2ctransfer` did not matter: the driver's own init
works. Jimmy tapped, dragged and used two fingers for 30 s; `evtest` captured
3751 lines: 630 ABS_MT_POSITION_X events, X 52-1030 and Y 30-1599 (the bottom
strip was not touched, the physical home key lives there), BTN_TOUCH down/up pairs,
tracking ids counting up, and MT slots 0 (72 events) and 1 (73): real two-finger
multitouch. The DT node, `tsp_avdd` (gpd1-4) and `CONFIG_TOUCHSCREEN_ZINITIX=y` are
in the tree and in `out/a5y17lte-mainline-m6b-boot.img` (commit 867fa24); the
pmOS kernel package gets them at the next `build-pmos.sh`.

**What Phosh still needs.** A display. Today the screen is S-Boot's framebuffer
(`simple-framebuffer`) on a command-mode panel that only updates after a DECON
trigger (EVIDENCE 11, 13), set once by `a5-diag panel`. Phosh/phoc need DRM/KMS
(at least simpledrm) and a way to trigger the panel after every frame. See
CLAUDE.md roadmap: the DECON/DSI display driver was planned after the CMU driver.

## 32. Phosh on Nura (2026-10-27)

**Correction to the plan: no "trigger helper" is needed.** The panel refreshes by
itself in HW/TE continuous mode once `a5-diag panel` writes DECON 0x14830070 =
0x10 at boot (EVIDENCE 13), and simpledrm + fbdev emulation leave that intact
(EVIDENCE 20). `/dev/dri/card0` is simpledrm on the S-Boot framebuffer.

**Install** (on the running Nura, apk over the PC's NAT): `phosh phoc squeekboard
elogind greetd mesa-dri-gallium mesa-egl mesa-gles dbus-openrc polkit-elogind`
(411 packages, SYSTEM 545 MB -> 1.3 GB used). NOT `postmarketos-ui-phosh`: it
depends on `postmarketos-usb-moded`, which would take over the USB gadget (our
SSH link). Problem met: `postmarketos-mkinitfs`'s apk trigger fails ("No kernel
found in /boot", we boot from the FIT in the BOOT partition) and aborts the
transaction; worked around by replacing `/usr/bin/mkinitfs` with a stub and
`apk fix --no-scripts` (apk state clean afterwards). OPEN: the trigger fails again
on any later apk transaction that touches /lib/firmware; needs a permanent fix in
the device package.

**Session**: `/usr/local/bin/a5-phosh-session` (phoc with `WLR_RENDERER=pixman`,
GTK `GSK_RENDERER=cairo`, Mesa swrast) and `/etc/greetd/config.toml`
(`initial_session` = autologin `user` on vt 1). `elogind` and `polkit` added to the
default runlevel; `greetd` started by hand (not yet enabled at boot). After 25 s:
`phoc`, `gnome-session`, `phosh`, `squeekboard` running, loginctl sessions for
`user` active.

**Touch under Phosh: diagnosis (2026-10-27).** With Phosh running the touchscreen
was dead from the start, though `evtest` without Phosh worked. Findings:
- The touch driver powers the IC off when nobody has the input node open
  (`tsp_avdd` disabled, 0 users): normal. Under Phosh the node is open.
- Dead state = the IC holds INT (gpa0-5) LOW with an unread event pending
  (status register 0x80 = e.g. `0x09 0x00 0x00 0x00 <x> <y>`) and the driver's
  falling-EDGE interrupt never fires again (IRQ count frozen, line low). Writing the
  clear command by hand (`i2ctransfer -f -y 2 w2@0x20 0x03 0x00`) released the line
  and zeroed the status at once. After a fresh driver start touches worked for
  a while (Jimmy swiped, typed the passcode, reached the launcher) and then
  stopped again; the dead state showed exactly that stuck status. So an event arrives
  while INT is already low (or the clear command races a new event), no new falling
  edge, driver stuck.
- Fix: level-triggered interrupt (`IRQ_TYPE_LEVEL_LOW`; the driver requests a
  threaded `IRQF_ONESHOT` handler, so it is re-run until the IC releases INT).
  Image `m6c` (DT only, commit follows).
Session fixes made on the way: `/etc/inittab` tty1 getty commented out (backup
`/etc/inittab.orig-a5`; greetd owns tty1), `agreety` installed, `greetd` added to the
default runlevel, greetd's `initial_session` only runs once per boot
(`/run/greetd.run`), Phosh passcode = the `user` password (147147).

## 33. Rootfs rebuilt with Phosh and persistence (2026-10-27)

`./build-pmos.sh` with device package 3-r4 (Phosh session, greetd, phoc scale 2,
elogind/polkit/greetd/usbnet services, `replaces=greetd-agreety-config` for
/etc/greetd/config.toml; extra_packages: doas, i2c-tools, libgpiod, evtest).
First attempt failed with "trying to overwrite etc/greetd/config.toml owned by
greetd-agreety-config" (fixed by `replaces`). The image checks in `build-pmos.sh`
had a bug (`debugfs stat` exits 0 for missing files); fixed, and it then
added the missing polkit runlevel link. Result:
`build/pmos/samsung-a5y17lte-root.img`, 1483735040 B, sha256 `fee7ccdb…4d52`,
e2fsck clean (pmOS_root, 18290 files). Contents verified with debugfs: runlevel
default has a5y17lte-usbnet greetd elogind dbus polkit; tty1 getty commented out in
inittab; resolv.conf 1.1.1.1/9.9.9.9; /usr/bin/a5-phosh-session, /etc/phosh/phoc.ini,
/etc/greetd/config.toml (autologin `user`), phoc, phosh, squeekboard, swrast
Mesa, agreety, evtest, i2c-tools. (The `mkinitfs` apk trigger issue on a
running phone is still open.)

**Rootfs written to SYSTEM (2026-10-29, Jimmy OK'd, TWRP):** `adb exec-in "dd of=by-name/SYSTEM
bs=1M conv=fsync" < samsung-a5y17lte-root.img` (7.5 min). Read-back (`adb exec-out dd
bs=1M count=1415`, hashed on the PC) differed from the image in exactly the last
~880 KB, twice, identically: that tail of the image is zeros (free space), and the
phone kept its old data there (adb's stream does not deliver the trailing zero
run). Fixed by zeroing the last MiB on the phone (`dd if=/dev/zero ... seek=1414
count=1`). Final check: the first 1415 MiB of SYSTEM read back, sha256
`fee7ccdb01ca…4d52` = the image, `cmp` 0 differences. Do not use TWRP's own
sha256sum on >1 GiB ranges as the only check (it disagreed with the PC).
Lesson for any later SYSTEM write: pull it back and compare on the PC.
Next: boot (m6c boot image + this rootfs), grow with `ext4-grow`, check Phosh.

## 34. The mkinitfs apk trigger (2026-10-29)

Cause: `postmarketos-mkinitfs` runs from apk triggers (/lib/firmware, /usr/share/kernel,
...) and `boot-deploy` aborts with "No kernel found in /boot" because pmbootstrap
`--split` leaves the rootfs /boot empty (our kernel is in the BOOT FIT). The abort fails
the whole apk transaction. Dropping the package is impossible (`apk del --simulate`:
required via `postmarketos-initramfs` by postmarketos-base, -ui-console, our device
package, sudo-rs, doas). Fix (tested live on the phone first): an empty
`/boot/vmlinuz`; then `mkinitfs` exits 0 (3.5 s, writes an unused 9 MB
`/boot/initramfs`) and apk transactions complete (`apk fix --reinstall
postmarketos-mkinitfs`, `apk add`/`del` all exit 0). `build-pmos.sh` now adds the
placeholder to new images with debugfs (dry-run on a copy of the current image:
fsck clean). The phone has the placeholder and an initramfs in /boot now; they
could be deleted but would be regenerated.

## 35. Wi-Fi: what the chip is and what mainline has (2026-10-29, investigation only, no code)

**Chip: Qualcomm QCA9377 (Rome-TF family) Wi-Fi/Bluetooth combo, Wi-Fi over SDIO.** Not
Broadcom. Evidence in the vendor tree (`upstream/k7880`):
- `exynos7880-a5y17lte_eur_open_05.dts` (and _00): node `wlan { compatible =
  "qcom,cnss_sdio"; wlan-en-gpio = <&gpd3 6>; wlan-host-wake = <&gpa2 2>;
  vdd-wlan-supply = <&cnss_dcdc_en>; }`, regulator-fixed `cnss_dcdc_en` on gpd3-3
  (startup 4 ms), and `bluetooth { compatible = "qca,qca6174"; BT_EN gpd4-2, BT_WAKE
  gpd5-1, BT_HOST_WAKE gpa1-6; same vdd-wlan supply }`.
- `hybris-a5y17lte_defconfig`: `CONFIG_WLAN_QCA9377_DUAL_BDF=3`, `CONFIG_QCA_CLD_WLAN=m`
  (qcacld-2.0).
- The original SYSTEM backup (`~/a5-backup/SYSTEM-p19.img`, read with debugfs) has
  `/etc/firmware/{qwlan30.bin, qwlan30_ibss.bin, bdwlan30.bin (8124 B),
  bdwlan30_OLD.bin, bdwlan32.bin, otp30.bin, Data.msc, nvm_tlv_tf_1.1.bin,
  rampatch_tlv_tf_1.1.tlv}` and `/vendor/etc/wifi/{indoorchannel.info, wpa_supplicant*.conf}`:
  Qualcomm Rome firmware and BT patch/NVM files.
- SDIO host: `dwmmc1@13550000` (`mshc1`), 4-bit, pins sd1_clk gpr2-0, sd1_cmd gpr2-1,
  sd1_bus1 gpr3-0, sd1_bus4 gpr3-1..3 (FSYS pin controller `pinctrl@13750000`, bank
  gpr*, already in the pin driver as pin-controller 4), sdr104 / use-fine-tuning in the
  vendor DT, `card-detect-type-external`.

**Mainline v7.2 support:**
- `drivers/net/wireless/ath/ath10k/sdio.c`: `ath10k_sdio` with `SDIO_DEVICE_ID_ATHEROS_QCA9377`
  (0x0701) and AR6005 (0x050A); the driver forces `dev_id = QCA9377_1_0_DEVICE_ID` and
  chip_id 0 ("don't know yet how to get chip_id with SDIO"), high-latency mode.
- Firmware in linux-firmware (the PC has it): `ath10k/QCA9377/hw1.0/firmware-sdio-5.bin`
  (390 KB zst), `board.bin` / `board-2.bin`. Samsung's own `bdwlan30.bin` could serve
  as board data if the generic one does not fit this module (unverified).
- Bluetooth (separate, later): `drivers/bluetooth/hci_qca.c` knows `qcom,qca6174-bt`; the
  vendor files are the Rome-TF 1.1 patch (`rampatch_tlv_tf_1.1.tlv`, `nvm_tlv_tf_1.1.bin`).

**Not yet in our DT:** the FSYS pin controller node and its sd1 pin states, `mmc1` (CMU_FSYS
clocks exist: mmc0 already uses the same block), the WLAN_EN gpio (gpd3-6), the DCDC_EN
regulator (gpd3-3), the host-wake interrupt (gpa2-2), maybe a 32 kHz sleep clock
(the vendor `cnss` stack is not mainline; whether the S2MPU05's 32 kHz output must be on is
unknown), `CONFIG_ATH10K`, `CONFIG_ATH10K_SDIO`, `CONFIG_MMC` SDIO support, `CFG80211`,
`MAC80211`, and the firmware in the rootfs (linux-firmware-ath10k).

**Risks:** ath10k SDIO support is little used and "experimental" (no chip_id, high-latency
mode, known low throughput); the QCA9377 hw1.1 (Rome-TF 1.1) revision named by the BT
files may not match the hw1.0 firmware; the board data may need Samsung's file. Safe first
step: DT + kernel config only, boot, read `dmesg`/`/sys/bus/sdio/devices` to see the SDIO
ID and ath10k's complaints; WLAN_EN/DCDC_EN are only GPIO writes.

**m8a: SDIO probe image (built 2026-10-29, not flashed yet).** `FWEMBED=1 MILESTONE=m8a
./build-mainline.sh`: DT adds the FSYS pin controller (`pinctrl@13750000`, SPI 250,
gpr0-gpr4, sd1 pin states as in the Exynos7870 boards using the same pins), `mmc1`
(`samsung,exynos7870-dw-mshc`, BIU gate = CMU_FSYS `CLK_GOUT_FSYS_MMC1_ACLK`, CIU = a fixed
399.75 MHz stand-in because CMU_MIF's FSYS_MMC1 is not supported; if S-Boot left that
clock gated the controller will time out), `cnss_dcdc_en` regulator-fixed (gpd3-3) as vmmc, a
`mmc-pwrseq-simple` that releases WLAN_EN (gpd3-6) 100 ms after power-on, 4-bit,
`cap-sdio-irq`, max 25 MHz. Kernel config: CFG80211, MAC80211, ATH10K, ATH10K_SDIO,
PWRSEQ_SIMPLE, built in (CONFIG_MODULES is off). The Qualcomm firmware
(`firmware-sdio-5.bin`, `board-2.bin`, `board.bin` from the PC's linux-firmware) is built
into the image with `CONFIG_EXTRA_FIRMWARE` only when `FWEMBED=1`, so the probe runs
before the rootfs exists; that image is therefore NOT committed. Reading it: `dmesg | grep
-i -E "mmc1|sdio|ath10k"`, `ls /sys/bus/sdio/devices`, `cat /sys/bus/sdio/devices/*/device`.

**m8a result (Jimmy, 2026-10-29): the QCA9377 is on the SDIO bus and ath10k binds to it.**
Booted fine, Phosh and touch unaffected. dmesg: `mmc1: new high speed SDIO card at address
0001` (25 MHz, 4-bit, CIU about 99.9 MHz after the div-3, so the fixed 399.75 MHz stand-in
works), `/sys/bus/sdio/devices/mmc1:0001:1`: vendor 0x0271, device 0x0701
(`SDIO_ID=0271:0701`, DRIVER=ath10k_sdio) = Atheros QCA9377, the ID ath10k_sdio supports.
Then `ath10k_sdio: unable to enable sdio function: -5`, `could not power on hif bus (-5)`,
`could not probe fw (-5)`. Cause: `cnss_dcdc_en` stayed disabled (gpd3-3 low, 0 users):
`dwmmc_exynos: Failed getting OCR mask: -22` / `could not set regulator OCR (-22)` /
`failed to enable vmmc regulator`, since the fixed regulator had no voltage range. The SDIO
interface answers without the DCDC, the chip core does not. WLAN_EN (gpd3-6) is high
(the pwrseq released it). Also: `cfg80211: failed to load regulatory.db` (rootfs file,
needed later). Fix in `m8b`: `regulator-min/max-microvolt = <3300000>` on `cnss_dcdc_en`.

**m8b result (Jimmy, 2026-10-29): WI-FI WORKS (scan).** Booted fine (Phosh, touch intact).
`cnss_dcdc_en` now enabled by the MMC core. dmesg: `ath10k_sdio mmc1:0001:1: qca9377 hw1.1 sdio
target 0x05020001 chip_id 0x00000000`, `firmware ver WLAN.TF.1.1.1-00061-QCATFSWPZ-1 api 5
features ignore-otp`, `failed to fetch board data for bus=sdio,vendor=0271,device=0701,...
from ath10k/QCA9377/hw1.0/board-2.bin` then `board_file api 1` (the generic board.bin), `htt-ver
3.32 wmi-op 4 htt-op 3 ... hwcrypto 1`. `wlan0` (permanent address 00:03:7f:50:00:01, a
placeholder from the firmware/board data) registered; NetworkManager manages it. `nmcli dev
wifi list` showed 5 APs on 2.4 GHz and 5 GHz: home AP (signal 89, ch 40, 5200 MHz), neighbour AP A
(75, ch 36 / 72, ch 3), neighbour AP B (47), neighbour AP C (22). Stable over 2+ minutes. The extra
card re-enumerations at 5.6 s and 15.8 s are ath10k powering the chip down after probing the
firmware and up again when wlan0 comes up. Not done: connecting to a network (needs
credentials), throughput/stability tests, the real MAC address, board data matched to the
module (generic board.bin in use; Samsung's bdwlan30.bin is in the SYSTEM backup), regulatory.db
(`cfg80211: failed to load regulatory.db`, a rootfs file), the host-wake interrupt and the
32 kHz clock (neither was needed to scan), Bluetooth (UART, hci_qca, `qca,qca6174`).
**Packaging question:** ath10k is built in and CONFIG_MODULES is off, so the firmware
must come from the kernel: `FWEMBED=1` embeds it (works, image not committable because of the
Qualcomm firmware); alternatives are enabling modules with the rootfs firmware package
(`linux-firmware-ath10k`) or an initramfs firmware path.

**Connected (Jimmy, 2026-10-29, through the Phosh settings on m8b):** `wlan0` joined
"home AP" (5200 MHz ch 40, link rate 1170 Mbit/s, signal 87), DHCP 192.168.2.29/24, 3 of 3 pings to
1.1.1.1 through wlan0 in about 10 ms. Two default routes at metric 600 (usb0 from
a5y17lte-usbnet and wlan0): usbnet now uses metric 700 so Wi-Fi is preferred and the USB/PC route
stays as a fallback (package 3-r5).

**Option 2 (modules), Jimmy's decision 2026-10-29:** `CONFIG_MODULES=y`; cfg80211, mac80211, ath10k,
ath10k_sdio (and their crypto helpers) are modules; `FW_LOADER_COMPRESS_ZSTD=y` for Alpine's
`.zst` firmware; the firmware comes from `linux-firmware-ath10k` and the regulatory database
from `wireless-regdb`, both now dependencies of the device package. `build-mainline.sh` also
builds and installs the modules into `build/modules/usr/lib/modules/7.2.0-a5y17lte` (about
2.4 MB) so the same tree can be tested on the phone, and the kernel package
(`linux-postmarketos-exynos7880` 7.2-r2) does `modules_install` (with depmod) instead of
shipping an empty modules.order. Image `m8c` (no embedded firmware, so it can go in git).
Plan: stage the modules, firmware and regdb in the live rootfs, flash m8c, check that udev
loads ath10k_sdio at boot, then rebuild the rootfs with all of it.

**m8c result (Jimmy, 2026-10-29): Wi-Fi works as MODULES.** Flashed m8c (Wi-Fi as modules, no
embedded firmware), booted, Phosh and touch fine. The first boot after the flash had no USB link:
the PC saw a full-speed device that failed enumeration (`device descriptor read/64, error -71`,
`unable to enumerate USB device`); a cable replug and a restart from Phosh fixed it (cause not
found; keep an eye on it). Then, over USB: copied `build/modules/usr/lib/modules/7.2.0-a5y17lte`
into the rootfs, `depmod -a`, `apk add linux-firmware-ath10k wireless-regdb iw` (the mkinitfs trigger
now passes, EVIDENCE 34), module vermagic `7.2.0-a5y17lte SMP preempt aarch64` = uname -r.
`modprobe ath10k_sdio` loaded ath10k_core, ath, mac80211, cfg80211 and friends; the firmware came
from /lib/firmware (zstd), regulatory.db loaded (no more "failed to load regulatory.db"),
wlan0 appeared and NetworkManager rejoined "home AP" on its own. After `reboot`, udev loaded
ath10k_sdio automatically, wlan0 connected by itself (192.168.2.29), 2/2 pings through wlan0
at about 11 ms, Phosh up. The board data is still the generic board.bin (board-2.bin has no
entry for this module). The live a5y17lte-usbnet is updated to metric 700.

## 36. Rootfs with Wi-Fi as modules written to SYSTEM (2026-10-29)

`./build-pmos.sh` (device package 3-r5 + kernel package 7.2-r2 with modules): image
`build/pmos/samsung-a5y17lte-root.img`, 1500512256 B (1431 MiB), sha256 `4a511b94…db38`,
e2fsck clean (18389 files). The build checks again added the polkit runlevel link and the
`/boot/vmlinuz` placeholder. Verified in the image with debugfs: ath10k_sdio.ko, cfg80211.ko,
modules.dep, `firmware-sdio-5.bin.zst`, regulatory.db, iw, a5-phosh-session, usbnet metric 700,
no build/source links in /usr/lib/modules/7.2.0-a5y17lte. Written from TWRP with `adb exec-in dd
bs=1M conv=fsync` (7 min), then the last 2 MiB zeroed on the phone (the image's tail is zeros, which
adb's stream does not deliver; see EVIDENCE 33), then pulled back (1431 MiB) and compared on the PC:
`cmp` 0 differences, sha256 `4a511b94…db38` = the image. Boot image on the phone: m8c.
Next: boot, grow with ext4-grow (1241088 blocks), check Wi-Fi/Phosh/touch, reboot test.

**Booted, grown, reboot-tested (2026-10-29):** the new rootfs came up with Wi-Fi by itself
(ath10k_sdio autoloaded by udev, wlan0 connected to "home AP", 192.168.2.30), the USB route
as fallback at metric 700, then `ext4-grow / 1241088` (4.6G, 3.2G free). After `reboot`: 4.6G
kept, ath10k loaded, wlan0 connected, 2/2 pings through wlan0 about 10 ms, phoc and squeekboard
running; only `sleep-inhibitor` shows failed (known, boot-time ordering). The board-data
message (`failed to fetch board data ... board-2.bin`, then generic board.bin) is expected.

## 37. sleep-inhibitor (2026-10-29, from the paused list)

It showed "failed" after every boot. Cause (error log): `System does not support any sleep
states, quitting.` The pmOS tool exits 1 when `/sys/power/state` does not exist, and our kernel
has `# CONFIG_SUSPEND is not set` (no suspend/hibernate at all), so it can never run; OpenRC's
supervisor respawned it 5 times in about 10 s and gave up. Not an ordering problem: `rc_need=elogind`
changed nothing, and `respawn_max=0` only produced an endless 5-second failure loop (both
reverted). Fix: take it out of the default runlevel (`rc-update del sleep-inhibitor default`) in
the device package post-install/post-upgrade (3-r6) and in `build-pmos.sh`'s image check; live
phone done and reboot-tested: 0 failed services. Bring it back together with suspend support
(`CONFIG_SUSPEND`, which needs the PMIC/wake sources worked out first).

## 38. Home, back and menu keys (2026-10-29)

**Home** (gpio-keys, gpa1-7): arrives in the kernel as `KEY_HOMEPAGE` (172), 8 presses ->
8 down/up pairs (evtest); volume keys fine; back and menu give no events at all.
Phosh does nothing with it: its binary handles `Super_L`/`Super_R` (overview) plus the power and
volume keys; gsd-media-keys only binds `XF86Explorer` (home folder) and `XF86WWW`. Jimmy's
choice: `KEY_LEFTMETA` in the DT (image `m9a`), to be checked on the phone.
**Back/menu**: an Abov A96T316 touch-key MCU (vendor `abov,mc96ft18xx`) at I2C 0x20 on a
bit-banged bus (vendor i2c@20: SDA gpd4-5, SCL gpd4-3), IRQ gpa1-4, firmware
`abov/a96t316_a5y17.fw` (only used for updates), `abov,boot-on-ldo`. Mainline has no driver; the
vendor driver (`abov_touchkey_ft1804.c`) only exists in the Sailfish tree, which the project rules
keep us out of, so Jimmy chose empirical probing (as for the touch IC): `m9a` adds an `i2c-gpio-tkey`
bus, no driver; supply switched on from userspace via the PMIC bus.

**Probing the touch-key MCU (m9a, 2026-10-29).** The bit-banged `i2c-gpio-tkey` bus is i2c-2
(with the touch bus i2c-3). The MCU does not answer at 0x20 until PMIC LDO32 (`vtouch_2.8v`,
register 0x4e, write 0xe8) is on; LDO35 alone (3.3 V) is not enough, LDO34 not needed. With it on,
`i2cdump` of 0x00-0xff gives a stable register map: `00=00 01=0d 02=96 03=96 04=11 05=22 06=33 ...`
(0x01 looks like a firmware version, as in other Abov chips); raw-looking data at 0x0e-0x11 drifts
by itself. Pressing the menu key gives large swings in 0x0a/0x0b (e.g. 0x0152, 0x01f5; 0x0c/0x0d stay
0) while register 0x07 flips through 0x02/0x00/0x01/0x00 and the IRQ line (gpa1-4, normally high)
dips low for short moments, so the first sensor channel is the MENU key and the second (0x0c/0x0d)
is presumably BACK. Register 0x00 (a button status byte in similar chips) never left 0 in any
capture. Mistakes to avoid: a plain 1-byte read (`i2ctransfer r1@0x20`) returns whatever the
register pointer points at, and it left the MCU stuck with IRQ low and the register reads dead
until its supply is cycled; capture windows must not be fixed-length (use a stop file).
Not decoded: how the MCU reports "key down/up" (status register or some command to
enable it), the key-LED control, the IRQ clearing rule. The LDOs were put back to their boot
values (0x28 / 0x3c / 0x3c) afterwards.

**Touch-key protocol decoded from the vendor driver (Jimmy OK'd reading that one file read-only
from a Timeshift copy of the Sailfish tree, 2026-10-29; nothing copied into the repo, nothing
modified).** On the interrupt (gpa1-4, low while an event is pending) read register 0x07
(`ABOV_BTNSTATUS_NEW`): bits 1:0 recent-apps key, bits 3:2 back key, 0b10 = press, 0b01 = release
(menu_press = !(data % 2)); vendor keycodes KEY_RECENT (a Samsung code, not in mainline) and
KEY_BACK. Register 0x00: write 0x10/0x20 = key backlight on/off; 0x08/0x09 = LED dimming of the
recent and back keys (1-0x1f); 0x0a diff data, 0x0e raw data, 0x01 firmware version; power-up
delay 45 ms, reset 150 ms. This matches the 1/2/4/8 values seen with i2cdump. Home key
check: `KEY_LEFTMETA` makes Phosh toggle its overview (Jimmy, 2026-10-29).

**m9b (built, not flashed):** two new kernel patches, `0008` (binding `abov,a96t316` and the
`abov` vendor prefix) and `0009` (driver `drivers/input/keyboard/abov-a96t316.c`: SMBUS
byte reads, level-low threaded IRQ, `vdd` regulator, 150 ms power-on delay, a firmware-version
read as a presence check, input device with `linux,keycodes` defaulting to KEY_APPSELECT
(mainline's "recent apps"; KEY_RECENT does not exist) and KEY_BACK, and an LED class device
`a96t316::kbd_backlight`); checkpatch clean except the "Abov" spelling hits and the MAINTAINERS note
(no Signed-off-by, per the AI rules). DT: the S2MPU05 PMIC (`samsung,s2mpu05-pmic`, 0x66 on the
bit-banged i2c-gpio-pmic bus, IRQ gpa0-2 level low) with only `ldo32` ("vtouch_2.8v",
2.8 V) described, the touch-key controller at 0x20 on i2c-gpio-tkey (IRQ gpa1-4 level low,
vdd-supply = ldo32), and `regulator_ignore_unused` on the command line so the regulator
core does not switch off the rails S-Boot left on. Config: MFD_SEC_I2C, REGULATOR_S2MPS11,
LEDS_CLASS, KEYBOARD_ABOV_A96T316 built in. Not run: dt_binding_check (dtschema is not installed
here). Kernel package 7.2-r3 lists the two new patches.

**m9b result (Jimmy, 2026-10-29): the PMIC and the touch-key driver work.** Booted first try,
Phosh/touch/Wi-Fi unaffected. dmesg: `Not disabling unused regulators`
(regulator_ignore_unused), `a96t316 2-0020: firmware version 0x0d`, input "A96T316 touch keys",
LED `a96t316::kbd_backlight`; sysfs: `vtouch_2.8v` enabled (1 user, PMIC ldo32), `tsp_avdd`, `cnss_dcdc_en`
enabled. evtest on the new device: menu key -> KEY_APPSELECT (580), back -> KEY_BACK (158), clean
down/up pairs 70-300 ms apart (9 presses each, no duplicates). Pending: whether the key
backlight lights (brightness 1 written), what Phosh does with APPSELECT/BACK (nothing is bound
by default), the LED default state/trigger.

**Key backlight (2026-10-29, live tests on m9b, Jimmy watching the buttons).** Writing the LED-on
command (reg 0x00 = 0x10) alone lights nothing. The backlight needs **PMIC LDO35**
(`vtouch_3.3v`, 3.3 V; the vendor `KEY_LED_3P3`) switched on (reg 0x51 = 0xfc), plus non-zero
dimming levels in registers 0x08/0x09 (they read 0 after boot; the vendor DT uses 0x05, range
1..0x1f); with LDO35 off the lights go out even though the LED command and dimming are still set.
Jimmy's wish: the three buttons (Home, recents, back) light only when pressed and stay lit about
1 s. `m9c`: driver patch 0009 reworked: `led-supply` (enabled only while lit), LED brightness
0..31 = dimming level written to both registers, 0 = LED-off command and supply off; binding
0008 gains `led-supply`; DT: `ldo35` ("vtouch_3.3v") in the PMIC node, `led-supply = <&ldo35>`,
back key = KEY_ESC (Jimmy's choice), recents stays KEY_APPSELECT. Userspace: `a5y17lte-keyled`
(python3, /usr/bin; OpenRC service `a5y17lte-keyled`, settings in /etc/conf.d/a5y17lte-keyled:
brightness 16, timeout 1.0 s) watches the touch-key device and the Home key on gpio-keys
(KEY_LEFTMETA) and lights the LED on a press with a 1 s re-armed timer. Device package 3-r7
(depends python3) and build-pmos.sh's runlevel check know the service.

**m9c result (Jimmy, 2026-10-29): the button backlight behaves as asked.** Booted fine; with
`a5y17lte-keyled` installed on the live rootfs (copied from the device package, enabled in
the default runlevel), pressing Home, recents or back lights the buttons and they go dark after about
1 s (brightness 16 of 31). At rest `vtouch_3.3v` (ldo35) is disabled with 0 users, so the key LEDs draw
nothing. After `reboot`: 0 failed services, the service starts by itself, wlan0 connected, Phosh up.
The rootfs image on the PC does not have the service/touch-key setup yet (device package 3-r7 and the
kernel package 7.2-r3 contain it): the next `build-pmos.sh` + SYSTEM write picks it up.
Not checked: what Esc (back) does in Phosh.

## 39. Rootfs rebuilt with the key service (2026-10-29)

`./build-pmos.sh` (device package 3-r7, kernel package 7.2-r3 with patches 0008/0009):
`build/pmos/samsung-a5y17lte-root.img`, 1500512256 B (1431 MiB), sha256 `fd3c63ce…5fe8`, e2fsck
clean (18392 files). Verified with debugfs: `/usr/bin/a5y17lte-keyled`, `/etc/init.d/a5y17lte-keyled`
and `/etc/conf.d/a5y17lte-keyled` (brightness 16, 1.0 s), python3, Phosh session files, ath10k modules,
firmware, regulatory.db, the `/boot/vmlinuz` placeholder; runlevel default has a5y17lte-keyled, usbnet,
greetd, elogind, polkit, dbus, NetworkManager, chronyd (no sleep-inhibitor, no tty1 getty). The last
2 MiB of the image are zeros (zero them on the phone after the adb write, EVIDENCE 33/36).
Not yet written to SYSTEM.

**Written to SYSTEM (2026-10-29/30, Jimmy OK'd, TWRP):** `adb exec-in dd bs=1M conv=fsync` (8 min; the
first try failed at once because adb had not yet enumerated TWRP, nothing was written), last 2 MiB
zeroed on the phone, pulled back 1431 MiB and compared on the PC: `cmp` 0 differences, sha256
`fd3c63ce…5fe8` = the image. Next: boot, grow with ext4-grow, re-enter the Wi-Fi password, check the
key service and a reboot.

**Booted, grown, reboot-tested (2026-10-30):** the rebuilt rootfs (fd3c63ce…5fe8) came up with the key
service started by itself (enabled in the image), 0 failed services, ath10k loaded, wlan0 connected
to the home AP, then `ext4-grow / 1241088` (4.6G, 3.2G free). After `reboot`: 4.6G kept, 0 failed
services, a5y17lte-keyled started, wlan0 connected (192.168.2.31) with the USB route as fallback at
metric 700, 2/2 pings through wlan0 about 10 ms, phoc running, key LED dark at rest.

## 40. Display survey (2026-10-30, read-only; nothing flashed or changed)

**Panel** (vendor `exynos7880-a5y17lte_common.dtsi`, `s6e3fa3`): Samsung S6E3FA3 AMOLED,
1080x1920, MIPI **command mode**, 4 lanes, 65x115 mm, 60 Hz, porches h 2/2/2 v 15/3/1, DSI HS clock
997 Mbit/s (PMS 3/230/1 from the 26 MHz crystal), escape clock 16 MHz; DSIM0 only (DSIM1 unused);
reset gpd3-4; power via regulators `LCD_3P0` and `LCD_1P8` (PMIC LDOs). Brightness of an AMOLED is a
DCS command to the panel: there is no backlight chip or PWM, which is why Phosh logs "No backlight".

**Blocks** (vendor `exynos7880.dtsi`; same addresses as mainline's Exynos7870 DT): DSIM
`0x14800000` (SPI 207), DECON_F `0x14830000` (SPI 201-206, 360), four VPP/IDMA blocks idma_g0/g1/g2/vg0 at
`0x14821000/22000/23000/24000`, sysmmu `0x14860000` (SPI 193), display pin controller `0x148c0000`
(SPI 68), CMU_DISPAUD `0x148d0000`, MIPI PHY control `0x148f100c`, power domain `pd_disp`.

**Mainline fit, by block:**
- **DSIM: reusable.** `samsung-dsim` has Exynos7870 data (`exynos7870_reg_ofs`); the live DSIM
  registers read from the phone fit that map exactly: MDRESOL (`0x20`) = `0x07800438`
  (1920x1080), CONFIG (`0x30`) = `0xa480707f`, PLLCTRL (`0x94`) = `0x00806731`, PHYTIMING (`0xb4`..)
  = `0x082b0d09 00090f0c`. A 7880 compatible and binding patch would be enough.
- **DECON: NOT supported by mainline.** The live DECON registers (`0x14830000`): `0x00` = `0x113`,
  `0x04` = 1, `0x30` = `0x20000000`, `0x40` = `0x11101101`, `0x70` = `0x10` (the HW trigger we set in
  `a5-diag panel`), `0xa0` = `0x07800438` (1920x1080), `0xa4` = `0x001fa400` (pixel count),
  `0xc0..0xd8` small per-window values, `0xf0` = `0xf31000ff`; everything from `0x600` up is zero.
  `exynos7_drm_decon.c` (also used for the Exynos7870) expects VIDCON0/VIDTCON at `0x00/0x610/0x704/
  0x710` and `exynos5433_drm_decon.c` has SHADOWCON at `0xa0` and TRIGCON at `0x2040`; neither
  matches. It is the vendor "exynos8-decon" family (ip_ver 2), so a **new DRM driver** is needed.
- **Panel: derivable.** `panel-samsung-s6e3fa7.c` is a close sibling (1080x1920 AMOLED, DCS
  brightness). The S6E3FA3 init and brightness sequences are in the vendor panel driver, which lives in the
  Sailfish tree.
- **Clocks / power:** CMU_DISPAUD exists for the 7870 in mainline (`exynos7870-cmu-dispaud`); whether
  the 7880 block is register-compatible (offsets from S5E7880-cmusfr.h) is still to be checked.
  S-Boot leaves the display powered and clocked (the panel works), so fixed-clock/ignore-unused
  stand-ins are possible as for the SD card and USB.

**Why backlight control is not a separate job:** it is a panel command over DSI. A DSI host driver
(samsung-dsim) can only run behind a DRM encoder/CRTC chain, and re-initialising the DSIM
would disrupt the working S-Boot link. So brightness arrives with the display driver, or via a
userspace register hack with an unknown command set.

**Open questions for the next step:** DECON register meanings beyond the above (needs the vendor
register driver or careful probing); how S-Boot's framebuffer reaches the DECON (which IDMA, IOMMU
on or off); the S6E3FA3 brightness/init commands; the PMIC LDO numbers behind LCD_3P0/LCD_1P8 (the PMIC
driver is live now).

**AOD (Jimmy, 2026-10-30): the phone has an always-on display for the clock.** Relevant to the panel
and DECON work: (1) the S6E3FA3 can show the clock by itself in a low-power mode, so the panel driver
will have more than on/off: a doze/LPM state with its own DCS commands and its own (low)
brightness levels, to be taken from the vendor panel driver; (2) the command-mode panel keeps its
image without the DECON refreshing it (PSR, the DECON hardware-trigger mode `a5-diag panel` sets), which
fits AOD; (3) the touch IC advertises it in the vendor DT (`zinitix,aod`, `zinitix,spay`: wake gestures
while the screen shows only the AOD clock), so our Zinitix setup may later want its wake/idle
modes, although the mainline driver has none; (4) mainline has no AOD support at all, so
this is a feature for after the basic display driver works. Not in the vendor DT otherwise (grep).

**Vendor sources read read-only (Jimmy OK'd, 2026-10-30; from the Timeshift copy of the Sailfish tree,
`kernel/samsung/universal7880/drivers/video/fbdev/exynos/decon_7880/`; nothing copied into the repo):**
`decon_reg_7880.c` + `regs-decon.h` (DECON register driver) and the panel files
`panels/s6e3fa3_a5y17_param.h`, `panels/s6e3fa3_a7y17_lcd_ctrl.c` (only the A7 control file exists; A5 has the
param and dynamic-AID headers).

**DECON_F register map (offsets from 0x14830000):** GLOBAL_CONTROL 0x00 (bit28 SRESET, bit8 1 = I80/command
mode, bit6 URGENT, bit5 IDLE, bit4 RUN, bit1 DECON_EN, bit0 DECON_EN_F), INTERRUPT_ENABLE 0x40 / PENDING 0x48
(bit28 DPU0, bit24 VSTATUS, bit12 FRAME_DONE, bit8 FIFO_LEVEL, bit0 INT_EN), SHADOW_REG_UPDATE_REQ 0x60
(bit31 global, bit28 DPU, bit(n) window n), HW_SW_TRIG_CONTROL 0x70 (bit12 AUTO_MASK_TRIG, bit8 SW_TRIG,
bit5 HW_TRIG_MASK, bit4 HW_TRIG_EN), DISPIF0_DISPIF1_CONTROL 0x80 (bit4 FREE_RUN, [13:12] underrun scheme,
[10:8] RGB order), DISPIF0 timing 0x90..0x9c, DISPIF0 size 0xa0 (height<<16|width) and 0xa4 (pixel count),
CLOCK_CONTROL_0 0xf0 (mask 0xF31000FF), VCLK divider 0xf4, blender BG size 0x110/0x114, per-window block
WIN_CONTROL(n) = 0x130 + 0x20*n (EN bit0, MAPCOLOR bit1, CHMAP [14:12], alphas), +0x4 START_POSITION,
+0x8 END_POSITION, +0xc COLORMAP, +0x10 START_TIME, +0x14 PIXEL_COUNT, DATA_PATH_CONTROL 0x230, splitter
0x240.., FRAME_FIFO 0x24c.., FRAME_ID 0x2a0, shadow copy at +0x7000. Window channel map: IDMA_G1 = 0,
IDMA_G2 = 1, IDMA_G0 = 2, IDMA_VG0 = 3. The vendor `decon_reg_init_probe()` is the bootloader hand-off path
(keeps what S-Boot started, only re-writes the registers); command mode uses HW trigger, "disable" =
mask bit set, "enable" = unmask.

**Live state decoded against that map (phone, S-Boot's setup):** command mode, running; HW trigger enabled and
unmasked (0x70 = 0x10); interrupts enabled (0x40 = 0x11101101); window 0 enabled, CHMAP 0 = IDMA_G1,
window 1920x1080 (end 0x077f0437), pixel count 0x1fa400; windows 1-3 idle; data path 1 (no compression,
splitter bypass); IDMA_G1 at 0x14822000: size 0x07800438 and **frame buffer address 0x67000000 at +0x74**;
IDMA_G0, G2, VG0 idle. Pipeline: 0x67000000 -> IDMA_G1 -> window 0 -> DISPIF0 -> DSIM0 -> panel.

**S6E3FA3 panel (vendor control driver):** power on = sleep out (0x11), 20 ms, test keys (F0, FC) on, then
common settings (OSC/FFC, PCD, ERR_FG, AVC, partial mode and area), brightness, test keys off, TE on, 80 ms;
display on (0x29), 10 ms, normal mode on (0x13); power off = display off, 10 ms, sleep in (0x10), 150 ms.
**Brightness is NOT a simple DCS 0x51:** it is Samsung "dynamic AID": per-level gamma (computed from the
panel's own MTP calibration read over DSI, 0xC8-style, plus HBM tables), AID/aperture, TSET (temperature),
ELVSS, ACL/OPR, all written between test keys and followed by a gamma update (F7). **AOD** = ALPM/HLPM
modes (alpm doze: ALPM/HLPM select 0.2 nit or 60 nit, source-load-enable, gamma update). DSI helpers
used: DCS short write (1/2 bytes), DCS long write, DCS read.

**Sizing for a mainline display driver (rough):** (1) a DECON "take-over" DRM driver: CRTC and one plane
(window 0 / IDMA_G1: update the base at IDMA +0x74, shadow update request, HW-TE trigger handling, vblank from the
frame-done interrupt), about 600-900 lines; (2) 7880 glue for samsung-dsim; (3) an S6E3FA3 panel driver with
the init sequence, power (LCD regulators + reset gpd3-4) and a dynamic-AID brightness implementation (or fixed
tables), about 500 lines plus tables; (4) DT, clock stand-ins, PMIC LDOs for LCD_3P0/LCD_1P8. A sensible order:
first the DECON driver alone (same behaviour as simpledrm, but with the right physical size 65x115 mm,
vblank, page flipping), later DSIM + panel for brightness, power and AOD.

**Backlog (Jimmy, 2026-10-30): double-tap-to-wake with the screen off.** Needs: the touch IC's low-power
"wake" mode (the vendor DT's `zinitix,aod`/`zinitix,spay` flags; the mainline Zinitix driver has none), a
way to keep the IC scanning while suspended or blanked, and a wake path (the IC interrupt on gpa0-5 is already a
wake-capable EINT bank) plus display power-on; depends on the panel/DECON work and on suspend.

## 41. Phosh polish: dark mode and the black home screen (2026-10-30, Jimmy's reports)

**Causes found on the phone.** (1) The session ran with `XDG_CURRENT_DESKTOP=GNOME`. Phosh's defaults
(`00_mobi.Phosh.gschema.override`: `color-scheme='prefer-dark'`, the wallpaper, on-screen keyboard,
idle delay) are overrides for the `Phosh` desktop, so none applied: `gsettings` said
`color-scheme 'default'` and the background was the generic `adwaita-l.jxl`. (2) The wallpaper files
(`/usr/share/backgrounds/gnome/*`) were never installed (and `.jxl` also needs the glycin loader, not
packaged here): the background was missing, hence black. (3) No XDG desktop portal was installed, so
apps could not read `org.freedesktop.appearance`. (4) No regular apps are installed: the app grid only
holds Settings panels and system helpers (no terminal, browser, editor, files, ...).
**Fix (live, then packaged in device pkg 3-r8):** `a5-phosh-session` exports
`XDG_CURRENT_DESKTOP=Phosh:GNOME`; `99_a5y17lte.gschema.override` points the background and lock screen at
`/usr/share/phosh/backgrounds/byzantium-abstract-720x1440.jpg` (phosh-wallpapers); installed
`xdg-desktop-portal`, `xdg-desktop-portal-phosh`, `phosh-wallpapers` (the package depends on them now).
After a session restart: color-scheme `prefer-dark`, background set, the portal answers
`org.freedesktop.appearance color-scheme = 1` (dark). The SSH-side `gsettings` needs
`XDG_CURRENT_DESKTOP=Phosh:GNOME` in its environment to see the overrides. Open: which apps to install.
Display driver (same day): `m10a` builds (exynos7880-decon linked in) but is not flashed; see below.

## 42. Haptics and lock-screen auto-unlock (2026-10-30, Jimmy's reports)

**Haptic feedback.** feedbackd (+ `feedbackd-device-themes`, default theme) is installed and running, but the
kernel has no force-feedback device (`capabilities/ff` = 0 on all three input devices). The vendor DT
(`eur_open_05.dts`): `sec_vib { sec_vib,ldo_type = <1>; sec_vib,ldo_en = <&gpd2 3 1>; max_timeout 10000 }`, a plain
on/off motor behind a GPIO (on revision 00 the same pin is the touch supply, `vtouch_3.3v`; our phone has
the rev>=05 wiring). Mainline has `gpio-vibra` (`compatible = "gpio-vibrator"`, `enable-gpios`, optional
`vcc-supply`; a force-feedback device through `INPUT_FF_MEMLESS`), which feedbackd can drive. Image `m9d`:
DT node `vibrator` (enable gpd2-3) and `CONFIG_INPUT_MISC=y` + `CONFIG_INPUT_GPIO_VIBRA=y` (the first build
silently lacked the driver: INPUT_MISC was off). The display node is now disabled by default
(`DECON=1 ./build-mainline.sh` enables the DECON hand-off driver, which stays untested). Limits: an
on/off motor has no strength control, so feedbackd's strength/duration profiles become plain pulses.
**Auto-unlock on the lock screen.** The Phosh 0.58 lock screen has an entry and an "Unlock" button
(`btn_submit`, enabled once something is typed); the only gsettings keys are `shuffle-keypad` and
`require-unlock`. There is no auto-submit option. Submitting on every digit would be wrong (each wrong
attempt counts as a failed PAM login), so the safe design is a Phosh patch that submits automatically once
the entry reaches a configured PIN length (a new gsetting, 0 = off), 6 for the current passcode. That
needs a patched `phosh` package (the aport builds with meson; the C change is in `src/lockscreen.c`,
`input_changed_cb`).

## 43. Apps (2026-10-30, Jimmy's list)

Installed on the running phone (101 packages, +190 MB, 1.4G of 4.6G used): gnome-console (terminal),
gnome-text-editor, gnome-calculator, gnome-clocks, gnome-contacts, gnome-calendar, loupe (images), papers
(documents), nautilus (files), gnome-maps and epiphany (GNOME Web; chosen over firefox-esr because it is the
Phosh-native adaptive browser and much lighter under software rendering). They are in `build-pmos.sh`'s
`extra_packages` for fresh rootfs builds. The mkinitfs `boot-deploy` step now also complains that
`exynos/exynos7880-a5y17lte.dtb` is missing from `/boot/dtbs` (not fatal, apk still finishes OK); an
empty placeholder fixes it, added on the phone and in `build-pmos.sh`.

## 44. Is USB-C DisplayPort Alt Mode wired? (2026-10-30, Jimmy's check-first request)

**No.** From the vendor DT (`exynos7880.dtsi`, `..._common.dtsi`, `..._eur_open_05.dts`): (1) no DisplayPort, HDMI or MHL
controller or PHY node anywhere (the only trace is a generic comment on the DECON `out_type` property, "0: DSI, 1: eDP,
2: HDMI", of which only DSI is used); (2) no USB-C PD/CC controller (no ccic/pdic/typec/S2MM001 nodes): the
port is handled by the S2MU004 MUIC (already used for the USB D+/D- switch, EVIDENCE 18) which has no alt-mode
mux; (3) the USB controller is limited to `maximum-speed = "high-speed"` (USB 2.0; the SuperSpeed PHY of the
generic DWC3 binding is not used), so there are no SuperSpeed lanes to repurpose for DisplayPort; (4) the DECON has
one DSI output (dsim0) and no external-display path in the live setup (`dsi_mode = <1>`, windows 1-3 idle). The
Galaxy A5 (2017) is a USB 2.0 Type-C phone without video out or DeX. What is possible: USB host/OTG for a
keyboard, mouse or storage (`dr_mode = "otg"`, VBUS from LDO3), and wireless display over the QCA9377.

**Haptics bring-up result (m9d, Jimmy, 2026-10-30): the motor does not buzz.** `gpio-vibrator` probes and creates
`input1 "gpio-vibrator"` with FF_RUMBLE (EV_FF set); a rumble effect written to it (python EVIOCSFF, 0.5-1.5 s)
plays without errors, gpd2-3 goes high for exactly the effect length (debugfs `enable out hi`, hardware registers
CON pin3 = 1 output, DAT bit3 = 1, 0 afterwards), but Jimmy feels nothing. Tests that did NOT make it buzz: the same
with PMIC LDO35 ("VDD_MOTOR_3P3" in the revision-00 DT, `vtouch_3.3v` elsewhere) on; LDO34 alone; LDO34 + LDO35
together. PMIC LDO state map read (enable bits [7:6]): fully off are LDO2, 7, 10, 14, 15, 28, 34, 35; most others
on. All revisions >= 01 of the vendor DT use the same node (`sec_vib`, `ldo_type = 1`, `ldo_en = <&gpd2 3 1>`);
revision 00 uses `ldo_type = 0` with regulator `VDD_MOTOR_3P3` (= LDO35). In TWRP (Samsung's vendor kernel) the
vendor driver's own interface, `echo 1500 > /sys/class/timed_output/vibrator/enable`, counts down and logs
`[VIB] sec_vib_enable/sec_vib_work` but the motor does not buzz there either; the vendor kernel's gpio
list shows no claim on gpd2-3 (only gpd2-0 `mcu_boot0`), and `vtouch_2.8v` and `vtouch_3.3v` are enabled by
other users. So either the TWRP kernel's DT does not drive the motor on this unit, the vendor driver switches
something other than gpd2-3, or the motor/its circuit is dead. Not settled; needs the vendor `sec_vib` driver
source (one more vendor file) or a check that the phone vibrates in another OS (Android, Sailfish).

## 46. Lock screen auto-unlock: patched Phosh (2026-10-30, Jimmy's request: default length 6)

The phone's Phosh is Alpine's `phosh-0.58.0-r0` from edge/community (not pmOS's systemd fork). Source
`phosh-0.58.0.tar.xz` from sources.phosh.mobi, SHA-512 `df60a8e1…e95d` = the checksum in Alpine's APKBUILD
(checked). Change: `src/lockscreen.c` `input_changed_cb` reads a new setting and calls the same code as the
Unlock button (`submit_cb`) when the entry length equals it; new key `sm.puri.phosh.lockscreen autosubmit-length`
(uint, 0 = off, range 0..64) in `data/mobi.phosh.shell.gschema.xml`. Patch `pmos/phosh/0001-lockscreen-add-autosubmit-length.patch`;
package `pmos/phosh/APKBUILD` = Alpine's recipe with pkgrel 1 (so apk prefers it), the patch added, `options="!check"`
(the tests need xvfb), maintainer Jimmy. It is built with `pmbootstrap build phosh` from `upstream/pmaports/temp/phosh`
(copied from pmos/phosh). Default stays 0 in the schema; the device package's gschema override sets
`autosubmit-length=6` (the passcode is 6 digits). Each automatic try counts as one failed login if the entered passcode is
wrong, so the value must be the passcode length (a longer passcode would be tried at its first 6 characters).

**Result (Jimmy, 2026-10-30): the lock screen unlocks by itself after the sixth digit.** Build story: the recipe
needs Alpine's companion file `phosh.trigger`; plain `pmbootstrap build` builds for the host (x86_64), so
`--arch aarch64`; emulated native builds fail (`cc: cannot execute 'cc1'`), the cross mode `pmb:cross-native`
did not give meson a cross file, `pmb:cross-native2` did; then the GObject-introspection step for `libphosh`
had to run target binaries, so the bindings library is not built (`-Dbindings-lib=false -Dintrospection=false
-Dvapi=false`, subpackages libphosh/libphosh-dev removed; neither was installed on the phone). The patch applied
cleanly. Built `phosh-0.58.0-r1` (+ schemas, portalsconf, lang, dev, doc, dbg, systemd); the binary and the compiled
schema both contain `autosubmit-length`. Installed on the phone with `apk add --allow-untrusted`
(phosh, phosh-schemas, phosh-portalsconf, phosh-lang), the device package's schema override
(`autosubmit-length=6`) added and compiled, session restarted: `gsettings` reads `uint32 6`. `build-pmos.sh`
now copies pmos/phosh to pmaports/temp and builds it (`pmb build --arch aarch64 phosh`) before the image.
Not yet tried: a wrong six-digit code (expected: refused once, entry cleared).

**Display driver saved as kernel patches (2026-10-30).** `0010` (binding `samsung,exynos7880-decon`) and `0011`
(`drivers/gpu/drm/tiny/exynos7880-decon.c` + Kconfig `DRM_EXYNOS7880_DECON` + Makefile) in `mainline/patches`,
made from commits on the `a5y17lte` branch of `upstream/linux`, `checkpatch --strict` clean (apart from the MAINTAINERS
note and spelling false positives), `Assisted-by: Claude:claude-sonnet-5-5`, no Signed-off-by. Kernel package 7.2-r4 lists
them. The driver is still untested on the phone (image `m10a`, `DECON=1 ./build-mainline.sh`; the node is disabled by
default). The DT node stays in `mainline/dts` (`&decon`, status disabled).

## 47. Display driver test, first step (2026-10-30)

Wrong lock-screen code stays locked, the correct one unlocks by itself (Jimmy, confirmed). Display test image
`m10b` = `DECON=1 MILESTONE=m10b ./build-mainline.sh` (DT node `&decon` enabled; driver built in; all the other
current features). To read after the boot: `dmesg` ("adopted the bootloader pipeline"), `/dev/dri/card0` driver name
`exynos7880-decon`, connector name (`DSI-1`, physical size 65x115 mm), Phosh/phoc starting, touch, no hang. `phoc.ini`
now sets scale 2 for both connector names (`Unknown-1` = simpledrm, `DSI-1` = the new driver); device package 3-r10.
Recovery if the display stays dark: Volume Down + Power, TWRP (Volume Up + Home + Power), flash `m9d`.
Note: the PC lost the USB link to the phone during this work (phone's usb0 NO-CARRIER, no adb, no `enx` on the PC)
while Wi-Fi kept working (192.168.2.31); TWRP and flashing need the USB cable, so check it first.

**m10b result (Jimmy, 2026-10-30): the phone boots normally, but the new driver did not take over.** Console text,
Phosh lock screen, touch and UI size all as before, on `simpledrm` (`card0`, DRIVER=simple-framebuffer, connector
`Unknown-1`, 1080x1920). dmesg: `exynos7880-decon 14830000.display-controller: error -16: failed to acquire the
framebuffer`. So the driver passed every hardware check (DECON running in command mode, 1080x1920, window 0 fed by IDMA_G1,
framebuffer address read) and failed at `devm_aperture_acquire_for_platform_device()`: that call claims free
memory but does not evict the owner (simpledrm already held 0x67000000), hence -EBUSY. The safe fallback worked: the
screen never went away. Fix (patch 0011 amended): call `aperture_remove_conflicting_devices()` instead,
as late as possible, right before `drm_dev_register()`, so an earlier failure still leaves simpledrm running. Image
`m10c`. Note: this also gave the first test of the "probe on a running pipeline" checks on the real hardware.

**m10c result (Jimmy, 2026-10-30): the driver took over but the display froze.** The screen stays on the
last simpledrm console line ("simpledrm … frame buffer device"); the phone itself runs fine (SSH over Wi-Fi). dmesg:
`[drm] Initialized exynos7880-decon 1.0.0 … on minor 1`, `*ERROR* fbdev: Failed to setup emulation (ret=-12)`,
`adopted the bootloader pipeline: 1080x1920, framebuffer at 0x67000000`; sysfs: `card1` (driver exynos7880-decon),
`card1-DSI-1 connected 1080x1920`, `enabled=disabled`; 16.8 s after boot phoc triggers a WARNING in
`__drm_atomic_helper_set_config` (via drm_client_modeset_commit, drm_release). Cause: ENOMEM, an 8.3 MB framebuffer
must be one physically contiguous DMA block, and without CMA the largest block is 4 MB (MAX_PAGE_ORDER 10), so neither
fbdev emulation nor phoc's dumb buffers could be allocated, and nothing new was ever scanned out (the panel keeps
showing the last simpledrm frame, DECON/IDMA untouched). Fix: `CONFIG_CMA=y`, `CONFIG_DMA_CMA=y`,
`CONFIG_CMA_SIZE_MBYTES=64` (default area). Image `m10d`. Hardware facts confirmed: the pipeline adoption
(checks, aperture eviction, DRM registration, connector with the DT mode) works on the real phone.

**m10d result (Jimmy, 2026-10-30; the phone itself was fine, SSH over USB worked): display still frozen, Wi-Fi gone;
recovered by flashing `m9d` again.** With CMA (64 MiB at 0xfb800000, CmaFree 56860 kB) the driver now sets up
fbdev emulation (`fb0: exynos7880-deco frame buffer device`), `card1`/`card1-DSI-1` connected 1080x1920 (enabled=disabled),
phoc and phosh run, but the panel keeps showing the last simpledrm frame: nothing the new driver draws
reaches the screen. Open question for the next session: the plane update only writes the IDMA_G1 base
address (+0x74), as in the manual test; what is different when the driver does it (the buffer address is in CMA, 0xfb...: does the
IDMA reach that range, is the SMMU/AXI window limited to a range around 0x4... to 0x6..., is the buffer written at
all, does the commit even run `update` as the crtc is `enabled=disabled`)? Check with `modetest`/a manual
EVIOC-style test: write a CMA buffer address to IDMA +0x74 by hand. Also found: **CONFIG_CMA changes
`struct device`, so every module built without it misbehaves** (ath10k_sdio "unable to enable sdio function: -62";
no version-check error: CONFIG_MODVERSIONS is off). Rule: the boot image's config and the rootfs modules must come from the same
config; after a config change that touches core structures, install fresh modules (`build/modules`, built by
build-mainline.sh) or rebuild the rootfs. Consider enabling CONFIG_MODVERSIONS to make such mismatches fail loudly.

## 48. Display driver: the page flip works (2026-10-30, Jimmy watching the screen)

**Result: m10f takes over the panel from simpledrm; the Phosh lock screen shows and reacts to touch (Jimmy: "works but
a bit laggy").** Image `out/a5y17lte-mainline-m10f-boot.img`, sha256 `365518e8…89087f`, 15362064 B; patch 0011
amended. Two separate causes had to be found; the m10c/m10d "frozen panel" came from both.

1. **Reach (m10e, Jimmy's flip tests):** pointing IDMA_G1 at low RAM (0x50000000) changed the picture, the upper bank
   (0x80000000, 0xc0000000, 0xfb800000) did not show. The default CMA had landed at 0xfb800000. Fix: a DT
   `reserved-memory` node `linux,cma` (shared-dma-pool, reusable, linux,cma-default) at 0x5c000000, 64 MiB (free low
   RAM is 0x52a00000-0x66ffffff). m10e: CMA at 0x5c000000, driver buffers at 0x5c100000/0x5c900000/0x5d100000, but
   the panel was still frozen.
2. **Latching (this was the real bug):** writing IDMA_G1 +0x74 alone never changed the picture on any boot
   (m9d, m10e, driver unbound, with a DECON SHADOW_REG_UPDATE_REQ at +0x60 or a HW-trigger mask/unmask pulse).
   The vendor VPP code (decon_7880/vpp, read-only, Jimmy allowed it: `vpp_reg_set_in_buf_addr`) writes the base
   address (VG_BASE_ADDR_Y(0) = +0x74) and then **VG_PINGPONG_UPDATE (+0x1c) bit 0 = 1**; the hardware clears it
   when the address is latched (cleared within 2-8 ms here). With that write a manual flip to 0x673F4800 gave
   half green/half black, to 0x67800000 a solid green picture, 0x67700000 mostly green (green buffer filled by
   hand at 0x67800000; Jimmy's description). Painting the buffer that is already scanned (0x67000000, red) always
   worked, which is why the display looked "half alive" and the earlier flips were misread.
   Driver: `pipe_update` waits (up to 20 ms, `readl_poll_timeout_atomic`) for the bit to clear, writes the address,
   writes BIT(0) to +0x1c. At boot dmesg shows one `previous buffer address was not latched` from the first two
   back-to-back fbdev commits (the bit takes about a frame to clear); harmless so far, to look at.
- Checked and not the cause: DECON/IDMA/DSIM register snapshots of m9d and m10e differ only in counters and the IDMA
  address; FRAME_ID (+0x2a0) counts 60 per second; the DRM atomic commits were all accepted; simple-framebuffer has
  no clocks or power domains to release at eviction.
- Pitfalls: (a) `/dev/mem` maps RAM that Linux manages (the CMA buffers) cacheable, so writes there may sit in the
  CPU cache and not reach what the DMA reads: for scanout tests use reserved no-map memory (0x67000000+) or the driver's own
  buffers through DRM. (b) Stopping phoc makes the kernel switch the scanout back to the fbcon buffer (IDMA changed
  from 0x5c900000 to 0x5c100000), so a "paint the current address" test must re-read the register first.
  (c) `/dev/fb0` does not exist (no CONFIG_FB_DEVICE), the fbdev emulation has no device node.
- Module/boot-image pairing again: m10 images have CONFIG_CMA, so SYSTEM now has the CMA module set in
  `/usr/lib/modules/7.2.0-a5y17lte` (copies kept as `.cma`, `.m9d`, `.bak-m9d`; swap them with `cp -a` + `depmod` when
  going back to an image without CMA, e.g. m9d). A rootfs rebuild will pick up the CMA modules by itself.
- Open: the lag (software rendering by pixman in phoc and the vblank emulated by an hrtimer; the real DECON frame
  interrupt would give true vblank timing), the first-commit latch warning, then the DSIM + panel driver
  (brightness, power, AOD).

## 49. Display driver: lag fixed by shadow buffers; top-edge artifacts (2026-10-30, Jimmy watching)

- **Lag measured, not guessed.** m10f (DRM buffers scanned out directly, `dma_alloc_wc` memory): during touch interaction
  phoc used about 95 % of a core and produced one frame every 0.79 s (buffer flips at 0.81, 1.60, 2.38, 3.16 s), 271
  input events in 60 s. Cause: userspace maps the DMA GEM buffers write-combined and pixman *reads* the destination pixels
  when it blends; reads from write-combined memory are very slow. (Recording tool: a python script on the phone that
  samples IDMA +0x74 and the evdev devices with timestamps.)
- **Fix (m10h, patch 0011 rewritten):** shmem GEM objects with shadow planes (cached memory, like simpledrm) and
  `drm_fb_memcpy` of the damaged rectangles into the bootloader's framebuffer (0x67000000, `devm_ioremap_wc`); no address
  flips any more, so neither CMA nor the PINGPONG_UPDATE write is needed (both stay in the tree and in the config: dropping
  CONFIG_CMA would change `struct device` again and need new modules). phoc then used 25-73 % of a core while Jimmy swiped.
  `pipe.disable` blanks the framebuffer: the m10f bottom-of-screen lines came from the idle blank (Phosh turns the CRTC off
  after a while, power button wakes it, touch does not) leaving the DMA on a freed buffer (m10g fixed that by pointing the
  DMA at memory the driver owns; m10h has the same property by construction).
- Images: m10g (flip-based, blank buffer) `b896bc83…268b80`, m10h `3ce9d08a…ac3c68`; both flashed and read back on the phone.
- **Open: artifacts along the top edge** (Jimmy: small lines, present on the lock screen, the passcode screen and on a flat
  white/grey test picture, "persistent during normal use"; at the first boot of m10g/m10h they were there during the spinner).
  The scanout buffer itself is clean (dumped through /dev/mem: the top 160 rows show a normal status bar), and a flat grey
  picture written into the whole buffer still showed them, so the data and the CPU copy are not the cause: it is somewhere
  after the DMA (DECON, DSIM, panel). The same artifacts may be there under simpledrm (m9d); not checked yet. A flat grey
  picture (0x808080) looked fully white on the panel (no brightness/gamma setup yet).

## 50. Bisect of the top-edge artifacts; phone left on m9e (2026-10-30, end of the evening)

- **m9e** = the current config and DT (CONFIG_CMA, the low `linux,cma` pool) with the display driver OFF (`DECON` unset,
  simpledrm drives the panel), sha256 `873ca78e…6844b1`. Jimmy: "no artifacts", and "the screen really responsive and
  fast". With m10h (same config and DT, driver on) the top-edge artifacts are there, so **the artifacts come from my
  driver, not from CMA, the DT or the kernel config.** `DECON=1` only sets `&decon { status = "okay"; }`.
- Register snapshots (DECON 0..0x3ff, IDMA, DSIM) of m9d and m10h differ only in status bits that change from sample to
  sample in command mode (IDMA +0x000 OP_STATUS, DECON +0x08c, FIFO levels at +0x260..0x26c): no configuration difference.
  The driver only reads registers at probe, so the difference is in the pixels it writes.
- Best hypothesis, not tested yet: **simpledrm converts XRGB8888 to the framebuffer's native ARGB8888 with alpha 0xff
  (`drm_fb_blit`), my driver copies the pixels raw (`drm_fb_memcpy`)**, so the unused X byte reaches the DECON as pixel
  alpha. Next step: use `drm_fb_blit(&dst, NULL, DRM_FORMAT_ARGB8888, shadow_state->data, state->fb, &rect,
  &shadow_state->fmtcnv_state)` in `pipe_update` (and make the plane formats XRGB8888 only), build m10i, compare. Caveat:
  a flat grey picture I wrote by hand (alpha 0xff, whole buffer) still showed the artifacts on m10h, which argues
  against alpha; if the blit does not help, look at what else differs from simpledrm (mapping type of the scanout
  memory: simpledrm uses `devm_ioremap_wc` too; the damage copy pattern; fbcon).
- **State left on the phone:** BOOT = m9e (read back and verified), SYSTEM = the Nura rootfs with the CMA module set active
  (it matches m9e and m10*); leftover module copies `/usr/lib/modules/7.2.0-a5y17lte.{cma,m9d,bak-m9d}` (about 2.4 MB each,
  harmless). 0 failed services, Wi-Fi connected, no oops. No eMMC write is half done.

## 51. Top-edge artifacts fixed: the damage copy ignored the rectangle position (2026-10-31, Jimmy watching)

**Result: m10i (`out/a5y17lte-mainline-m10i-boot.img`, sha256 `056c1a57…fe9ee28`) has no artifacts and is as fast as m10h
(Jimmy: "the artifacts are gone").** Kernel side on the phone: driver bound without warnings, 0 failed services, Wi-Fi up,
CRTC enabled with a framebuffer.
- **Root cause** (found by reading how simpledrm/sysfb does the same copy, not by the alpha hypothesis of EVIDENCE 50): my
  `pipe_update` called `drm_fb_memcpy(&dst, NULL, src, fb, &rect)` with `dst` at the START of the scanout buffer for every
  damage rectangle. The helper copies the clip region of the source to `dst` as given and does not offset `dst`, so every
  partial update (spinner, clock, keypad digits, the lock screen's small changes) was drawn at the top-left corner of
  the panel instead of in place: lines along the top edge that grew with every press on the keypad. Full-screen updates
  (the first frame) were fine, which is why a clean screen could come back and why my flat grey test, written behind the
  driver's back, did not explain it.
- **Fix:** `iosys_map_incr(&dst, drm_fb_clip_offset(dst_pitch, dst_format, &rect))` per rectangle with an explicit
  `dst_pitch` (width * 4), as sysfb does, plus `drm_fb_xrgb8888_to_argb8888()` for XRGB8888 framebuffers (alpha 0xff, like
  simpledrm; the bootloader's framebuffer is ARGB8888) and `drm_fb_memcpy()` for ARGB8888 ones. v7.2 has no `drm_fb_blit`.
- Lesson: `drm_fb_memcpy`/`drm_fb_xrgb8888_to_*` take a destination that already points at the clip's position.

## 52. DSIM command path on the live S-Boot link: the host sends, the panel answers with errors (2026-10-31)

Goal: send DCS commands (brightness, display on/off) through S-Boot's running DSIM (0x14800000) without re-initialising
it. Jimmy allowed reading the vendor DSIM files read-only (`dsim_reg_7880.c`, `regs-dsim.h`, `dsim_drv.c`, nothing copied).
Tools: python on the phone writing the DSIM registers through /dev/mem (header at +0x3c, payload at +0x40, RX FIFO at +0x44).
- **Live state:** command mode (CONFIG 0xa480707f: 4 lanes, burst, non-continuous clock, no video bit), `CMD_ALLOW` already 0xf
  (MVPORCH 0xf002000f), CMD_CONFIG (+0x78) = 0, ESCMODE 0x01400000 (commands in HS), FIFOCTRL 0x1547. The D-PHY status
  alternates between "data lanes in stop state" (0x10f/0x40f) and "transmitting HS" (0x7fc00): the link is busy with the
  60 Hz frame transfers a good part of the time.
- **Vendor register facts (differ from mainline's `samsung-dsim` names):** FIFOCTRL bit 12 = RX empty, bit 11/10 = SFR header
  full/empty, bit 9 = payload full, init bits 2 (RX) and 1 (SFR) (clear then set); INTSRC bit 28 = header FIFO empty, bit 18 = RX
  done, bit 25 = BTA done; packet header = id | data0 << 8 | data1 << 16 (ECC by hardware), same as mainline; the vendor
  sends the header then waits for the header-FIFO-empty interrupt; a read = init RX FIFO, clear RX_DONE, set-max-return-size
  (0x37), DCS read (0x06), wait RX_DONE, pop words until RX empty; the vendor panel code reads the ID with a plain DCS read
  (retry twice). `CMD_CONFIG` has PKT_GO bits (21/22) but nothing special is needed for plain commands (vendor option).
- **What happens:** the packets are accepted and the header FIFO empties (INTSRC bit 28), but every read request is answered
  with `0x13800402` = DSI "acknowledge and error report", error bits 0x8004 (bit 2 EoT sync error + bit 15 DSI protocol
  violation), nothing else in the RX FIFO. The same in all four combinations of HS/LP command mode and HW trigger running/masked,
  with a properly drained RX FIFO. DCS display off/on (0x28/0x29, short writes, HS and LP) never blanked the screen, so the
  panel does not execute what the host sends. The one exception: the very first read (`0x04`, after a BTA force) returned a
  real long-read response (header 0x1c, 3 bytes: 46 00 12); it never repeated, cause unknown.
- **Reading:** the S-Boot link state is good enough for frames (HS, TE trigger) but commands from Linux are not understood by the panel
  there (EoT/framing as the panel sees it). A clean re-initialisation of the DSIM + PHY + panel (mainline `samsung-dsim` + a
  panel driver with the vendor init sequence) would give a known state; it is the larger, riskier step (the screen goes
  black until it is right). Not started.
- Test scripts were scratch files (not in the repo); the phone was left as it was (ESCMODE and the DECON trigger restored after
  each test, display unchanged, m10i still booted).

## 53. Panel reset experiments and why S-Boot's DSIM state is not enough (2026-10-31, Jimmy watching)

- **gpd3-4 is the panel reset** (vendor DT `gpio_lcd_rst = <&gpd3 4 0x1>` in every a5y17/a7y17 variant; Linux: `gpiochip10` line 4;
  vendor sequence: 1 ms, high, 5 ms, low, 5 ms, high, 10 ms; high = run). Driving it low blanked the panel (Jimmy: "black
  screen"), so the pad really controls it. S-Boot leaves the pad as an input; once it has been driven, the line must be held
  high by software (a `gpioset` process held it; after the process died the pad stayed low and the panel stayed in reset;
  a reboot restores S-Boot's state). `gpioset -p 6ms` does NOT release the line after the period (it needed a timeout to die),
  and starting a second `gpioset` while the first holds the line fails silently (an early "reset" test therefore never pulsed).
- **Commands only leave the DSIM while the panel provides TE (or the main image path is in standby):** after the panel was in
  reset/sleep the SFR packets stayed in the header FIFO (FIFOCTRL bits 21:16 = 6 pending, INTSRC 0x23480000 with
  ABNORMAL_CMD_ST bit 22 and HSYNC_TOUT bit 19), even with SFR_CTRL standby cleared and the FIFO re-initialised. The link was
  then stuck until a reboot. So a panel re-init on top of S-Boot's DSIM state does not work.
- **Vendor behaviour:** with "LCD ON UBOOT" the vendor driver does not re-initialise the DSIM (only `dsim_reg_set_standby(0)`) and
  keeps S-Boot's PLL and D-PHY timings, yet its commands work. Our commands on the running panel were answered with
  `0x13800402` (ack with error report 0x8004: EoT sync error + protocol violation) in all HS/LP and trigger combinations, with
  clean FIFO handling, so the cause is still unknown. Possible differences from the vendor boot: its LPD / PACKET_GO handling
  around commands, or state S-Boot leaves that the vendor kernel changes when it enables the DECON (not found in the read files).
- **Conclusion for the takeover:** do the whole bring-up in our own code: panel power (regulators LCD_3P0/LCD_1P8 on the S2MPU05,
  numbers still unknown; they were never switched in these tests), reset pulse, DSIM software reset and re-init (vendor
  `dsim_reg_init`/`dsim_reg_set_clocks`/`set_lanes`: PLL PMS 3/230/1 from 26 MHz, escape clock 16 MHz, D-PHY timing table,
  config, command-mode TE registers), panel init sequence (sleep out, test keys, common settings, brightness, TE on, display on:
  vendor `s6e3fa3_init`/`s6e3fa3_displayon`), then hand the DECON trigger back. Prototype it as scripts on the live phone first
  (a failure only costs a reboot), then as a driver. Not started beyond the experiments above.

## 54. DSIM + panel bring-up prototype: what works, what is missing (2026-10-31, Jimmy watching)

Prototype = python on the phone through /dev/mem (DSIM 0x14800000, DECON 0x14830000) plus `gpioset` for the panel reset
(gpd3-4); a reboot always restores the screen (S-Boot re-initialises everything).
- **S-Boot's DSIM configuration is the vendor driver's, bit for bit:** PLL 0x806731 (P/M/S 3/230/1, 26 MHz in, ~997 Mbit/s), PLL_CTRL1
  0x40000000, PLLTMR 0x13880, PHYCTRL 0x04000000, M2 0x10000000, D-PHY timing 0x70c / 0x082b0d09 / 0x00090f0c (the 1000 Mbit/s row of the
  vendor table: clk_prepare 8, zero 43, post 13, trail 9, hs_prepare 9, zero 15, trail 12, lpx 7, hs_exit 12), CLKCTRL 0x00131f08 (esc
  divider 8), timeouts 0xffffffff / 0x3f, ESCMODE 0x01400000 (stop-state count 10), TE controls 0x00400061 (stable VFP 64, vsync timeout 97). The
  hardware config therefore needs no re-derivation; only the SEQUENCE matters.
- **Vendor power-on order (`dsim_enable`):** panel regulators on, PHY power, PLL + D-PHY timing + wait lock, lanes on + wait stop
  state, `dsim_reg_init` (esc/byte clocks, config, timing, TE regs), panel reset pulse (1 ms, high, 5 ms, low, 5 ms, high, 10 ms), then
  `dsim_reg_start` (HS clock request, standby on, interrupts), then the panel commands. With "LCD ON UBOOT" the vendor driver skips all of that
  (only standby off).
- **Prototype result (full DSIM stop, sw reset, vendor order, reset pulse):** PLL locks, lanes reach stop state, and on the fresh panel
  **every init command drains instantly** (sleep out 0x11, test keys F0/FC 5A 5A and A5 A5 as long writes, display on 0x29, normal mode 0x13,
  TE on) *provided the HS clock request (CLKCTRL bit 20) is on*; with HS requested off nothing leaves the FIFO.
- **Packet type finding:** the DSIM stalls (header FIFO fills, BTA with the error report `13800402` = EoT sync + protocol violation) on short
  writes WITH a parameter (type 0x15, e.g. TE on `35 00`) and on the max-return-size (0x37) / read request (0x06) pair, i.e. every read
  fails the same way. No-parameter short writes (0x05) and long writes (0x39) are fine: **TE on sent as a long write `39 | len 2 | 35 00` works** and
  nothing stalls. Cause unknown (the header layout is the vendor's `id | d0 << 8 | d1 << 16`). Consequence: panel reads (needed for the vendor
  brightness, which uses the MTP calibration data) are still unsolved; display on/off and fixed settings are fine.
- **Missing piece:** after the DSIM was reset the DECON no longer starts frames: FRAME_ID (+0x2a0) stays frozen, GLOBAL_CONTROL reads 0x133 (idle
  flag set) instead of 0x113, a global shadow update request and manual SW triggers (+0x70 bit 8) do nothing, so the panel (command mode, frames
  on TE) stays black. The full takeover therefore needs the DECON re-initialised in the vendor order (`decon_reg_init`/`decon_reg_start`, allowed
  file `decon_reg_7880.c`) after the DSIM. The 2 s "picture back" Jimmy saw in the middle of the experiments was without TE and did not last.
- Scratch scripts only (not in the repo). Pitfalls: `gpioset -p` does not exit after the period, a second `gpioset` on a held line fails silently,
  the reset pad must be held high by a process once it was driven, and `/tmp` on the phone is cleared by every reboot.

## 55. DECON re-init added to the bring-up prototype: frames work, the panel stays black (2026-10-31, Jimmy watching)

Same method as EVIDENCE 54 (python via /dev/mem, `gpioset` for the reset, reboot to recover). Sequence tested end to end:
DECON stop (mask trigger, direct off, shadow update, run off, SRESET) -> DSIM stop + sw reset -> PLL/D-PHY/lanes/clocks/config
(vendor `dsim_enable` order, values from the S-Boot snapshot) -> panel reset pulse -> DSIM start (HS clock, standby) -> panel start-up
commands -> DECON init (registers restored from the S-Boot snapshot with the trigger masked) -> DECON start (direct on, global shadow update,
wait run, unmask trigger).
- **Everything the host controls works:** DECON stops and resets cleanly; the DSIM PLL locks and the lanes reach stop state; every
  start-up command (sleep out, test keys, the vendor common settings CE/CC/ED/FD/12/30, gamma CA, AID B2, TSET B8, ELVSS B6, gamma update F7,
  ACL B5/55, TE on, display on, normal mode; all as 0x05 or 0x39 packets) drains from the header FIFO with no stall; the restored DECON
  registers equal S-Boot's (only status/counter registers differ); the DECON reports run (GLOBAL 0x133, the idle flag set while it waits).
- **Frames:** after the re-init the DECON sends **no frame on its own** (FRAME_ID stays at 0, no HS activity on the D-PHY): the HW trigger path
  (panel TE -> DSIM -> DECON) is dead, which means the panel is not producing TE. A **software trigger works**: put the DECON in SW trigger
  mode (`+0x70` = 0, HW_TRIG_EN off) and write `+0x70` bit 8; each pulse advances FRAME_ID by one, drives the D-PHY into HS bursts and raises
  FRAME_DONE (INT pending 0x01001000). SW triggers while HW_TRIG_EN is set are ignored.
- **Panel:** stays black in every variant (commands in HS or LP, EoT packet enabled or disabled via `DSIM_CONFIG` bit 28 which mainline sets for S6E3
  panels, TE on as a long write). No command ever had a visible effect on this panel from Linux, not even display off (`0x28`) on S-Boot's own state,
  and every read request is answered with the DSI error report `13800402` (EoT sync error + protocol violation). The panel therefore seems to
  discard the host's command packets; sending as long writes, in LP, or without EoT did not change that. The lanes' status register cannot show the short
  command bursts, so "packets on the wire" is unverified.
- **Unverified ideas for the next session:** (1) the panel's own supplies (LCD_3P0 / LCD_1P8 on the S2MPU05, LDO numbers unknown) and the PCD pad
  pinctrl (`disp_pcd`) are never touched by the prototype; the vendor switches both; (2) the D-PHY reset bit (`SWRST` bit 8, vendor
  `dsim_reg_dphy_reset`) and the MIPI PHY power/isolation (PMU) are not toggled; (3) a different gamma/ELVSS than the fixed template (no MTP read is
  possible while reads fail); (4) a logic analyser/scope is not available, so DSI traffic cannot be observed. A full mainline takeover
  (`samsung-dsim` + panel driver + DECON driver) would face the same unknown.
- Nothing from the prototype is in the repo (scratch scripts); the phone is back on S-Boot's display state (m10i, rebooted).

## 56. Software dimming: a backlight device and Phosh's brightness slider (2026-10-31, Jimmy watching)

**Result: m10j (`out/a5y17lte-mainline-m10j-boot.img`, sha256 `1d328a78…d99802`) gives the phone a brightness slider in Phosh that dims
the whole screen smoothly and cleanly (Jimmy: "I see the brightness slider and it works").** Chosen after the panel bring-up
(EVIDENCE 52-55) failed to get real panel commands working.
- **Driver (patch 0011, same file):** `devm_backlight_device_register("exynos7880-decon")`, type raw, 0-255, default 255. `update_status` maps
  the level (clamped to 8..255, never fully black) to a pixel scale `dim = int_sqrt(b * 65536 / 255)` (256 = full: pixels are gamma encoded,
  the square root makes the steps feel even); when `dim < 256` the damage copy uses `exynos7880_decon_copy_dimmed()` (two multiplies per
  pixel: R/B together, G alone; alpha forced to 0xff, written with `__raw_writel` into the write-combined scanout), otherwise the fast
  `drm_fb_xrgb8888_to_argb8888()`; a level change repaints with `drm_atomic_helper_dirtyfb(fb, NULL, 0, 0, NULL, 0)` (full damage commit). Kconfig
  selects BACKLIGHT_CLASS_DEVICE. Dimming pixels also lowers the AMOLED's power.
- **Phosh 0.58 drives it itself** (`backlight-sysfs.c`, `brightness-manager.c` are in the binary; gnome-settings-daemon 51.1's `gsd-power`
  exports no `Power.Screen` interface for it, which does not matter). The quick-settings slider appears and works; before, phoc logged "No backlight".
  Manual test: `echo 128 > /sys/class/backlight/exynos7880-decon/brightness` dims to about half, 40 is dark, 255 is full, picture clean.
- **Hardware dimming through the DECON blender did not work** (live /dev/mem tests; kept here so nobody repeats them): changing the alpha bytes of
  `WIN_CONTROL(0)` has no effect (window 0 is the bottom layer, FUNC = COPY, ALPHA_SEL = 2 = by pixel alpha); a black map-colour window 1
  (`WIN_CONTROL(1)` = alpha | CHMAP | FUNC 0xd | MAPCOLOR_EN | EN, `WIN_COLORMAP(1)` = 0, start/end/pixel count copied from window 0, global shadow update)
  showed nothing for CHMAP 0 and for CHMAP 1. Vendor constants: PD_FUNC_COPY 1, SOURCE_OVER 3, LEGACY 0xd, LEGACY2 0xe; ALPHA_SEL 0/1 = plane alpha 0/1,
  2 = by pixel alpha, 4 = multiplied.
- Not done: the brightness is not saved over a reboot (255 at boot); no ambient-light auto brightness (no sensors yet); real panel brightness/AOD
  still wait for the panel command path (EVIDENCE 55).

## 57. Battery: fuel gauge and charger status work (2026-10-31, Jimmy watching)

**Result: m11b (`out/a5y17lte-mainline-m11b-boot.img`, sha256 `d852e339…8078`) gives the phone a working battery in Phosh/UPower:
`s2mu004-fuel-gauge` (Battery) and `s2mu004-charger` (USB line power, online while the cable is in).** Jimmy: "the battery icon shows and
charging". The kernel side was checked over SSH (values below); m11a (`1404669c…0ab6`) was the gauge-only step.
- **Chip layout (vendor sources read read-only with Jimmy's OK: `drivers/battery_v2/s2mu004_{charger,fuelgauge}.c` + headers,
  `include/linux/mfd/samsung/s2mu004-private.h`, `board dtsi exynos7880-a5y17lte-common-battery.dtsi`):**
  - Charger/MUIC/flash chip at 0x3d on the MUIC bus (i2c-0): register enum SC_INT1 0x00, SC_INT2 0x01, INT masks 0x02/0x03, SC_STATUS0..5 0x0a..0x0f,
    SC_CTRL0.. 0x10... (matches the live dump). STATUS0 bits 7:5 = input status (3 or 5 = valid input; live 0xa3), STATUS1 bit 7 = discharging, bits 1:0 =
    done/top-off, STATUS3 bit 0 = battery detected. CTRL2 (0x12) = input current limit (value x 25 + 50 mA), CTRL9 (0x19) = fast charge current
    ((value + 1) x 25 mA). Live: CTRL2 = 0x12 (500 mA, the USB default), CTRL9 = 0x11 (450 mA).
  - **The fuel gauge is NOT on the MUIC bus:** vendor `i2c@13830000` (I2C channel 4, pins gpc4-0 SDA / gpc4-1 SCL, here bit-banged as `i2c-gpio-fg` =
    i2c-4), `s2mu004-fuelgauge@3B`, alert interrupt gpa0-3 (falling edge in the vendor driver, pull-up). Its registers are the S2MU005 gauge's
    (RVBAT 0x04, RCUR_CC 0x06, RSOC 0x08, MONOUT 0x0a, MONOUT_SEL 0x0c, ...), with the same scaling: mV = RVBAT * 1000 >> 13, current from RCUR_CC two's complement * 1000 >> 12
    (raw negative = charging), SOC = RSOC * 100 >> 14 percent, temperature = MONOUT (after MONOUT_SEL = 0x10) in 1/256 degree. S-Boot has already loaded the
    vendor's SDI battery model (the 4.35 V tables of the vendor DT are readable at 0x90..0xff and 0x0e..0x11), so no model loading is needed.
  - `usbpd-s2mu004@3C` (sec-usbpd) is listed on the gauge's bus in the vendor DT (not probed; EVIDENCE 44's "no PD chip" should be rechecked).
- **Kernel patches (mainline/patches 0012-0016, each with Assisted-by, no AI Signed-off-by):** 0012/0013 add the `samsung,s2mu004-fuel-gauge`
  binding value and an S2MU004 variant to the mainline `s2mu005-battery` driver (temperature property); 0014 reports the battery description
  (monitored-battery: design capacity, design voltages, technology, charge-now computed from RSOC); 0015/0016 are a new binding and driver
  `s2mu004-charger` (USB power supply, online from STATUS0, polled every 2 s because the chip's interrupt line is shared with the user-space
  MUIC handling; read-only, it does not control the charging). `a5-diag muic` is unaffected (it uses I2C_RDWR, which does not claim the address).
  DT: `i2c_fg` bus + `fuel-gauge@3b` (gpa0-3 falling edge, `fuel_irq` pins) + `charger@3d` under the MUIC bus + a `simple-battery`
  node (3000 mAh, 4.35 V max, 3.4 V min, Li-ion) in `mainline/dts/exynos7880-a5y17lte.dts`; config `CONFIG_POWER_SUPPLY`, `CONFIG_BATTERY_S2MU005`, `CONFIG_CHARGER_S2MU004`.
- **Live values (m11b, USB plugged, battery nearly empty):** gauge 3.53 V, capacity 1 % (RSOC 0x0064 is 0.6 %: the battery really is at the bottom, 3.48 V is below
  the vendor's empty point), current +175 mA charging, 31.1 deg C, charge_now 33 mAh of 3000; charger online=1, health Good. UPower: state charging, energy-full 13.05 Wh,
  "time to full 10.5 hours", icon battery-caution-charging-symbolic, plus a line_power_s2mu004_charger device.
- **Why charging is slow:** the charger input limit is the USB default 500 mA (2.5 W, minus what the running phone uses). The vendor raises it per cable type (its table:
  USB 500/800 mA input/fast, dedicated charger 900/1200, mains adapter 1800/2100, CDP 1500/1500, max input 3 A) from the MUIC's device-type registers, but after the
  boot-time manual MUIC switch those registers read 0 (DEV_TYPE1 0x62, TYPE2 0x63, CHG_TYPE 0x68, TYPE3 0x64 = 1), so the cable type is unknown and raising the limit blindly could overload a PC port.
  Open: find out what the MUIC/charger report with a wall adapter (test with one plugged in, reading over Wi-Fi), possibly use the AICL feature, then set CTRL2/CTRL9 per type (and handle the charger watchdog and top-off like the vendor).
- **Not verified:** the unplug/replug transition (a recording over Wi-Fi was started at the end of the session but produced no output; the cable was unplugged and replugged by Jimmy). Next session:
  repeat it (`online` should go 1 -> 0 -> 1, battery status Discharging while unplugged, UPower line-power device following).
- Other open points: gauge alert interrupt (the driver does not configure the thresholds, the IRQ is requested but not used), ambient charge-control, battery low shutdown policy
  (UPower acts on a discharging battery at its critical percentage; at about 1 % it will power the phone off when unplugged), the S2MU004 flash LED and the MUIC itself as proper drivers.

## 58. Charger probe: unplug transition verified; cable type is invisible after the manual MUIC switch (2026-11-01)

Tool: `tools/charge-probe.sh` (read-only logger: charger and MUIC registers, input/charge limits, battery; run detached on the phone, log in RAM).
The battery was dead overnight (about 1 % and 3.5 V at the end of 2026-10-31; the phone powered off by itself), charged and booted again at 3.30 V,
then died again once more on USB and had to be charged powered off; at 3.4 V and 0 % every short loss of input power browns the phone out.
- **Unplug/replug works end to end** (from the 2 s polling of the log): `online` 1 -> 0 -> 1, battery status Charging -> Discharging (about -370 mA) ->
  Charging, `STATUS0` 0xa3 (PC USB, input status 5) -> 0x03 (no input) -> 0x63 (input status 3, valid; the cable after the swap).
- **Cable type is not observable at runtime:** with the PC port and after the swap the MUIC's `DEVICE_TYPE1` (0x62), `DEVICE_TYPE2`, `CHG_TYPE` (0x68) and `ADC`
  all read 0x00 (`TYPE3` 0x01, `DEVICE_APPLE` 0x06 with a charger/PC attached, 0x04 unplugged); the input current limit (`CTRL2` 0x12 = 500 mA) and the fast-charge
  setting (`CTRL9` 0x11 = 450 mA) never changed. Cause: `a5-diag muic` clears `CTRL1` bit 2 (manual switching) and forces D+/D- to USB so that the PC link works; in manual mode the
  MUIC does not refresh the detection registers. The `STATUS0` input field (5 on the PC port, 3 later) is not a reliable cable indicator (it may also depend on the VBUS level and the charge state).
- **The charging speed is limited to 500 mA input** (a wall charger gives the same ~230-270 mA to a battery at 3.4 V while the phone runs); the vendor driver sets 900-3000 mA by cable type
  (dedicated charger = `DEVICE_TYPE1` 0x40/0x44/0x60, CDP 0x20, USB 0x04, valid VBUS in `DEVICE_APPLE`).
- **Idea, not built:** at boot `a5-diag muic` reads these registers before the manual switch, i.e. S-Boot's detection of the cable that was attached at power-on. Log them to the kernel
  log (or /run) there, check them once with the PC cable and once with a wall charger attached at power-on, and if they distinguish the types, let a service raise the charger input limit
  accordingly (the charger driver would need a writable `input_current_limit` that falls back to 500 mA when the cable goes away). Hot-plugged wall chargers would stay at the safe default.
  Alternative: the USB gadget state (`/sys/class/udc/*/state`: configured = a host is there, no enumeration after a few seconds = plain charger), which needs VBUS handling that mainline dwc3 does not have here.
- The test must be done with a battery that has some charge (suggest above 30 %), charged with the phone powered off.
- **Brownout aftermath (Jimmy, 2026-11-01):** after the crash during the cable swap at about 3.4 V the phone would not power on: it hung at the Samsung logo, needed two
  download-mode cooldowns and a TWRP -> Reboot -> System to recover; then it was left powered off on the wall adapter. Lesson: with the battery below about 3.5 V never interrupt the
  input power on purpose (no live cable swaps, no flashing without a charger attached), and charge it powered off before any test that touches the cable. A phone that dies at the logo is
  a battery-level problem, not a boot-image problem, so do not suspect the image first.

## 59. Boot-time MUIC logging prepared, NOT yet tested (2026-11-01)

Built only, nothing flashed or booted (the battery is being charged powered off, EVIDENCE 58).
- `mainline/init/a5-diag.c`, `cmd_muic()`: before the manual switch it now reads the MUIC (ADC 0x61, DEVICE_TYPE1..3 0x62..0x64, CHG_TYPE 0x68, DEVICE_APPLE 0x69) and the charger
  `SC_STATUS0` (0x0a), together with CTRL1 and SW_CTRL, and writes one line to the kernel log through `/dev/kmsg`:
  `a5-diag: muic before the switch: rev .. adc .. dev1 .. dev2 .. dev3 .. chg .. apple .. st0 .. ctrl1 .. sw ..`. The switching logic and the console output are unchanged.
  Compiles with the build's `-Wall -Werror`. Image `out/a5y17lte-mainline-m11c-boot.img`, sha256 `a1376eb4…923f5e`, same kernel/config/DT as m11b (the installed module set matches).
- **Test plan** (battery above about 30 %, charged powered off first): flash m11c from TWRP; boot 1 with the phone on the PC's USB port, read `dmesg | grep 'a5-diag: muic'`;
  boot 2 with the wall charger plugged in at power-on and no PC (SSH over Wi-Fi), read the same line. If `dev1` differs (0x04 USB versus 0x40/0x44/0x60 charger, or the apple/chg bytes), a service can
  raise the charger input limit for the charger case; otherwise the cable cannot be told apart at boot either and the limit stays at 500 mA.

## 60. Boot-time MUIC cable detection: no difference between PC port and wall charger (2026-11-02)

m11c (EVIDENCE 59) flashed to BOOT from TWRP (battery 100 %, 4.37 V; sha256 `a1376eb4…923f5e` verified on the phone before the write and by pull-back after it) and booted twice.
- **Boot 1, PC USB port:** `a5-diag: muic before the switch: rev 29 adc 00 dev1 00 dev2 00 dev3 01 chg 00 apple 06 st0 a0 ctrl1 17 sw 00`.
- **Boot 2, wall charger plugged in at power-on, no PC (SSH over Wi-Fi):** `rev 29 adc 00 dev1 00 dev2 00 dev3 01 chg 00 apple 04 st0 00 ctrl1 17 sw 00`.
- The cable-type registers (adc, dev1, dev2, dev3, chg) are identical, so S-Boot's detection left no cable-type information to use. Only `apple` (06 vs 04) and `st0` (a0 vs 00) differ; `st0` read 00 at 0.76 s
  although the charger reports online a little later, so both look like settling time, not cable type. Conclusion: the MUIC registers cannot tell the cable at boot either; the idea in EVIDENCE 58 fails.
- With the wall charger and no host: `/sys/class/udc/13600000.usb/state` = `not attached`, `usb0` NO-CARRIER. With a PC port it is expected to be `configured` (not yet logged).
- **Next idea, not built:** use the gadget state as the signal (VBUS present but no host enumerates within N seconds = plain charger), with a writable `input_current_limit` in the charger driver that falls back to
  500 mA when the state changes or VBUS drops. To check first with `tools/udc-probe.sh` (read-only, 1 s log of UDC state, usb0 carrier, charger online, battery current, STATUS0, DEVICE_APPLE): PC port gives `configured`?
  a PC port that does not enumerate (suspended host) and a hot-plugged wall charger give what, and does the state stay stable?
- **Observation (Jimmy), cause unknown:** at 100 % battery, pressing Power from fully off did nothing; the phone only came up after download mode and Volume Down, and stuck briefly at the Samsung logo first. Not a battery-level
  problem this time. It may be an S-Boot or PMIC state left over from the earlier brownouts (EVIDENCE 58); the m11c image has the same kernel, config and DT as m11b and only runs after S-Boot, so it is not suspected.
  Watch whether it repeats.

## 61. USB gadget state as a cable-type signal: PC and charger look the same when enumeration fails (2026-11-02)

One 420 s run of `tools/udc-probe.sh` with hot-plugs (battery 100 %), plus a final check. Logs live in the phone's RAM, not in git.
- Wall charger present at boot: UDC `not attached`, usb0 carrier 0. PC port plugged in (first time): `default` for ~1 s, then `configured`, carrier 1, stable. Wall charger hot-plugged: `default`, carrier 0, stable for
  over 4 minutes. Unplug: online 0 within a second, `st0` 0x00, `apple` 0x04. Contact bounces gave online dips of 1-3 s while the UDC state stayed put.
- **Final check, PC cable plugged in (hot-plug), wall charger removed:** the phone read online 1, `udc=default`, carrier 0, exactly like the wall charger; the PC's dmesg showed `device not accepting address .., error -71`,
  `unable to enumerate USB device` (the known hot-plug enumeration failure, EVIDENCE 35-36). So a PC port whose enumeration fails is indistinguishable from a plain charger by the gadget state.
- **Conclusion:** the gadget state cannot be used to raise the input limit automatically: a failed enumeration on a PC port (500 mA maximum) would be taken for a charger. Not built. The MUIC registers do not help either
  (EVIDENCE 60). Options left: an explicit user opt-in (writable `input_current_limit` in the charger driver plus a toggle, wall chargers only), or fixing the hot-plug enumeration and the MUIC auto-detection
  (the boot-time manual switch to USB disables the hardware cable detection). Until then the input limit stays at the safe 500 mA.

## 62. Bluetooth: which UART, and what is missing (2026-11-02, investigation only, no code, nothing flashed)

Read from the project's vendor reference (`upstream/k7880`, as in EVIDENCE 35) and our tree.
- Vendor `bluetooth { compatible = "qca,qca6174"; BT_EN gpd4-2, BT_WAKE gpd5-1, BT_HOST_WAKE gpa1-6; vdd-wlan-supply = cnss_dcdc_en; pinctrl bt_hostwake/bt_btwake/bt_en }` names no UART. The vendor
  `exynos7880.dtsi` has two: `serial_0` at 0x13810000 (pins `uart0_bus` = gpb0-0..3, four wires, i.e. with RTS/CTS flow control) and `serial_2` at 0x13820000 (`uart2_bus` = gpa1-0/1, two wires, the debug console;
  U-Boot uses it, EVIDENCE 2). `uart1_bus` (gpd2-0..3) is a third set but gpd2-3 is the vibrator pin on this board. Both nodes are enabled in the A5's common dtsi; serial_0 is the only one with flow-control
  pins, so **the Bluetooth HCI UART is almost certainly 0x13810000 on gpb0-0..3** (to confirm by probing: a HCI reset at 115200 8N1, then 3 Mbaud after the firmware download).
- Our tree: `mainline/dts/exynos7880.dtsi` has no UART nodes and only CMU_FSYS (plus fixed clocks for the MMC cards), so a UART node needs a clock. The 7870 CMU driver already has CMU_PERI (cmu_peri at 0x101f0000
  with UART0..2 gates, `CLK_GOUT_PERI_UART0_PCLK/EXT_UCLK`, mainline `exynos7870.dtsi` serial0 at 0x13800000, serial1 at **0x13810000**, serial2); the vendor 7880 numbering "serial_0" is mainline's `serial1`.
  Open: whether the 7880 PERI clock layout matches the 7870 one (the FSYS CMU did, with the `exynos7880-cmu-fsys` compatible falling back to 7870), the UART input clock rate, and whether S-Boot left the UART0/1 gates open.
- Mainline `hci_qca` handles `qcom,qca6174-bt` (QCA_ROME) over a serdev UART. Firmware names for Rome 3.2/TF 1.1 (`rampatch_tlv_tf_1.1.tlv`, `nvm_tlv_tf_1.1.bin`, from the SYSTEM backup) must be checked
  against what the driver requests (`qca/rampatch_*`, `qca/nvm_*`); the QCA9377's BT ID may need a quirk.
- Plan (each step reversible, no eMMC write until a rootfs change is wanted): (1) add a `cmu_peri` node and the UART1 (0x13810000) node with `uart0_bus` pins, serdev child `bluetooth` with
  shutdown-gpios gpd4-2, device-wakeup gpd5-1, host-wakeup gpa1-6, vddio from `cnss_dcdc_en`; (2) kernel config `CONFIG_BT`, `BT_HCIUART`, `BT_HCIUART_QCA`, serial8250-free Samsung UART (`SERIAL_SAMSUNG`);
  (3) new boot image, test with `hciconfig`/`bluetoothctl`; (4) firmware files into the rootfs (or `/lib/firmware/qca/`) by hand first, packaged later.

## 63. Bluetooth: UART clock measured, m12a built (2026-11-02), NOT flashed, untested

- **UART_BTWIFIFM clock (read on the phone via /dev/mem, read only):** CMU_CCORE (0x10680000) `CLK_CON_MUX_CLKCMU_PERI_UART_BTWIFIFM` (+0x2a4) = 0x00200000 (select bit 12 = 0 = BUS_PLL/2 = 799.5 MHz,
  gate bit 21), `..DIV..` (+0x4a4) = 5 (4-bit field, /6), `..ENABLE..` (+0x8a4) = 1; CMU_PERI `CLK_ENABLE_CLK_PERI_UART_BTWIFIFM` (0x101f0830) = 1 (PCLK/EXT_UCLK gates open).
  So the baud-source clock is 799.5 / 6 = **133.25 MHz** (same BUS_PLL/2 arithmetic as the eMMC clock, EVIDENCE 17b). The vendor mapping is serial_0 (0x13810000) = btwififm, serial_2 (0x13820000) = debug (console), the third = sensor.
  (A combined read of more registers in one run gave a bus error; single reads work.)
- **m12a** (`DECON=1 MILESTONE=m12a ./build-mainline.sh`, sha256 `99c1d588…865974`, 16027664 B): `mainline/dts/exynos7880.dtsi` gets two TEMPORARY fixed clocks (133.25 MHz) and `serial_bt: serial@13810000`
  (`samsung,exynos7870-uart` + `exynos8895-uart` fallback, SPI 422, FIFO 256); `exynos7880-a5y17lte.dts` gets the pin groups (`gpb0-0..3` function 2; BT_EN `gpd4-2` output) and
  `&serial_bt { bluetooth { compatible = "qcom,qca6174-bt"; enable-gpios = <&gpd4 2 ACTIVE_HIGH>; max-speed = <3000000>; } }`. BT_WAKE (gpd5-1) and BT_HOST_WAKE (gpa1-6) are not wired yet; the chip's supply is
  `cnss_dcdc_en` (stays on only while the Wi-Fi card is bound; not handled by hci_qca). Config: `SERIAL_SAMSUNG`, `SERIAL_DEV_BUS`, `BT`, `BT_HCIUART`, `BT_HCIUART_SERDEV`, `BT_HCIUART_QCA`, `BT_QCA` all built in (=y).
- Not yet checked: that the rootfs module set (cfg80211, mac80211, ath10k..., 11 modules) still matches the m12a build (the phone was off the network when I tried; compare sha256 of `/usr/lib/modules/7.2.0-a5y17lte` against `build/modules` before flashing).
- Test plan: flash from TWRP (Jimmy's OK), boot, `dmesg | grep -iE 'bluetooth|hci|qca|ttySAC'`, `ls /sys/class/bluetooth`, `hciconfig -a`/`bluetoothctl list`; expected first problems: wrong UART clock, firmware file names (`qca/rampatch_*`, `qca/nvm_*`), chip power. Fallbacks: m11c, m11b.

## 64. Bluetooth works on m12a (2026-11-02)

m12a flashed to BOOT from TWRP (sha256 `99c1d588…865974`, read-back verified), booted on Wi-Fi.
- UART at 0x13810000 comes up as `ttySAC0`/`serial0-0` with the measured 133.25 MHz clock; `hci_uart_qca` finds the chip: `QCA Product ID 0x08, SOC 0x23, ROM 0x302, patch 0x111, controller 0x00230302`.
- **Power timing:** the first two setup attempts (0.26 s and ~8 s after boot) time out (`command 0xfc00 tx timeout`), the third at ~21 s works. Cause (likely): the chip's supply `cnss_dcdc_en` (gpd3-3) is only switched on when the Wi-Fi SDIO card is probed. Fix for a later image: give the bluetooth node its own reference to the regulator (it is not handled by `hci_qca` for this chip), or make `cnss_dcdc_en` `regulator-boot-on`.
- **Firmware:** `qca/rampatch_00230302.bin` and `qca/nvm_00230302.bin` are in linux-firmware (pmOS package `linux-firmware-qca`, 20260916-r0); installed on the phone with `apk add linux-firmware-qca` (a SYSTEM write, with Jimmy's OK; not in git, not in the rootfs image build yet).
  After that, unbinding/rebinding the serdev driver (`/sys/bus/serial/drivers/hci_uart_qca/{unbind,bind}`) ended with `QCA setup on UART is completed`.
- **Radio test:** `apk add bluez` (also with Jimmy's OK), `rc-service bluetooth start`, `bluetoothctl power on` and `scan on` for 15 s found 10 nearby devices (own test device included), so TX/RX and the antenna path work.
  The controller address is the placeholder `00:00:00:00:5A:AD` (the chip has no BD address programmed; a real one needs the NVM tag or `btmgmt public-addr`/`bdaddr` quirk, to be decided).
- **Still open:** pairing/audio test with a real device; the power-timing fix; `CONFIG_RFKILL` (no `/dev/rfkill`, so Phosh's Bluetooth switch cannot work); `rc-update add bluetooth` and the service ordering; BT_WAKE/BT_HOST_WAKE (low power); a stable BD address; package the firmware and bluez in `build-pmos.sh`.

## 65. m12b built: rfkill and early Bluetooth supply (2026-11-02), NOT flashed, untested

- Changes on top of m12a: `CONFIG_RFKILL=y` (gives `/dev/rfkill`, needed for Phosh's Bluetooth switch) and `regulator-boot-on` on `cnss_dcdc_en` (gpd3-3, the combo chip's supply), so the supply is on before `hci_qca`
  makes its first setup attempt (the unwired Wi-Fi-side probe used to switch it on ~8 s into boot; EVIDENCE 64). `regulator_ignore_unused` keeps it on. The Wi-Fi card's power sequencing (WLAN_EN, gpd3-6) is unchanged.
- Image `out/a5y17lte-mainline-m12b-boot.img`, 16027664 B, sha256 `10b9303b…990e4b`. Module set: only `net/wireless/cfg80211.ko` differs from the installed one (new sha `62f40ac2…187b23`; the other 10 are
  bit-identical), because cfg80211 grows rfkill support. mac80211/ath10k are unchanged, so the exported symbol versions should not have moved; to be safe the new cfg80211.ko is copied to the phone's
  `/usr/lib/modules/7.2.0-a5y17lte/kernel/net/wireless/` (a SYSTEM write, needs Jimmy's OK) before or right after flashing; the installed old one should still load, without the rfkill hook (to check).

## 66. m12b flashed: Bluetooth comes up by itself at boot (2026-11-02)

m12b (sha256 `10b9303b…990e4b`) flashed from TWRP and read back; the new `cfg80211.ko` (sha `62f40ac2…187b23`, old one kept as `cfg80211.ko.m12a-old`) copied into the rootfs; Wi-Fi works.
- `regulator-boot-on` on `cnss_dcdc_en`: the chip answers the very first setup (0.26 s) instead of timing out twice. `/dev/rfkill` exists (`rfkill list` shows hci0 soft/hard unblocked).
- The first setup still fails with -2 (firmware not found: the rootfs is not mounted yet at 0.3-0.9 s). Fix: OpenRC service `a5y17lte-btfw` (`pmos/device-samsung-a5y17lte/a5y17lte-btfw.initd`, installed as
  `/etc/init.d/a5y17lte-btfw`, `rc-update add ... default`, plus `rc-update add bluetooth default`) rebinding the serdev driver once the rootfs is up (SYSTEM writes, with Jimmy's OK).
- **Race found:** the first version rebound at ~11.7 s while the Wi-Fi firmware was still starting (ath10k firmware 9.0 to 13.9 s on the same combo chip); setup finished but the controller then hung at bluez's first
  command (`Opcode 0x0c24 failed: -110`, "crash the soc", repeated `Reading QCA version information failed (-110)`). A manual rebind with Wi-Fi up worked. The service now waits for `wlan0` and 5 s more.
- **Result after the second reboot:** setup at 20.9 s ("QCA setup on UART is completed" at 21.9 s), `bluetoothctl show` = Powered: yes, a 10 s scan found 7 devices, no hci0 timeout in dmesg, service started on its own.
- Still open: pairing/audio, BT_WAKE/BT_HOST_WAKE, a real BD address (placeholder 00:00:00:00:5A:AD), Phosh's Bluetooth switch (not tried), put firmware + bluez + the service + cfg80211/rfkill config into `build-pmos.sh`/the device package.

## 67. Bluetooth pairing check (2026-11-02)

Jimmy's own phone (A55) was already paired with the A5 (pairing done by Jimmy earlier, from the A55 or Phosh). `bluetoothctl info` on the A5: Paired yes, Bonded yes, Trusted yes, Connected yes; a new `pair` returned
`org.bluez.Error.AlreadyExists`. So pairing, bonding and the encrypted ACL link work through the UART HCI path on m12b. Not tested: audio profiles (the A5 has no audio driver yet), file transfer, reconnect after reboot,
the Phosh Bluetooth switch. The pairing keys live in `/var/lib/bluetooth` on SYSTEM.

## 68. Bluetooth packaged for the rootfs build (2026-11-02), build NOT run

- Device package `device-samsung-a5y17lte` 3-r11: depends `linux-firmware-qca` and `bluez`; the openrc subpackage depends `bluez-openrc`, installs `a5y17lte-btfw.initd` as `/etc/init.d/a5y17lte-btfw`; the post-install and
  post-upgrade scripts add `bluetooth` and `a5y17lte-btfw` to the default runlevel; `build-pmos.sh` also checks those two services are in the image's default runlevel (the same ordering trap as the others).
- Kernel package `linux-postmarketos-exynos7880` 7-r5: lists patches 0012-0016 (battery and charger; `build-pmos.sh` refuses to run when a patch is missing from the APKBUILD, so the previous 7-r4 could not be built any more). Its kernel `.config` (RFKILL, BT, SERIAL_SAMSUNG,
  battery) and the DT (UART, regulator-boot-on) come from the same files as the boot image, so the packaged `cfg80211.ko` is the rfkill one (sha `62f40ac2…187b23`, to be verified in the built image).
- Not done: the `./build-pmos.sh` run itself (needs sudo, long), so nothing is built or flashed. The package DT does not switch the display driver on (`&decon` is only added by `DECON=1` in build-mainline.sh), the same as before.
  Pending for the rootfs rebuild: the CMA modules for the display driver, the hand-installed extras still on the phone (python tools, etc.), brightness persistence.

## 69. Rootfs rebuilt with Bluetooth (2026-11-02), built and checked on the PC only, NOT written to the phone

`./build-pmos.sh` (sudo, ~9 min: kernel package 7-r5 cross-built in the chroot, device package 3-r11) produced `build/pmos/samsung-a5y17lte-root.img`, 1781530624 B, sha256 `b9a0598e…4b355`, e2fsck clean (22932 files, 370063/434944 blocks).
- In the image (debugfs): default runlevel has `bluetooth`, `a5y17lte-btfw`, `a5y17lte-keyled`, `a5y17lte-usbnet`; `/lib/firmware/qca` has `rampatch_00230302.bin.zst` and `nvm_00230302.bin.zst`; `/usr/lib/bluetooth/bluetoothd`, `/usr/bin/bluetoothctl`, `/etc/init.d/a5y17lte-btfw` exist.
- The packaged modules (`/usr/lib/modules/7.2.0-a5y17lte`) are NOT byte-identical to `build/modules` of the boot-image build (cfg80211 616584 B vs 650096 B, mac80211 856728 vs 908088, different sha256): same input `.config`
  (the pmaports copy equals `upstream/linux/.config`), same vermagic `7.2.0-a5y17lte SMP preempt aarch64`, no CONFIG_MODVERSIONS, but the pmOS chroot compiler/flags differ from the host build. Struct layouts follow the config, so they
  should load (earlier rootfs images used the same arrangement and Wi-Fi worked), but it is unproven for this image.
- **What a rootfs write would wipe:** everything on SYSTEM that is not in the image: the saved Wi-Fi connection (NetworkManager), the Bluetooth pairing in `/var/lib/bluetooth`, the user's home, hand-installed extras (python tools, the m12 `cfg80211.ko` swap), `rc-update` changes, settings. After a write the Wi-Fi password has to be entered again in Phosh and the A55 re-paired.
  Writing it is a SYSTEM write: needs Jimmy's OK, TWRP, a pull-back compare on the PC, then growing the filesystem to 4.6G with ext4-grow (EVIDENCE 25) and a reboot test, as for EVIDENCE 33/39.

## 70. Sensors: what the board has and what is missing (2026-11-02, investigation only, no code)

From the project's vendor DT reference (`upstream/k7880`, `exynos7880-a5y17lte_eur_open_05.dts`); the vendor sensor-hub driver is not in that clone (it only has `include/linux/ssp_platformdata.h`).
- **One sensor hub MCU, no individual sensor chips on the AP buses:** `spi_2: spi@13930000` ("SENSORHUB", pins `spi2_mosi_sck_ssn` + `spi2_miso` = gpc4-2, gpc5-0, gpc5-1, chip select gpc4-3 as a GPIO) with `STM32F@0`
  (`compatible "ssp,STM32F"`, SPI mode 3 (cpol+cpha), max 8 MHz). Control lines: reset gpf4-2 (`ssp,rst-gpio`, active-high flag), boot0 gpd2-0 (`ssp,boot0-gpio`), `ap_int` gpd1-5 (AP to MCU), `mcu_int1` gpa0-7 and
  `mcu_int2` gpa2-5 (MCU to AP interrupts); there is also a pin group `ssp_mcu_resp` on gpd1-6 (rev 0.1). Board data: accelerometer position 5, magnetometer position 7, `ssp-acc-type 1`, `ssp-mag-type 1`, `ssp-pressure-type 1`,
  `ssp-glass-type 0`, proximity thresholds (hi 55, low 40, detect hi 250, detect low 130), AP rev 1. So there are accelerometer, magnetometer (compass), proximity and (type flags) pressure, possibly light and gyro, all behind the MCU.
- **Firmware:** the original SYSTEM backup has no sensor-hub firmware file in `/etc/firmware`, `/vendor/firmware`, `/system/etc/firmware`; Samsung usually builds the MCU firmware into the kernel (`firmware/` of the vendor tree) and the AP flashes it
  over the bootloader when the version differs, so the MCU most likely already holds a working firmware in its own flash and starts it on reset (BOOT0 low). Not verified.
- **Mainline has nothing for it:** no SSP/sensor-hub driver, and our DT has no SPI controller node yet (the Exynos 7870 SPI driver `spi-s3c64xx` exists; the PERI clocks for it are the same unsolved CMU_PERI question as the UARTs, EVIDENCE 63).
- **What is needed:** (1) the hub's message protocol (framing, instruction codes, sensor enable/read, interrupt handling, which only the vendor `ssp` driver documents), (2) an SPI node with fixed clocks like the UART one, (3) an IIO driver (accelerometer/magnetometer/proximity/light) or an iio-sensor-proxy feed for Phosh auto-rotate and proximity.
- **Blocked on a permission:** reading the vendor sensor-hub driver (Timeshift copy, `drivers/sensorhub/...` or `drivers/sensors/ssp`) is not covered by what Jimmy allowed so far; without it only blind probing of the MCU is possible (reset it, clock bytes on SPI mode 3, see what comes back).

## 71. Sensor hub protocol, read from the vendor driver (2026-11-02, read-only, nothing copied, no code written)

Jimmy allowed reading the vendor sensor-hub driver read-only (Timeshift copy, `drivers/sensorhub/stm32/`: `ssp_spi.c`, `ssp.h`, `ssp_data.c`, `ssp_dev.c`, `ssp_sensorlist.h`; the older `brcm/` variant is for another board). Notes in my own words:
- **Firmware:** the MCU firmware is a file in the vendor tree's `firmware/` (`ssp_stmf410_a2017.fw.ihex`, i.e. an STM32F410); the AP only reflashes it when the revision differs (bootloader mode via boot0 + reset). Normal operation: BOOT0 low, pulse reset
  (reset low ~1 ms, then high), wait ~500 ms. So with the firmware already in the MCU's flash nothing needs downloading; if it is blank or too old, a flash tool would be needed (not planned).
- **Wires:** SPI2 (mode 3, 8 MHz max) with chip select as a GPIO (gpc4-3); pins MOSI/SCK/CS gpc4-2, gpc4-3, gpc5-1 and MISO gpc5-0, pin function 3. Handshake lines: `ap_int` gpd1-5 (output, AP asks), `mcu_int2` gpa2-5 (MCU busy/ready level, input),
  `mcu_int1` gpa0-7 (MCU data-ready interrupt, falling edge, input), reset gpf4-2 (output), boot0 gpd2-0 (output, 0).
- **AP to MCU message:** a 9-byte header, little endian, packed: `cmd` (1 byte), `length` (u16), `options` (u16), `data` (u32). Sending: pull `ap_int` low, wait until `mcu_int2` is low (it polls up to ~1.5 s), write the 9 bytes, raise `ap_int`, wait for `mcu_int2` high again,
  then the payload phase happens when the MCU interrupts: on `mcu_int1` falling, the AP reads 4 bytes = `options` (u16) and `length` (u16). The low 2 bits of `options` are the type: 0 AP2HUB_READ (AP then reads `length` bytes: the answer), 1 AP2HUB_WRITE
  (AP then writes the payload), 2 HUB2AP_WRITE (the MCU pushes a data frame of `length` bytes that the AP reads and parses). Options bit 2 (AP2HUB_RETURN, value 4) means "after writing, read one result byte". A reply is matched to the pending request by equal `options`.
- **Commands (cmd byte):** WHOAMI 0x0f (read 1 byte; the MCU answers 0x55, the driver retries twice, 5 ms apart); sensor scan 0xf4 (read 8 bytes: bitmask of present sensors, bit n = sensor type n); firmware revision 0xf0; sensor formation 0xf1;
  proximity thresholds 0xf2; light coefficients 0x49; set time 0xfe, get time 0xff; flush 0xdd, batch count 0xdf; AP state (sleep 0xd2, resume 0xd3, ...). Sensor control: add sensor 0xa1, remove 0xa2, change delay 0xa4; their payload is
  `[sensor type][delay ms u32][batch latency u32][batch flags u8]` (length 10 with the type byte), written with options AP2HUB_WRITE.
- **Sensor type numbers (Android numbers):** accelerometer 1, magnetic field 2, gyroscope 4, light 5, pressure 6, proximity 8, gravity 9, ..., uncalibrated magnetic 14, game rotation 15, uncalibrated gyro 16, significant motion 17, step detector 18, step counter 19,
  tilt 22, pick-up gesture 25, Samsung private ones (light CCT, ...) above. Report sizes: accelerometer 6 bytes (3 x s16), magnetic 7, gyro 6, light 4 (8 for CCT), proximity 1 (+1), pressure 6/14.
- **Data frame from the MCU (HUB2AP_WRITE payload):** a sequence of items, each starting with an instruction byte: 0x37 sensor data (then `type` byte, `count` u16, then `count` x [sample data, 4-byte timestamp delta in microseconds]), 0x01 library data, 0x03 debug text,
  0x04 big data, 0x05 meta data (2 bytes: what, sensor), 0x06 time sync request, 0x07 MCU reset notice (the AP then re-initializes: scan, positions, thresholds).
- **Start-up order in the vendor driver:** GPIOs, IRQ on `mcu_int1` (falling, threaded), reset pulse + 500 ms, check the bootloader/firmware state, WHOAMI, sensor position (accel/mag position values from the DT), sensor scan, magnetometer init, light coefficients, firmware revision;
  then enable sensors by adding them with a delay. Batching, big data, libraries (gesture, calibration) are optional.
- **What mainline needs:** (1) `CONFIG_SPI_S3C64XX` with an `exynos7870`-style SPI node for 0x13930000 (SPI2) with fixed clocks like the UARTs (EVIDENCE 63; the rate has to be measured from CMU_CCORE/CMU_PERI), (2) an `iio`/input driver doing the protocol above.
  A quick first step needs no driver: a `spidev` node plus a userspace probe (python + libgpiod, as for the panel) doing reset, handshake and WHOAMI; if the MCU answers 0x55 and the scan mask lists accelerometer/magnetometer/proximity, a kernel driver is straightforward.

## 72. SPI2 clock measured, m13a and the first sensor-hub probe built (2026-11-02), NOT flashed, untested

- **SPI2 (SPI_SENSORHUB) clock, read on the phone via /dev/mem (read only):** CMU_CCORE (0x10680000) `CLK_CON_MUX_CLKCMU_PERI_SPI_SENSORHUB` (+0x2c0) = 0x00200000 (select bit 12 = 0 = BUS_PLL/2 = 799.5 MHz, gate bit 21),
  `..DIV..` (+0x4c0) = 9 (6-bit field, /10), `..ENABLE..` (+0x8c0) = 1: the SPI source clock is **79.95 MHz**. The PERI-side gate was not looked up (S-Boot left the block usable for the UART case).
- **m13a** (`DECON=1 MILESTONE=m13a ./build-mainline.sh`, sha256 `fca3f4a7…ccf7bca`, 16097296 B): on top of m12b, `exynos7880.dtsi` has two TEMPORARY fixed clocks (79.95 MHz) and `spi_2: spi@13930000`
  (`samsung,exynos7-spi`, which the binding marks deprecated but the driver still matches; SPI 455, PIO only, no DMA node), the board DT enables it with pins (MOSI/SCK gpc4-2, gpc5-1 and MISO gpc5-0 function 3, chip select gpc4-3 as a
  GPIO via `cs-gpios`) and a `sensorhub@0` child (`rohm,dh2228fv` as the stand-in compatible so spidev binds; mode 3, 4 MHz). Config: `SPI`, `SPI_S3C64XX`, `SPI_SPIDEV` built in. The 11-module rootfs set is bit-identical to m12b's, so no module change is needed.
- **Probe tool** `mainline/tools/sensorhub-probe.c` (static aarch64, built with `upstream/userspace/bin/aarch64-musl-cc -static`, no library, not in git as a binary): GPIO character device v2 + spidev; `sensorhub-probe reset` pulses reset with boot0 low,
  waits 500 ms, then sends WHOAMI (0x0f, expects 0x55), the sensor scan (0xf4, 8 byte mask) and the firmware revision (0xf0), printing the handshake levels (mcu_int1/mcu_int2), every message header and any frame the MCU pushes. It only writes the SPI
  headers and the five GPIOs (reset gpf4-2, boot0 gpd2-0, ap_int gpd1-5 outputs; mcu_int1 gpa0-7, mcu_int2 gpa2-5 inputs); the binary is pushed to the phone's RAM (/tmp) only.
- **Test plan:** flash m13a (Jimmy's OK, TWRP), boot, check `ls /dev/spidev0.0` and dmesg for the SPI driver, push the probe, run it once without and once with `reset`. If WHOAMI answers 0x55 the transport is right.
  Risks: the MCU may be silent without the AP's full start-up (an MCU reset notice, then the AP initialization), the handshake polarity may differ from my reading, and a wrong GPIO pull could confuse the MCU (it recovers with a reset).

## 73. m13a SPI probe failed: missing alias; m13b (2026-11-02)

m13a (sha256 `fca3f4a7…ccf7bca`) was flashed and read back, booted on Wi-Fi: `s3c64xx-spi 13930000.spi: error -19: Failed to get alias id`, so no SPI bus and no `/dev/spidev*`. The driver takes its bus number from an `aliases` entry.
- Fix in `exynos7880.dtsi`: `spi2 = &spi_2;` (the device is then `/dev/spidev2.0`; the probe tool now opens that path). m13b: `DECON=1 MILESTONE=m13b ./build-mainline.sh`, sha256 `f5783a93…dd1264`, 16097296 B, same module set as m12b/m13a.
- The probe binary was already pushed to the phone's /tmp (RAM); it has to be pushed again for the new path.

## 74. Sensor hub: first contact, the MCU answers the handshake but not the first request (2026-11-02)

m13b (sha256 `f5783a93…dd1264`) flashed and read back, booted on Wi-Fi: `spi spi2.0` probes, `/dev/spidev2.0` exists. `sensorhub-probe` (static, pushed to the phone's /tmp; `pulse` and `reset` modes, env `SPI_MODE`, `SPI_HZ`, `WATCH_MS`):
- GPIOs: all five lines request fine (the gpiochips are labelled by bank name, numbering goes beyond 16). Idle levels: mcu_int1 = 1, mcu_int2 = 1.
- **Pulling `ap_int` (gpd1-5) low makes `mcu_int2` (gpa2-5) go low** in about 20 ms, so the MCU is alive and watches the line (this only worked when the MCU had been woken by a first pulse; right after a fresh boot of the phone it "never went low" in the first run).
- After sending the 9-byte WHOAMI header and raising `ap_int`, `mcu_int2` goes high again as in the vendor sequence, but `mcu_int1` never falls: no answer within 1 s, and no line change in 4 s afterwards (modes 3 and the others, 1 and 8 MHz).
- **The MCU's own messages do reach us:** once `mcu_int1` was low and a 4-byte read gave `03 00 01 00` = options 3 (AP2HUB_READY) with length 1, a valid header (the 1-byte payload was not read, which then
  desynchronised the next reads). After a reset pulse (`reset`: reset low 2 ms, 500 ms or 3 s wait) `mcu_int1` goes low and the first 4 bytes read `00 00 00 c0`, which is the same message shifted by two bits (3 << 30), so the very first
  read after the MCU starts is misaligned (or is something else, e.g. bootloader traffic).
- Unresolved: whether the header reaches the MCU at all (MOSI/SCK mapping, PIO and the controller's byte swap mode, chip select timing), whether the MCU runs the application or a bootloader (the vendor driver checks this before WHOAMI, and flashes
  the firmware when the version differs), and whether it needs a different start-up (e.g. AP2HUB_READY handling, time sync). Next experiments: scope-free checks of MOSI with a loopback of the SPI controller, reading the bootloader state (STM32 system bootloader answers 0x79 to 0x7f on UART/SPI?), and the vendor `check_fwbl`/`ssp_firmware.c` logic (allowed to read).
The probe tool changes (drain, pulse mode, env overrides, `/dev/spidev2.0`, chip scan up to 64) are in `mainline/tools/sensorhub-probe.c`.

## 75. Sensor hub: vendor SPI modes found, still no clean data (2026-11-02)

Read from the vendor `ssp_firmware.c` / `ssp_dev.c` (allowed, read-only): `check_fwbl` is not a separate bootloader test, it just asks the firmware revision with the normal protocol (cmd 0xf0) and compares it with the expected 18011800 (invalid values
99999 / 0xffffff mean "download needed"). The SPI settings differ by phase: **application = SPI mode 1, 4.8 MHz** (`NORM_SPI_HZ`; the DT's cpol+cpha = mode 3 is overridden by the driver), **STM32 system bootloader = mode 0, 4.8 MHz**, entered with boot0 high, reset low ~1 ms,
reset high, boot0 low again after 1 ms, 30 ms wait, then sync byte 0x5a and polling with 0x00 until 0x79 (ACK) or 0x1f (NACK).
- `sensorhub-probe` now defaults to mode 1 / 4.8 MHz and has a `boot` mode for the bootloader handshake (non-destructive, then restarts the application). Results on m13b:
  - mode 1, from a clean reset: the first header reads `01 00 00 80`, WHOAMI "answers" `2a aa aa aa ...`, the scan `3b 20 a7 f9`, then `mcu_int2` stops going low: junk patterns, no protocol.
  - bootloader handshake: `d2` once, then `3c 3c 3c ...` for 255 polls, never 0x79/0x1f.
  - The pinctrl debugfs shows the pins claimed by the SPI function (gpc4-2/gpc5-1 `spi2-bus-pins`, gpc5-0 `spi2-miso-pins`, gpc4-3 `spi2-cs-pins`); no SPI timeouts in dmesg, so the controller shifts bytes.
- So far: the MCU reacts to `ap_int` (mcu_int2 follows it, so the application is running and powered) and sent one plausible AP2HUB_READY header once, but every other read looks like a floating or mis-sampled MISO line. Suspects, in this order: MOSI/SCK vs MISO pad configuration
  or pull (the vendor MISO pad has pull-down in sleep, pud 0 active), the SPI controller's data sampling (feedback clock delay, the `swap-mode` and DMA mode of the vendor DT, `spi-src-clk`), the chip-select timing (the vendor driver uses a GPIO CS with the controller in manual mode),
  a missing MCU supply or pull-up that S-Boot does not set, and a protocol step I have not seen (time sync / reset notice). Needs a logic analyser or the MCU's reaction to a known pattern to go further; blind probing is slow.

## 76. Packaged rootfs written to SYSTEM from TWRP (2026-11-03), NOT yet booted

With Jimmy's OK (phone in TWRP, battery 99 %, SYSTEM not mounted): `build/pmos/samsung-a5y17lte-root.img` (1781530624 B, sha256 `b9a0598e…4b355`, device package 3-r11, kernel package 7-r5, EVIDENCE 68/69)
streamed with `adb exec-in "dd of=<by-name>/SYSTEM bs=4M conv=fsync"` (8 min 25 s), then the first 1781530624 B pulled back with `adb exec-out dd` (slower than the write, over 10 minutes).
- **Pull-back sha256 `f0357b79…e14d4a0` differs from the image's**, but the difference is confined to the last 240 blocks (4 KiB blocks 434704 to 434943, 918261 differing bytes): everything before byte 1780547584 is identical (`cmp -n`), the image's last 240 blocks are all zero
  and `debugfs testb` says all 240 are "not in use" in the image, so what the partition holds there is stale data from the previous SYSTEM contents (the zero tail was not written over it, as already seen in EVIDENCE 33). `e2fsck -fn` on the pull-back is clean (22932 files, 370063/434944 blocks, same as the image).
  So the write is good for everything the filesystem uses.
- Not done yet (Jimmy wants to watch the first boot): reboot into the new System, grow the filesystem to the full partition with `ext4-grow` (EVIDENCE 25), reboot test, enter the Wi-Fi password in Phosh again and re-pair the A55. BOOT is m13b (sensor-hub SPI test image; the packaged rootfs has the same 11 modules). The phone was left in TWRP.
- Fallbacks if the new System does not come up: write `~/a5-backup/SYSTEM-p19-pmos-m5c.img` back the same way (console-only M5c rootfs), or rebuild with `./build-pmos.sh`.

## 77. Packaged rootfs booted, grown and reboot-tested (2026-11-07)

The rootfs of EVIDENCE 76 booted on m13b (BOOT unchanged) with Jimmy watching: Nura edge, kernel 7.2.0-a5y17lte, `/` 1.6G at 91 % at first (the image is 1.78 GB). The SSH host keys are new, so the PC's stale `known_hosts` entries for the phone's two addresses were removed.
- `ext4-grow / 1241088` (static binary pushed to /tmp, RAM only): "now 411846 blocks, growing to 1241088", `resizing filesystem from 434944 to 1241088 blocks`, `df`: 4.6G, 1.3G used, 3.0G free (31 %).
- Checks before the reboot: services `a5y17lte-usbnet`, `a5y17lte-btfw`, `a5y17lte-keyled`, `bluetooth`, `greetd`, `sshd` started; hci0 set up by the btfw service (`QCA setup on UART is completed` at 22 s); `/dev/rfkill` lists phy0 and hci0, both unblocked; the packaged
  `cfg80211.ko`/`mac80211.ko` (not byte-identical to the boot-image build, EVIDENCE 69) load and Wi-Fi works; Phosh running, backlight `exynos7880-decon` present.
- **`sudo reboot` test passed:** the phone came back, `/` still 4.6G, Wi-Fi reconnected by itself, `bluetooth` and `a5y17lte-btfw` started on their own; the first Bluetooth setup at 0.77 s still fails for lack of firmware (the rootfs is not mounted yet) and the service redoes it at ~21.7 s (completed).
- The A55 pairing is gone, as expected (new SYSTEM): re-pairing is still to do. The packaged rootfs is now the base on SYSTEM; the earlier hand-installed extras (python tools, brightness helper files, the cfg80211 swap) are not on it unless they are in the packages.

## 78. Audio: survey (2026-11-07, investigation only, no code, nothing flashed)

From the vendor DT reference (`upstream/k7880`, `exynos7880-a5y17lte_common.dtsi`) and our tree:
- **Codec:** `cod3026x@04` (`codec,cod3026x`, 10-bit I2C address 0x04) on the same HS-I2C bus as the PMIC S2MPU05 (0x66; on this board that is the bit-banged bus gpm0-0/1 we already use), supply `ldo25_reg`, interrupt gpa0-4 (`cod3026_irq`),
  headset detection through the SoC ADC channel 2 (`io-channels = <&exynos_adc 2>`, button zones: send/end 226 (range 0-217), google 582, volume up 115, volume down 114), mic bias settings, water-detect thresholds.
- **SoC side:** `i2s0` at 0x148a0000 (primary/secondary, codec), `i2s1` at 0x148b0000 ("AMP for AP"), `s1402x@14880000` (the audio subsystem block with the pin states for the codec/PMIC bus `i2s_pmic_bus` gpz1-0..4, the amp bus `i2s_amp_bus` gpz1-5, BT and FM buses),
  "dummy" DAIs for the CP (modem), BT and FM paths, and `eax` (Samsung's offload engine); the sound card is Samsung's `samsung,universal7880-cod3026x` machine driver. The DT shows no separate speaker-amp chip, so the speaker driver is probably inside the codec (to confirm).
- **Mainline:** `sound/soc/samsung/i2s.c` already handles `samsung,exynos7-i2s` and `samsung,exynos7-i2s1`; there is no `cod3026x` codec driver, no 7870/7880 sound machine/audio-subsystem driver, and our kernel has `CONFIG_SND` off (the phone has no `/proc/asound`). The audio clocks come from CMU_AUD (not described yet, the same
  fixed-clock approach as for the UART and SPI would do for a first test, rates from the vendor pwrcal in `upstream/k7880`).
- **What it needs:** (1) an I2C probe of the codec at 10-bit address 0x04 on the gpm0 bus to see whether it answers and what its ID register says (read-only), (2) its register map and the speaker/headphone/mic paths (only the vendor codec driver documents them),
  (3) the i2s/audio-subsystem bring-up (clocks, `s1402x`, DMA), (4) a DT sound card (simple-audio-card or a small machine driver) and ALSA mixer paths for PipeWire.
- **Blocked on a permission:** reading the vendor audio sources (Timeshift copy: `sound/soc/codecs/cod3026x*`, `sound/soc/samsung/` machine driver and the `s1402x`/audio-subsystem pieces) is not covered by what Jimmy allowed so far.
- **Meanwhile, no codec needed:** the phone's Bluetooth (EVIDENCE 64-77) can carry audio to a Bluetooth speaker or headset (A2DP) through PipeWire/WirePlumber, which are installed (`pipewire`, `wireplumber`, `pulseaudio-bluez`); needs a speaker to test with.

## 79. Bluetooth audio (A2DP) with the JBL T3: connected, but PipeWire creates no sink yet (2026-11-07)

Jimmy's JBL T3 (headset/speaker) is paired and connected at the BlueZ level (UUIDs: A2DP sink, AVRCP, HFP/HSP); BlueZ shows a `MediaTransport1` for it (A2DP is negotiated).
- **Missing packages on the packaged rootfs** (EVIDENCE 76/77): `pipewire-spa-bluez` (no `/usr/lib/spa-0.2/bluez5`) and `pipewire-pulse`. Installed on the phone with `apk add pipewire-spa-bluez pipewire-pulse` (a SYSTEM write, with Jimmy's OK).
  That left the family mixed (1.6.11 daemon/plugins against `pipewire-libs` 1.6.9: `pipewire --version`: "compiled with 1.6.11, linked with 1.6.9"), so `apk upgrade pipewire-libs pipewire-spa-libcamera pipewire-webrtc` (also with Jimmy's OK) brought everything to 1.6.11
  (libcamera 99990.8.0 pulled in). Both packages have to go into the device package's `depends` (not done yet).
- **WirePlumber without logind:** `support.logind` is missing from this WirePlumber build (`Failed to locate module libwireplumber-module-logind`), so `monitor.bluez.seat-monitoring` was skipped. A fragment `wireplumber.profiles = { main = { support.logind = disabled
  monitor.bluez.seat-monitoring = disabled } }` removes the skip (tested from RAM only: a copy of `/usr/share/wireplumber` in `/tmp/wpconf` plus the fragment, WirePlumber started by hand with `WIREPLUMBER_CONFIG_DIR`; PipeWire, WirePlumber and `pipewire-pulse` were started by hand from ssh with the session's D-Bus address).
- **Where it stops:** the BlueZ SPA plugin loads all codecs, registers the A2DP endpoints and creates its two device objects (the A55 and the JBL), but each logs `set_initial_profile: initial profile off` and `remove nodes`; no node appears, `wpctl status` has no audio device,
  `pactl list short cards/sinks` is empty. Other messages: `socket(SEQPACKET, SCO): Protocol not supported` (the kernel has no SCO, only needed for HFP call audio) and `RegisterProfile() failed: org.bluez.Error.NotPermitted` (HFP/HSP native backend), RTKit unavailable (harmless).
- **Open:** why no profile gets selected (a WirePlumber policy/profile hook not running, or the device never exported to the PipeWire registry); `pw-cli`/`pw-dump` are not installed (`pipewire-tools`), which would show the objects. Next tries: install `pipewire-tools`, set the profile by hand with `wpctl set-profile`, look at the `device`/`policy` components in WirePlumber's debug log.

## 80. Audio: what the vendor sources say (2026-11-07, read-only, nothing copied, no code)

Jimmy allowed reading the vendor audio sources (the 2026-09-05 Timeshift snapshot has been rotated away; the same tree was read from the 2026-11-05 snapshot of the Timeshift copy, never from the live `~/hadk`). Files: `sound/soc/codecs/cod3026x.[ch]`,
`exynos-audmixer.c` / `-regs.h`, `sound/soc/samsung/universal7880-cod3026.c`, `lpass-exynos7880.c`, `lpass.[ch]`. My notes:
- **Signal path (playback):** memory -> DMA -> I2S0 (0x148a0000, the SoC's I2S block) -> **audio mixer "s1402x" (`exynos-audmixer`, 0x14880000, a plain MMIO block, 32-bit registers on a stride of 4: 0x00 soft reset, 0x01-0x09 input controls for three
  inputs (AP I2S, CP/modem, BT/FM), 0x0a-0x0f HQ/slot/digital enable, 0x10-0x11 digital mixers, 0x16-0x17 output muxes, 0x18-0x1a amp controls, 0x68-0x72 ALC)** -> the codec's I2S port. The mixer sits between the SoC I2S and the codec, so even plain playback has to configure it
  (the machine driver calls its DAI "set_bclk_ratio" and master/slave format). The "i2s1 / AMP for AP" link goes through the same mixer.
- **Machine driver (`universal7880-cod3026`):** the codec is the I2S **slave** (`CBS_CFS`, standard I2S format, normal bit/frame clock); the SoC I2S block generates the codec's master clock (`SAMSUNG_I2S_CDCLK` as an output, rfs = 512 x fs at 48 kHz, 128 x fs at 192 kHz),
  bit clock ratio 32 x fs (64 x at 192 kHz), clock root selection `RCLKSRC_1`. Several links: AP primary/secondary, voice call (CP), BT, FM, AMP.
- **Audio subsystem ("LPASS", `lpass-exynos7880`):** sits in the DISPAUD clock block (the same one that has the DECON clock `dispaud_decon`): `fout_aud_pll` set to **98.304 MHz**, `dout_sclk_mi2s` set to ~110 MHz, plus gates; software reset bits (in the DISPAUD config register) for the I2S, mixer, AMP and DMA blocks that are toggled
  after the block is powered; the PMU pad-retention for the audio pads is released (`GPIO_MODE_AUD`/`PAD_RETENTION_AUD`) and `AUD_PATH_CFG` selects BT or FM on the shared mux. Runtime PM turns the whole block on and off; an offload path uses the internal audio SRAM and a CA5
  core ("Seiren"), which is optional and not needed for plain DMA playback.
- **Codec (`cod3026x`, regmap I2C 8-bit registers, 8-bit values, 10-bit slave address 0x04):** registers: 0x01-0x0d IRQ pending/mask/status, 0x10-0x1c power-down and reference (PD_REF, PD_AD1/2, PD_DA1/2/3, auto power, SV_HP, ZCD),
  0x20-0x26 ADC volume/mix, 0x30-0x38 analogue output: headphone volumes L/R (0x30/0x31), earpiece/speaker volume (0x32), controls EP/HP/SPK (0x33-0x35), DA mixers (0x36/0x37), 0x40-0x46 digital power, I2S format (0x41), ADC and DMIC, 0x50-0x59 DAC, DAC volumes (0x51/0x52), DNC.
  There is **no chip-ID register**; the driver trims analogue offsets from an OTP block of the chip (it reads the OTP area at start and rewrites the offsets to `0xd4`/`0xd5` etc. before enabling an output). Speaker sequence (`spkdrv_ev`): write `0xdd` = 0x82, mute the speaker mixer, set the
  speaker PGA gain to zero, enable auto power for the speaker (`0x17`), enable the speaker mixer, wait 135 ms, then restore the gain; headphone and earpiece have similar sequences with 6-180 ms waits. Supply is `vdd` = the PMIC's LDO25; interrupt on gpa0-4 for jack detection; headset detection by ADC (SoC ADC channel 2).
  The DT shows no separate speaker-amplifier chip, so the **speaker is driven by the codec** itself (class-D "SPK").
- **What a mainline bring-up needs, in order:** (1) enable LDO25 (S2MPU05 node on our PMIC bus) and find the codec on the I2C bus at 10-bit address 0x04 (read-only check); (2) DT nodes + `CONFIG_SND_SOC`: the SoC I2S (mainline's `samsung,exynos7-i2s` driver, with its own differences from Samsung's
  `i2s.c`), PDMA (the DMA controller is not in our DT yet), fixed clocks for the audio PLL/MI2S clock (98.304 MHz / 110 MHz, DISPAUD gates are on or have to be opened) and the reset/pad-retention handling; (3) a new small driver for the audio mixer (regmap-mmio, a DAI with the slot/rate controls); (4) a new `cod3026x` codec driver
  (speaker/headphone/earpiece playback first, jack and mic later); (5) a DT sound card or a small machine driver and ALSA UCM/mixer paths for PipeWire. Each step can be tested on its own; (1) can start now.

## 81. Audio: the COD3026x codec answers on the PMIC bus (2026-11-07, read-only)

`mainline/tools/i2c10-read.c` (static aarch64, `/dev/i2c-N` with `I2C_RDWR`, write register + repeated start + read, never writes; binary in the phone's /tmp only) on m13b with the packaged rootfs, nothing flashed:
- **The vendor DT's "ten-bit-address" does not mean real 10-bit addressing.** With a real 10-bit address 0x04 (`I2C_M_TEN`) every read returns ENXIO (no ACK) although the adapter supports 10-bit; with a **plain 7-bit address 0x04** (`I2C_SLAVE_FORCE`, a reserved address the kernel only accepts when forced)
  on `i2c-1` (the bit-banged PMIC bus gpm0-0/1, the same bus as the S2MPU05 at 0x66, which carries the same flag in the vendor DT and works with 7-bit 0x66) the codec answers. LDO25 (`vdd_ldo25`, always-on/boot-on in the vendor DT) is evidently on already (S-Boot), so no regulator work is needed for this probe.
- Register snapshot after boot (hex register=value, nothing playing): 06=80 07=c0 08=c0 09=ff 0a=ff | 0b..0d (status)=00 | 10..17 (power-down/auto power)=00 18=50 19=00 1a=30 1b=4b 1c=04 | 20=54 21=54 22=54 23=00 24=00 25=0a 26=05 | 30=04 31=04 32=03 33=38 34=70 35=41 36=00 37=00 38=05 |
  40=59 41=a8 42=0c 43=18 44=18 45=00 46=14 | 50=00 51=18 52=18 53=00 54=01 55=18 56=66 57=8b 58=04 59=08 | 76=22. The values are plausible (power-down registers all 0, volume registers at their defaults, I2S format register 0x41 = 0xa8) and stable between reads, so this is the real chip. The IRQ pending registers 0x01-0x05 were not read.
- So the DT for the codec node needs `reg = <0x04>` with plain 7-bit addressing (the kernel refuses to bind a client at a reserved address through DT/i2c core: `i2c_check_addr`/`i2c_check_7bit_addr_validity_strict` blocks 0x00-0x07 for `i2c_new_client_device`, so the driver may have to be bound through a platform/regmap path or the PMIC bus
  registered with `I2C_CLIENT_...`; to be checked when the driver is written).

## 82. Audio subsystem: clocks and state S-Boot leaves (2026-11-07, read-only on the phone, nothing flashed)

Registers from the vendor pwrcal tables (`upstream/k7880`, `S5E7880-cmusfr.h`; CMU_DISPAUD at 0x148d0000, PMU at 0x106b0000, audio SFR/"lpass" region = SYSREG_DISPAUD at 0x148f0000), read with the mmap-based reader (single reads; some SYSREG offsets such as 0x148f0200 and 0x148f1004 are not implemented and kill the reader with SIGBUS):
- **AUD_PLL is already running at 98.304 MHz:** `AUD_PLL_CON0` (+0x1c0) = 0xa01e0103 (enable, locked; M = 30, P = 1, S = 3), `CON1` (+0x1c4) = 0x3f55 (K = 16213): (30 + 16213/65536) x 26 MHz / (1 x 2^3) = 98.304 MHz, exactly the vendor's 48 kHz x 2048. `MUX_AUD_PLL` (+0x204) = 0x00201000.
- **MI2S source clock:** `MUX_CLK_DISPAUD_MI2S` (+0x234) = 0x00200000 (select bit 12 = 0 = AUD_PLL, the alternative is an external AUDIOCDCLK0 pad), `DIV_CLK_DISPAUD_MI2S` (+0x40c) = 0 (divide by 1), so the I2S root clock is 98.304 MHz (the vendor driver re-programs it to ~110 MHz when it opens a stream; 98.304 MHz is the right base for 48 kHz audio).
  Gates are open: `ENABLE_CLK_DISPAUD_MI2S` = 3, `..MIXER` = 1, mixer clocks AP/BT/CP/FM (+0x834..0x840) = 1, BUS 0xd, APB 0xf (the display needs this block, so S-Boot leaves it on). `DIV_CLK_DISPAUD_APB` = 1, `DIV_..MIXER` = 1.
- **Pad retention:** PMU `GPIO_MODE_AUD_SYS_PWR_REG` (0x1340) = 0, `PAD_RETENTION_AUD_OPTION` (0x3028) = 0: the vendor driver sets bit 28 of 0x3028 and bit 0 of 0x1340 when it powers the block, so the I2S/audio pads are probably still held (a write is needed before I2S pins work; to test with the existing PMU poke tool).
- **Reset register:** `DISPAUD_CFG` = SFR region +0x1000 = 0 (bits: 0 mixer, 1 MI2S, 2 AMP, 3 ADMA software reset; the vendor driver sets/clears them to reset the blocks after power-on).
- **DMA for audio is not the main PDMA:** the I2S0 DMA channels belong to `adma@14890000`, an **ARM PL330** (`arm,pl330`, 4 channels, 16 requests, IRQ 73, microcode kept in the internal audio SRAM at 0x03002000, reset bit 3 of DISPAUD_CFG), which mainline's `dma-pl330` driver supports in principle.
  The vendor `i2s0` node (`samsung,i2s-v5`, 0x148a0000, SPI 69, dmas adma 0 tx / adma 2 rx, clocks "iis", "i2s_opclk0/1" = the MI2S gate and the divided I2S clock, internal "secondary" DAI `i2s-sec` on adma 1, RX SRAM 0x03000000 + 0x2000) differs from mainline's `samsung,exynos7-i2s`; a port of the register layout is expected.
- **Next steps (all small):** (1) release the PMU audio pad retention (a PMU write; reversible by reboot) and see whether the I2S pins respond; (2) DT nodes for `adma` (PL330), `i2s0`, the mixer and fixed clocks (98.304 MHz) in a test image, check that the PL330 and I2S probe; (3) write the mixer and codec drivers.

## 83. Audio pad retention write (2026-11-07, one PMU write, reversible by reboot)

`mainline/tools/pmu-aud-pad.c` (purpose-limited: can only read, or set bit 28 of PMU `PAD_RETENTION_AUD_OPTION` (0x106b3028) and bit 0 of `GPIO_MODE_AUD_SYS_PWR_REG` (0x106b1340), the two writes of the vendor `lpass_release_pad_reg`; the existing `pmu-poke` only accepts the INFORM scratch block, so it could not do this), run on the phone from /tmp with Jimmy's OK:
- before: 0x1340 = 0, 0x3028 = 0. After `release` (and again 2 s later): **0x1340 = 1 (stuck), 0x3028 = 0 (bit 28 did not stick)**. The system kept running normally (uptime 54 min, no errors from the write). dmesg only shows the `i2c-1: died at extended address code` lines from the earlier 10-bit probe attempts of EVIDENCE 81.
- Reading: bit 28 of 0x3028 behaves like a status/read-only or a write-1-when-powered bit (the vendor driver writes it only after the audio power domain `pd_dispaud` and the clocks are up), or the audio pad group is not held in the first place. The effect on the I2S pins cannot be seen from here (the audio pads gpz1-0..5 are not in our pinctrl DT, so no way to read their mux or level) — to be settled with a real I2S probe and a signal to look at, or with the pin DT.
- The 0x1340 bit stays set until the next reboot; nothing else was changed.

## 84. Audio DMA (ADMA PL330): reading it while its reset bit is set hangs the phone (2026-11-07)

Before building m14a I checked that the new audio blocks can be read without a bus fault (`/dev/mem`, single reads): the PL330 ID registers (0x14890fe0-0xffc) read 0, I2S0 (0x148a0000/04) read 0, the mixer (0x14880000/04) read 0x3 / 0xc. The PL330 reading zeros is normal for this implementation: the vendor DT forces
`arm,primecell-periphid = <0x341330>`, so the ID registers are not wired. Then I ran the vendor-style reset toggle on the ADMA by hand (set bit 3 of `DISPAUD_CFG`, 0x148f1000, read the PL330 ID registers, clear it): **the phone froze** (no ping, no SSH) as soon as the bit was set and the ADMA was read.
- Meaning: DISPAUD_CFG bit 3 = 1 is the ADMA in reset, and an access to an AXI/APB slave that is in reset does not fault, it hangs the bus. Bit 3 = 0 (the state S-Boot leaves) is out of reset, which is why the earlier reads worked.
- My mistake: reading the block inside the reset window. Rule from now on: never touch the bit (or read an audio block) while a reset is asserted; the vendor driver toggles the reset without reading in between.
- Recovery: force power off (Volume Down + Power), power on; nothing was written to eMMC by this (the ext4 journal covers the unclean shutdown). The `pmu-aud-pad` write of EVIDENCE 83 is also gone after the reboot.
- For the m14a DT this means: the PL330 node with the vendor's `arm,primecell-periphid` override is safe to probe in the S-Boot state (reset released, bit 3 = 0).
- **Aftermath (Jimmy):** Vol Down + Power went into download mode, Vol Down there rebooted but the phone hung at the Samsung logo; forced into TWRP and Reboot -> System brought it back. The next boot: ext4 `recovery complete`, 35 orphan inodes deleted, battery 66 % (3.98 V), Wi-Fi, USB and Bluetooth (hci0 setup completed) all fine. Same logo-hang pattern as EVIDENCE 58/60 after an unclean stop.

## 85. m14a built: audio DMA, I2S0 and audio pins in the DT (2026-11-07), NOT flashed, untested

`DECON=1 MILESTONE=m14a ./build-mainline.sh`, image `out/a5y17lte-mainline-m14a-boot.img`, 16429072 B, sha256 `7476f2e0…678766`. Changes on top of m13b:
- `exynos7880.dtsi`: alias `pinctrl2`, `pinctrl_dispaud` (pinctrl@148c0000, SPI 68; our pin driver patch 0002 already has the gpz0-gpz2 banks as controller 2), fixed clocks `clk_dispaud_apb` and `clk_dispaud_mi2s` (98.304 MHz, measured, EVIDENCE 82), `adma` (the audio PL330 at 0x14890000, SPI 73, 4 channels / 16 requests, `arm,primecell-periphid = <0x341330>`
  because its ID registers read 0), `i2s0` (0x148a0000, SPI 69, dmas adma 0 tx / adma 2 rx, `samsung,exynos7-i2s` as the nearest mainline match, disabled by default). `exynos7880-pinctrl.dtsi`: the gpz0/gpz1/gpz2 banks. `exynos7880-a5y17lte.dts`: pin groups `i2s_codec_bus` (gpz1-0..4, function 2, pull-down = vendor pud 1)
  and `i2s_amp_bus` (gpz1-5, function 2, pull-up = vendor pud 3, drive 2), and `&i2s0` enabled with them. (Samsung pud numbering: 0 none, 1 pull-down, 3 pull-up; my first build had pull-up/none swapped and was rebuilt before it was ever flashed.)
- Config (built in): `SOUND`, `SND`, `SND_SOC`, `SND_SOC_SAMSUNG`, `SND_SAMSUNG_I2S` (the symbol is not `SND_SOC_SAMSUNG_I2S`; the first build silently lacked it), `DMADEVICES`, `ARM_AMBA`, `PL330_DMA`. The module set the rootfs needs should not change (everything is built in), but the packaged modules are not byte-identical to this build anyway (EVIDENCE 69).
- Expected on the phone: `dma-pl330 14890000.dma-controller` and `samsung-i2s 148a0000.i2s` probe messages, a `/proc/asound` (empty: no card) and no hang. Risks: the I2S driver writes to a register layout it may not match, the pad retention (EVIDENCE 83) may block the I2S pins (not visible from here), the PL330 microcode is allocated from DRAM instead of the audio SRAM. Fallback: m13b.

## 86. m14a on the phone: the audio PL330 and I2S probe, but the DMA reports no peripherals (2026-11-07)

m14a (sha256 `7476f2e0…678766`) flashed from TWRP and read back, booted normally on the packaged rootfs (BOOT m13b -> m14a; no hang, no logo stall; Wi-Fi and USB up):
- `dma-pl330 14890000.dma-controller: Loaded driver for PL330 DMAC-341330` (the periph-id override works) with `DBUFF-1x1bytes Num_Chans-1 Num_Peri-0 Num_Events-1`; `/sys/class/dma/dma0chan0` is the only channel. The vendor DT says 4 channels and 16 requests, which the vendor kernel forces from `#dma-channels`/`#dma-requests`
  (the vendor pl330 driver is patched); the config registers (CR0/CRD at +0xe00/+0xe14) read 0 here like the ID registers, so mainline derives 1 channel and 0 peripherals. **Mainline's `pl330` refuses slave requests when the peripheral id is >= `num_peri`** (`drivers/dma/pl330.c`, `pl330_prep_*` check on `desc->peri`), so I2S playback through it needs a small patch:
  take the number of channels, requests and events from the DT when the config registers are zero (a quirk, e.g. a new compatible or the existing `#dma-channels`/`#dma-requests` properties). The microcode buffer comes from DRAM; the vendor puts it in the audio SRAM at 0x03002000, which should not be needed.
- `samsung-i2s 148a0000.i2s-sec: DMA channels sourced from device 148a0000.i2s`: the mainline I2S driver binds both the primary and the secondary DAI (platform devices `148a0000.i2s` and `148a0000.i2s-sec`); `/proc/asound/cards` says "no soundcards" (no card defined yet). The `148c0000.pinctrl` (DISPAUD pin controller) registered with the gpz banks.
- Not yet checked: that the mainline I2S driver's register layout matches this block (it only probed; no stream was started), whether the pads are still held by retention (EVIDENCE 83), and the DMA behaviour with 4 channels. The I2S pins show as claimed by the I2S node in pinctrl debugfs (to verify).

## 87. m14b built: PL330 patched to take its channel/request counts from the DT (2026-11-07), NOT flashed, untested

- Kernel patches (branch a5y17lte, exported with `git format-patch --start-number 17`; checkpatch: only the expected "Missing Signed-off-by" error; `Assisted-by: Claude:claude-sonnet-5-5`, no AI Signed-off-by):
  `0017-dt-bindings-dma-arm-pl330-allow-dma-channels-and-dma.patch` (adds `dma-channels` 1-8 and `dma-requests` 1-32 to the arm,pl330 binding) and `0018-dmaengine-pl330-take-the-channel-and-request-counts-.patch` (in `read_dmac_config()`, after the
  registers are read: if the DT gives `dma-channels` / `dma-requests` they override `num_chan` / `num_peri`, and `num_events` is raised to at least `num_chan`, since every channel uses the event of its own number).
- `exynos7880.dtsi`: the `adma` node now uses the standard `dma-channels = <4>` / `dma-requests = <16>` instead of the vendor's `#dma-channels` / `#dma-requests`. Kernel package `linux-postmarketos-exynos7880` 7-r6 lists the two patches (`build-pmos.sh` refuses to run with a patch missing from the APKBUILD).
- Image `out/a5y17lte-mainline-m14b-boot.img`, 16429072 B, sha256 `18cbf64f…1f1977` (`DECON=1 MILESTONE=m14b ./build-mainline.sh`).
- Expected on the phone: `dma-pl330 …: DBUFF-1x1bytes Num_Chans-4 Num_Peri-16 Num_Events-4` and four DMA channels in `/sys/class/dma`. Not expected to move audio yet (no card, no mixer/codec driver; the microcode still comes from DRAM, the vendor uses the audio SRAM at 0x03002000; the controller may also be secure-only, CR0 bit 2 reads 0).

## 88. m14b on the phone: the audio DMA now has 4 channels and 16 request lines (2026-11-07)

m14b (sha256 `18cbf64f…1f1977`) flashed from TWRP, read back, booted normally: `dma-pl330 14890000.dma-controller: Loaded driver for PL330 DMAC-341330`, `DBUFF-1x1bytes Num_Chans-4 Num_Peri-16 Num_Events-4` (was 1 / 0 / 1), `/sys/class/dma` lists `dma0chan0` ... `dma0chan15`
(one per request line, as the driver exposes peripherals as channels), `samsung-i2s 148a0000.i2s-sec: DMA channels sourced from device 148a0000.i2s`, `/proc/asound/cards`: no soundcards. No hang, no errors. Patches 0017/0018 work for the counts; an actual transfer has not been run yet (needs a sound card or a test client),
so the secure-mode and microcode-in-DRAM questions of EVIDENCE 87 are still open.

## 89. First playback test prepared: kernel sound card on I2S0 plus userspace mixer/codec setup (2026-11-07), m14c built, NOT flashed

Plan to prove the whole audio chain before writing drivers: the kernel streams audio (PL330 DMA -> I2S0) into a sound card with a stand-in codec, while the real mixer (S1402X, 0x14880000) and the COD3026x (7-bit 0x04 on `i2c-1`) are configured from userspace with the values of the vendor drivers.
- **m14c** (`DECON=1 MILESTONE=m14c ./build-mainline.sh`, `out/a5y17lte-mainline-m14c-boot.img`, 16431120 B, sha256 `c9fb925b…b5de3`): on top of m14b, `simple-audio-card` "A5-Test" (I2S format, I2S0 as bit/frame clock master, mclk-fs 512) with the S/PDIF transmitter `linux,spdif-dit` as the dummy codec DAI (the simple card cannot take a bare dummy codec through the DT),
  config `SND_SIMPLE_CARD`, `SND_SOC_SPDIF`.
- **Mixer values** (computed with a throwaway program that only includes the vendor register header read-only; nothing copied): reset defaults of the S1402X match what the phone reads (reg 0x00 = 3, 0x04 = 0x0c). The vendor init writes IN1_CTL2 (0x02) = 0x00, IN2_CTL2 (0x05) = 0x00, IN3_CTL1 (0x07) = 0x04, IN3_CTL2 (0x08) = 0x00, IN3_CTL3 (0x09) = 0x24,
  SLOT_L (0x0b) = 0x01, SLOT_R (0x0c) = 0x02, TSLOT (0x0e) = 0x01, INAMP_CTL (0x18) = 0x2a, OUTAP1_CTL (0x19) = 0x00, OUTCP1_CTL (0x1a) = 0x00, HQ_CTL (0x0a) = 0x04 (MCKO enable), DIG_EN (0x0f) = 0x08 (mixer enable), then a toggle of the data-reset bit (reg 0x00 bit 1). Registers are 32-bit on a stride of 4.
  The mixer system clock is 24.576 MHz (+100 Hz) for 48 kHz in the vendor driver (49.152 MHz for 192 kHz): CMU_DISPAUD `DIV_CLK_DISPAUD_MIXER` (0x148d0410) reads 1 (49.152 MHz); the test sets it to 3.
- **Codec speaker sequence** (from `dac_ev`, the SPK switch, `spkdrv_ev`): `0x40` set bit 5 (DAC digital power), pulse bit 4 (data reset); `0x76` set bit 2 (speaker chop); write `0xdd` = 0x82; clear speaker mixer bits 3:2 of `0x37`; save and zero the speaker gain (`0x32` bits 3:0); set `0x17` bits 4 and 2 (auto power, speaker); set `0x37` bits 3:2; wait 135 ms; restore the gain.
  The OTP offset trim the vendor driver applies first is skipped (a pop is possible). After boot `0x41` already reads 0xa8 (I2S format, 24-bit words), `0x32` = 0x03, `0x35` = 0x41. Power-down is the reverse (gain to 6, clear 0x17 bits, clear 0x37 bits, `0x76` bit 2, `0x40` bits 4 and 5).
- **Tools:** `mainline/tools/codec-seq.c` (static helper: `r/w/u/g/p/ms` steps over `/dev/i2c-N` with a forced 7-bit address), `mainline/tools/audio-test.sh` (`mixer`, `up`, `tone`, `down`; runs as root on the phone from /tmp). The rootfs has no `alsa-utils` any more (the old hand-installed one was lost with the SYSTEM rewrite; only `paplay`), so `speaker-test`/`aplay` need `apk add alsa-utils`.
- **Test plan** (needs Jimmy's OK for the flash and the apk add): flash m14c, boot, check `cat /proc/asound/cards` and `aplay -l` show "A5-Test", run `audio-test.sh mixer`, `up`, `tone` (low volume first), `down`; watch dmesg for I2S/DMA errors. Possible failures: the DMA never completes (microcode in DRAM, secure mode), the I2S clocks differ from what the codec expects (the codec is the I2S slave), a pad retention still holding the pins (EVIDENCE 83), the mixer routing, the speaker amp needs more of the vendor init.

## 90. First playback attempt: the card exists, the codec and mixer take their setup, the audio DMA never starts (2026-11-07)

m14c (sha256 `c9fb925b…b5de3`) flashed from TWRP, read back, booted; `apk add alsa-utils` (with Jimmy's OK, `aplay`, `speaker-test`).
- `/proc/asound/cards`: `0 [A5Test] simple-card - A5-Test`; `aplay -l`: `card 0 ... device 0: samsung-i2s-dit-hifi dit-hifi-0`; PipeWire/WirePlumber create a "Built-in Audio Stereo" sink for it by themselves.
- `audio-test.sh mixer`: the mixer took all the values (readback equals what was written, soft-reset register 0x00 = 3) and the CMU mixer divider write (0x148d0410 = 3) went through, no hang. `audio-test.sh up`: the codec sequence ran without an I2C error (0x40: 0x59 -> 0x79, 0x76: 0x22 -> 0x26, 0x17 -> 0x14, 0x37 -> 0x0c, gain 3 restored).
  So the codec at 7-bit 0x04 accepts writes and the register values read back (nothing audible without a stream).
- **Playback fails:** `speaker-test`/`aplay -D hw:0,0 -f S16_LE -r 48000 -c 2` open the device with the right parameters (buffer 48000 frames, 4 periods) and then die on the first write with `I/O error`; there is no kernel message (no dynamic debug in this kernel). That error is the ALSA wait timeout
  ("DMA or IRQ trouble", about 1.1 s for a 1 s buffer): the stream is triggered (I2SCON changes from 0x8040ce50 to 0x8040c605 while the stream is open) but the hardware pointer never moves.
- With the stream open, **every PL330 register reads 0** (DSR, DPC, INTEN, INT_EVENT_RIS, fault status/type, CSR0/CPC0, SAR0/DAR0/CCR0): no channel ever started, no fault, no event. The I2S FIFO registers (I2SFIC, I2STXD) also stay 0.
- Vendor findings that may matter (read-only, `drivers/amba/bus.c`, `drivers/dma/pl330.c`, `arch/arm64/mm/dma-mapping.c` of the vendor tree): (a) `adma_hw_reset()` in the AMBA bus code pulses the `samsung,reset-reg/-bit` bit (here bit 3 of `DISPAUD_CFG`, `reset-high`: set it, then clear it, with no access in between) before the PL330 is probed:
  "Audio DMA block needs to be reset after system boot up, before we can start using this IP"; (b) the vendor PL330 uses special DMA ops (`arm_exynos_dma_mcode_ops`, microcode buffer at `#dma-mcode-addr` = 0x03002000 in the audio SRAM) and registers a PM notifier (`exynos_pm_register_notifier`).
- Tried from userspace after the failure: the same reset pulse (`DISPAUD_CFG` bit 3 high then low, ~100 ns apart, no reads) on the live system: no hang, register back to 0; **playback still fails the same way** (the driver had initialised the DMAC before the pulse, so this is not conclusive).
- Next: a test image with `CONFIG_DYNAMIC_DEBUG` (enable `pl330.c`, `soc-pcm.c`, `pcm_dmaengine.c`, `i2s.c` logging at runtime) to see where the DMA start stops (submit refused, DBGINST write ignored, microcode fetch from DRAM). Candidate fixes: pulse the reset in the kernel before probing (a `resets`/reset-simple node for DISPAUD_CFG), put the microcode buffer in the audio SRAM at 0x03002000, secure/non-secure manager mode.

## 91. Why the audio DMA was dead: the blocks need a held reset after boot (2026-11-07), fix in m14e (built, NOT flashed)

m14d (sha256 `c253a889…29547c`, `CONFIG_DYNAMIC_DEBUG=y`) flashed and read back. **Side effect:** with dynamic debug on, `struct module` changes size, so every module of the packaged rootfs is refused (`module cfg80211: .gnu.linkonce.this_module section size must match the kernel's built struct module size`): no Wi-Fi (Bluetooth is built in and works), USB networking fine. A debug image like m14d must not stay on the phone; the production images keep `DYNAMIC_DEBUG` off (the module set is built without it).
- Kernel log with dynamic debug: `samsung-i2s 148a0000.i2s: RCLK_SRC=98304000Hz PSR=8, RCLK=256fs, BCLK=32fs` (the root clock divided by 8, i.e. 256 x fs at the codec, not the 512 x fs of `mclk-fs`; to look at later) and then `asoc-simple-card sound: playback write timeout (DMA or IRQ trouble?)`: the stream is triggered, nothing moves.
- **Finding:** the audio PL330 is dead until the audio blocks have been reset with the reset held. On the stuck stream every PL330 register read 0 and `INTEN` (0x20, read/write) ignored a write of 5. The audio SRAM at 0x03000000/0x03002000 is alive (reads data), so the subsystem is powered and clocked. Running the vendor's sequence by hand from userspace
  (bits of `DISPAUD_CFG` at 0x148f1000 in the vendor order mixer 0, amp 2, I2S 1, DMA 3: set, hold ~200 us, clear, no other access in between, 10 ms settle) brought the PL330 to life: `CR0` = 0x00063035 (4 channels, peripheral requests, **boot manager non-secure**), `CRD` = 0x00731312, `INTEN` accepts writes.
  My earlier quick pulse (back-to-back writes, no hold) did nothing. Because the PL330 driver had already probed while everything read 0, it assumed a secure manager and playback still failed after the manual reset.
- **Fix, patches 0019 and 0020:** `dt-bindings: reset: add the Exynos7880 audio subsystem resets` and `reset: add a driver for the Exynos7880 audio subsystem resets` (`reset-exynos7880-lpass.c`, a reset controller for the four bits at 0x148f1000, mixer 0, I2S 1, amp 2, DMA 3, whose `deassert` pulses the bit for 200 us and waits 10 ms; checkpatch: only the expected "Missing Signed-off-by" and MAINTAINERS warning).
  The PL330 driver already deasserts a `dma` reset before it reads the configuration, so the DT node gets `resets = <&lpass_rst 3>; reset-names = "dma";` and a `lpass_rst` reset-controller node at 0x148f1000; config `RESET_CONTROLLER`, `RESET_EXYNOS7880_LPASS`. Kernel package 7-r7 lists the two patches.
- **m14e:** `out/a5y17lte-mainline-m14e-boot.img`, sha256 `b8bb0581…2206ee` (still with `DYNAMIC_DEBUG`, USB only). Expected: the PL330 reports real configuration at probe, the non-secure manager is detected, and a stream gets further (the microcode still comes from DRAM; the mixer and codec setup from userspace as before).

## 92. m14e: the audio DMA runs, no sound yet, and a second freeze (2026-11-07)

m14e (sha256 `b8bb0581…2206ee`, DYNAMIC_DEBUG, USB only) flashed from TWRP and read back; booted: `dma-pl330 14890000.dma-controller: Loaded driver for PL330 DMAC-341330`, `DBUFF-8x4bytes Num_Chans-4 Num_Peri-16 Num_Events-4` (the real configuration now, the probe waits 8 ms for the reset pulse), card `A5-Test` present.
- **Playback no longer times out:** `aplay -D hw:0,0 ... -d 1 /dev/zero` and `speaker-test` ran without a write error. PipeWire then holds the ALSA device open (a later `speaker-test` got `Resource busy`), so the real test is through PipeWire: a 6 s 440 Hz stereo file (S16, 48 kHz) played with `paplay` to the only sink "Built-in Audio Stereo" (vol 1.00) ran to the end, **nothing audible** (Jimmy listened at the speaker, three times, the last one after the pad release below).
- State during a PipeWire stream (registers read from userspace): PL330 `DSR` 0x200, `CSR0` 0x00200007 (channel waiting for the peripheral), `CPC0` 0x403ac01a, `CCR0` 0x00810205, `DAR0` = 0x148a0010 (the I2S TX FIFO register), `SAR0` advancing through the DMA buffer in DRAM (0x5c0a9960 -> 0x5c0b4328 between the two reads,
  ~0.5 s apart), `INTEN` 1, no fault; I2S `CON` 0x8040c305/0x8040cb05, `MOD` 0x02404021, `FIC` 0x3f00 (TX FIFO full), `PSR` 0x8400; `RCLK_SRC=98304000Hz PSR=8, RCLK=256fs, BCLK=32fs` in the kernel log. The audio pins gpz1-0..4 and gpz1-5 are owned by `148a0000.i2s` in pinctrl debugfs (function 2).
  Mixer registers after the userspace setup are as written (0x0f = 0x08 mixer enable, 0x0a = 0x04 MCKO enable, 0x18 = 0x2a). Codec registers during the stream: `0x40` = 0x79, `0x17` = 0x14, `0x37` = 0x0c, `0x32` = 0x03, `0x35` = 0x41, `0x76` = 0x26, `0xdd` = 0x82, `0x0d` = 0x01 (was 0), DAC volumes `0x51`/`0x52` = 0x18, `0x41` = 0xa8.
- **Pad retention released again** in this boot with `pmu-aud-pad release` (0x1340 bit 0 reads 1 afterwards; 0x3028 bit 28 still reads back 0, probably a self-clearing trigger): a further tone through PipeWire, still nothing heard.
- **Second freeze:** right after that, a command that played the tone (`paplay` in the background of the ssh session) and, 1.5 s into the stream, read the PL330 registers `SAR0`/`CSR0` ten times at 0.3 s intervals (the same registers had been read safely twice in the earlier dump) left the phone unreachable (no ping, no SSH, no USB link). Cause unknown: candidates are a register read of the PL330 while it is active at the wrong moment, the end of the stream, or the I2S/mixer state after the pad release. Recovery: force power-off and the TWRP route (EVIDENCE 84, memory note).
- Open (no sound): the actual signal path after the I2S block (mixer routing, whether the I2S emits clocks and data on the pins, the codec master clock supplied through the mixer's MCKO output, the speaker amplifier of the codec) and the 256 x fs root-clock ratio. To check without touching the PL330 during playback.

## 93. m14f built: m14e without DYNAMIC_DEBUG (2026-11-07), NOT flashed

`DECON=1 MILESTONE=m14f ./build-mainline.sh`, `out/a5y17lte-mainline-m14f-boot.img`, 16431120 B, sha256 `92743204…bf28e5`: the audio reset controller (patches 0019/0020), the PL330 with the DT counts (0017/0018), I2S0, the A5-Test card and the pad pins as in m14e, with `CONFIG_DYNAMIC_DEBUG` off again so the packaged modules load (Wi-Fi). The `DYNAMIC_DEBUG` line is removed from `mainline/config/a5y17lte.config`.

## 94. FIRST SOUND: the earpiece plays a tone through mainline Linux (2026-11-07)

m14f (sha256 `92743204…bf28e5`, patches 0017-0020, no DYNAMIC_DEBUG, Wi-Fi back) flashed from TWRP; with the userspace setup of `mainline/tools/audio-test.sh` and a 6 s 440 Hz stereo file played with `paplay` through PipeWire to the card "A5-Test", **Jimmy heard the tone from the earpiece**. The whole chain works:
PipeWire -> ALSA card (simple card on I2S0, stand-in codec) -> PL330 audio DMA (reset by the new reset controller, EVIDENCE 91) -> I2S0 -> audio mixer S1402X (configured from userspace) -> I2S to the COD3026x codec (configured from userspace) -> earpiece driver.
- **What finally made it audible**, after the DMA ran but everything stayed silent: (1) the mixer routing. The vendor driver does not route anything itself: the digital path is switched by ALSA controls that the Android audio HAL sets ("AP0 En", the SRC enables, the DMIX channel enables). For AP playback (I2S0 = mixer input 1): `DIG_EN` (0x0f) = 0x09 (MIX_EN bit 3 + AP0/SRC1 bit 0) and `DMIX1` (0x10) = 0x08 (channel 1 enable, level 0); the output select `DOUTMX1` (0x16) already defaults to DMIX_OUT.
  (2) the output stage: the **earpiece** path of the codec (the same pattern as the speaker one): `0x76` bit 3 (EN_EP_CHOP), `0x17` bits 4 and 0 (auto power + earpiece), `0x37` bit 7 (EN_EP_MIX_DCTL), wait 136 ms. The loudspeaker sequence of EVIDENCE 89 (`0x76` bit 2, `0x17` bit 2, `0x37` bits 3:2 with the gain dance) ran in the same boot; whether the loudspeaker itself is audible has not been separated from the earpiece yet.
- **Measurements that located the problem** (pad data register of `gpz1`, 0x148c0024, left on the I2S function, sampled at 4.7 MHz by `mainline/tools/padfreq.c`): gpz1-0 toggles at ~48 kHz (frame clock, 48 kHz), gpz1-1 at 35 x that (bit clock, 32 x fs), gpz1-4 a fast steady clock (master clock, aliased), gpz1-2 stays low (data from the codec), gpz1-5 (the amp pad) stays high; **gpz1-3 (data to the codec) has 0 transitions at idle and ~176k transitions (24.6 % high) during the tone**, i.e. the mixer outputs the audio data once the routing bits are set. (Setting a pad to GPIO input to look at it was useless: it disconnects the function.)
- Other facts from this round: PL330 registers are only meaningful after the reset sequence (EVIDENCE 91); polling the PL330 during playback froze the phone once (EVIDENCE 92); the vendor codec init values (0x77 charge pump 0x02, 0x87 = 0x0f, 0x42 = 0x0c, 0x5a = 0x1a, 0xdd = 0x82, 0x84 = 0x0d, ...) are already in place after boot; speaker volume `0x32` bits 3:0 = 3 is -3 dB (scale -6 dB + 1 dB per step, max 9); PipeWire keeps the ALSA device open, so `aplay`/`speaker-test` get `Resource busy` and playback tests go through PipeWire (`paplay`).
- Still manual: reset of the mixer/DMA is done by the kernel only for the DMA; the mixer setup, the codec power sequences, the pad retention release (`pmu-aud-pad`, bit 28 of PMU 0x3028 reads back 0, probably a self-clearing trigger) and the routing are userspace scripts; real drivers (mixer, codec, a sound card with routes and the I2S clock ratio 512 x fs) are next.

## 95. Earpiece works, loudspeaker is silent: there is an external amplifier bus (2026-11-07)

Jimmy's A/B result: one clean 6 s tone with only the loudspeaker path switched on in the codec (earpiece off: `0x76` = 0x26, `0x17` = 0x14, `0x37` = 0x0c, `0x40` = 0x79 read back before the tone): **nothing audible**; the earlier tone with both paths on was audible from the earpiece only. So the DAC, mixer, DMA and I2S chain are proven and the codec's own speaker driver does not make the bottom loudspeaker play.
- Vendor DT (`upstream/k7880`, `exynos7880-a5y17lte_common.dtsi` and the Lineage/Treble variants): an I2C controller `i2c@13860000` (`i2c_8` in `exynos7880.dtsi`, `samsung,s3c2440-i2c`, SPI 427, clock "rate_i2c"/"gate_i2c" = CMU clock 115, vendor bus number 20, 400 kHz) with pins **gpc9-0 and gpc9-1 on function 2** (pin group `spk_amp_i2c`, no pull), and
  an unspecific "AMP" I2S pad gpz1-5 (`i2s_amp_bus`). No child device is described on that bus, and the vendor kernel has no amplifier driver (no tfa98xx/max98505/cs35 options in `hybris-a5y17lte_defconfig`; only `I2C_CHARDEV=y`), so the speaker amplifier is probably configured from userspace by Samsung's audio HAL over `/dev/i2c-20`.
  The audio data for the amplifier would then come from the mixer's AMP output (`OUTAP1`/`OUTCP1`, registers 0x19/0x1a, `DIG_EN` bits AP1/CP1) on gpz1-5, which stayed high (silent) during all tones so far.
- Next: identify the amplifier with a userspace I2C scan of gpc9-0/1 (bit-banged through the GPIO character device, no kernel change), then find its address/ID, and find out what it needs (power, enable, an I2S data stream on gpz1-5).

## 96. The loudspeaker amplifier bus found: SDA gpc9-0, SCL gpc9-1, devices at 0x34 and 0x0e (2026-11-07, read-only)

`mainline/tools/i2c-gpio-scan.c` (static, GPIO character device v2, bit-banged at ~10 kHz, open-drain lines switched to input for reads; the vendor's `spk_amp_i2c` pad group is not claimed by Linux, so the pads were free for it; it only sends address bytes and register reads), run on the phone:
- **Bus:** SDA = gpc9-0, SCL = gpc9-1 (the swapped assignment finds nothing); both idle high, so the board has pull-ups. **Two 7-bit addresses acknowledge: 0x0e and 0x34.**
- **Register reads (two bytes per register, 16-bit registers, big endian):** at 0x34: reg 0x01 = 0x03ff, 0x02 = 0x0100, 0x03 = 0x1b96, 0x04 = 0x8088, 0x05 = 0x9391, 0x06 = 0x0001, 0x09 = 0x004d (reg 0x00 once gave no ACK); at 0x0e: reg 0x00 = 0x091d, **0x01 = 0x03ff, 0x02 = 0x0100, 0x03 = 0x1b96, 0x04 = 0x8088** (identical to 0x34), 0x10 = 0x5e28, 0x11 = 0xc0f1, 0x12 = 0x0028.
  The two addresses return the same register contents, so they are probably one chip answering at an alias (or two identical amplifiers); the register width and layout look like a smart speaker amplifier of the NXP TFA98xx family (I2C 0x34-0x37) or similar, but the revision value does not match the chips I know, so it is not identified yet.
- Observations: the USB networking link of the phone dropped on its own later (the phone stayed up, 50 min, and answered on Wi-Fi); the new rootfs has new SSH host keys, so the PC's entry for the Wi-Fi address was refreshed.
- Next: identify the amplifier and what it needs (an init sequence, an enable/boost supply, an I2S data stream from the mixer's AMP output on gpz1-5). The vendor kernel tree has no driver for it (EVIDENCE 95), so the only place that knows is Samsung's audio HAL or firmware files in the SYSTEM backup (e.g. a TFA98xx `.patch`/`.speaker` file set); reading proprietary HAL binaries needs Jimmy's OK.

## 97. The loudspeaker amplifier is an NXP TFA9896: what the Samsung HAL and the container say (2026-11-07, read-only, nothing copied)

`~/a5-backup` no longer exists (the SYSTEM backup and the EFS images were not found there; why, and where they went, is not known, and the rollback note in CLAUDE.md no longer works as written), so Jimmy approved reading two other places: the Sailfish rootfs folders in the home directory and the Timeshift copy of the hadk tree (`…/parentroot/srv/hadk`, the live `~/hadk` and `~/sfos` untouched).
- **Files** (names): `…/droid-system-a5y17lte/sparse/system/lib/hw/audio_amplifier.universal7880.so`, `…/system/lib/libtfa98xx.so`, `…/system/lib/hw/audio.primary.universal7880.so` (also in both Sailfish rootfs folders) and, in the same Timeshift tree, the vendor container
  `…/vendor/samsung/universal7880-common/proprietary/vendor/etc/Tfa9896.cnt` (4175 bytes). The HAL's `mixer_paths.xml` is not present anywhere I could read (the rootfs symlink to `/system/etc/mixer_paths.xml` is dangling).
- **Strings of the amplifier HAL module:** "Samsung TFA9896 amplifier HAL", functions `tfa_device_open`/`tfa_device_close`, `tfa_power`, `tfa_enable`, `tfa_clock_on`, and tinyalsa `pcm_open`/`pcm_write` ("pcm_open failed", "Unable to open second instance of the amplifier"): the HAL powers the amplifier up and plays a PCM stream so that the amplifier has I2S clocks
  ("clocks enabled"), loading `/system/lib/libtfa98xx.so` by `dlopen`. **Strings of `libtfa98xx.so`** (NXP's userspace TFA98xx stack): I2C device **`/dev/i2c-20`** (the bus of EVIDENCE 96), configuration container **`/system/vendor/etc/Tfa9896.cnt`**, container item types `.cnt`, `.patch`, `.speaker`, `.config`, functions `tfa98xx_start`, `tfa98xx_stop`, `tfa98xx_dsp_write_config`, `tfa98xx_dsp_write_drc`, `tfaContWriteProfile`, `tfa9896_ops`, MTP calibration (`tfa98xxCalibration`).
- **The container** starts with the header `PM3_01`, size 0x104f (4175, equal to the file size), a CRC, the device `TFA9896`, type `mono`, side `Left`, `PA1_009`, a patch name `TFA9896_N1B1_6_3_1.patch`, the customer `Samsung` and `A_2016`: it holds the register defaults, the DSP patch reference, the speaker model and the profiles for this phone.
- **Identification confirmed:** register 0x03 of both addresses reads 0x1b96 (EVIDENCE 96), the TFA9896's ID. The amplifier sits on the vendor bus 20 (gpc9-0 SDA, gpc9-1 SCL) at 0x34 (and its alias 0x0e).
- **What the loudspeaker needs, from the HAL's behaviour:** (1) the I2S clocks and a data stream have to reach the amplifier (the audio mixer's AMP output on pad gpz1-5, which stayed idle high in all our tests, and the shared bit/frame clocks), (2) the amplifier has to be powered up and configured over I2C (`tfa_power`, `tfa_enable`, container register defaults, DSP patch, speaker model, profile), (3) the mixer controls for the amp path (`AP1 En`/`CP1 En`, `DIG_EN` bits 4 and 5, `OUTAP1_CTL`).
- **Options for a bring-up:** a userspace tool implementing the TFA98xx start sequence from the container (register map in NXP's open driver, DSP patch loading), or a minimal bypass bring-up (power, I2S input, amplifier enable, low level) that needs no patch; both need care for the speaker (no protection DSP in bypass).

## 98. TFA9896 bypass bring-up: powers up, clocks are fine, no sound (2026-11-07, hardware test with Jimmy's OK)

Tests on the phone (m14f, packaged rootfs) with `mainline/tools/i2c-gpio-scan.c` (now with a `write BANK SDA SCL ADDR REG VALUE16` mode, the only write operation; the amplifier bus is gpc9-0 SDA / gpc9-1 SCL), the codec's own outputs switched off (`audio-test.sh down`), a 440 Hz tone through PipeWire at a very low level (`paplay --volume=3000`, about 4 %), the amplifier powered down again after every test:
- **Amp state before any change** (16-bit registers at 0x34): 0x00 = 0x091c, 0x01 = 0x03ff, 0x02 = 0x0100, **0x03 = 0x1b96 (ID)**, 0x04 = 0x8088, 0x05 = 0x9391, 0x06 = 0x0001, 0x07 = 0x1e7f, 0x08 = 0x0000, **0x09 = 0x004d (SYS_CTRL: power-down bit set, CFE, AMPE and AMPC set)**, 0x0a = 0x0592, 0x0b = 0x0000, 0x0c = 0x0007, 0x0d = 0x0001, 0x0e = 0x0f01, 0x0f = 0x01c0.
- **Mixer side:** setting the amp-related `DIG_EN` bits (AP1 bit 4, CP1 bit 5) changes nothing on pad gpz1-5, which stays high; gpz1-3 (data) is the same in all cases. Conclusion: gpz1-5 is probably the amplifier's data output back to the SoC (current/voltage sense), and the amplifier listens to the same I2S bus as the codec (bit clock, frame clock, data pad gpz1-3); DIG_EN restored to 0x09.
- **Power-up:** writing `SYS_CTRL` = 0x004c (power-down bit cleared) changes the status register to **0x885e** (the "clocks stable", "PLL locked", analogue reference and cold-start flags among them), so the I2S clocks reach the amplifier. The battery voltage and temperature registers (0x01/0x02) do not update (they need the DSP). Writing 0x004d powers it down again (status back to 0x081c).
- **Result:** two tones with the amplifier powered up (0x004c) and the shared I2S stream playing: **nothing audible from the loudspeaker** (Jimmy, listening at the bottom speaker). As expected the plain power-up is not enough: the protection DSP of the TFA9896 must be started (cold start: DSP patch `TFA9896_N1B1_6_3_1.patch`, speaker model, configuration and profile from `Tfa9896.cnt`, then the amplifier is enabled), and the sample-rate field of the I2S register (0x04 = 0x8088) probably also has to be set for 48 kHz.
- No NXP driver source exists in the readable trees (only Qualcomm's thin wrapper `hardware/qcom/audio/hal/audio_extn/tfa_98xx.c`, which calls the closed `libtfa98xx.so`), so the full start sequence would have to be written from NXP's public driver as a reference (container parsing, DSP patch loading over the I2C DSP-memory interface, speaker/config/profile download), a project of its own.
- One slip noted: a command with two `sudo -S` calls in one ssh session fails on the second (the password pipe is consumed); once this left the amplifier powered up for a short while until a single-sudo `sh -c` powered it down.

## 99. Real audio drivers: work in progress, mixer driver written (2026-11-20), nothing built or flashed

Goal (Jimmy, 2026-11-20): real drivers for the audio mixer and the COD3026x codec (earpiece and headphones first) and a proper sound card, so playback needs none of the userspace scripts of EVIDENCE 89-94. The phone was only looked at read-only (uptime, `/proc/asound/cards`: still the m14f A5-Test card) and left alone; Jimmy needed it to charge.
- The Timeshift snapshot used so far rotated away; the only one left is `2026-11-11_22-00-01` (same path under `localhost/parentroot/srv/hadk/kernel/samsung/universal7880`), read for the headphone sequence (`hpdrv_ev`, `hp_playback_init`, the OTP trim rules in `cod3026x_update_playback_otp`, volume ranges).
- **Done, in the kernel tree (branch a5y17lte) and exported as patches** `0021-dt-bindings-sound-add-the-Exynos7880-audio-mixer.patch` and `0022-ASoC-samsung-add-a-driver-for-the-Exynos7880-audio-mixer.patch` (checkpatch: only the expected "Missing Signed-off-by" and MAINTAINERS warning; listed in the kernel package APKBUILD, 7-r8): `sound/soc/samsung/exynos7880-audmixer.c`, symbol `SND_SOC_EXYNOS7880_AUDMIXER`. A plain platform driver (no ASoC component):
  deasserts its reset (`resets = <&lpass_rst 0>`, the reset controller pulses it, EVIDENCE 91), writes the mixer system clock divider through a syscon phandle (`samsung,clk-div = <&cmu_dispaud 0x410 3>`; 24.576 MHz for 48 kHz, to be replaced when the audio CMU has a driver), releases the pad retention in the PMU through
  `samsung,pmu = <&pmu_system_controller>` (offset 0x3028 bit 28 and 0x1340 bit 0, as the vendor does), then applies the init values of EVIDENCE 89 and the routing of EVIDENCE 94 (`DIG_EN` 0x09, `DMIX1` 0x08). **Not built, not tested.**
- **Still to do, in this order:**
  1. The codec: binding `samsung,cod3026x` and driver `sound/soc/codecs/cod3026x.c` (symbol `SND_SOC_COD3026X`). Design: a platform driver, because the codec's 7-bit address 0x04 is reserved and the I2C core would refuse a client there; it finds the PMIC bus adapter through a phandle (`samsung,i2c-adapter = <&i2c_pmic>`, `samsung,i2c-address = <0x04>`),
     uses a regmap with a custom `regmap_bus` that calls `i2c_transfer()` on the adapter (8-bit registers, 8-bit values, no cache), saves the OTP registers 0xd0-0xde at probe, one DAI "cod3026x-aif" (playback, 48 kHz, S16_LE, I2S, codec as consumer, word length 24 in reg 0x41 as the vendor does).
     DAPM: `AIF Playback` -> `DAC` (event: reg 0x40 bit 5 on, bit 4 pulsed) -> `EPDRV` and `HPDRV` (events with the vendor sequences of EVIDENCE 89/94 and 0x17/0x36/0x37/0x76 bits, OTP trim, DNC, waits of 136/180/6/40 ms) -> output widgets `Earpiece` and `Headphone` with pin switches (earpiece on, headphone off by default),
     controls `Earpiece Volume` (0x32 bits 7:4), `Headphone Volume` (0x30/0x31, inverted, -57 dB step 1 dB), `DAC Gain` (0x51/0x52). No speaker path (the loudspeaker is the TFA9896 amplifier).
  2. DT: a syscon node `cmu_dispaud` at 0x148d0000, the mixer node at 0x14880000 (`resets = <&lpass_rst 0>`), a codec node, and the card `A5-Test` pointed at the codec instead of the `linux,spdif-dit` stand-in (drop `mclk-fs`, the codec has no sysclk), config `SND_SOC_COD3026X`, `SND_SOC_EXYNOS7880_AUDMIXER`.
  3. Build as m15a, flash (Jimmy's OK, phone in TWRP), check dmesg for the mixer and codec probe, play a tone through PipeWire with no scripts, then headphones, then package it (kernel package patches, nothing from the hand-installed list yet).
- Leftover state of the working tree: `upstream/linux` also has the usual untracked/modified build copies of the DT files and `arch/arm64/boot/dts/exynos/Makefile` (made by `build-mainline.sh`), not part of these commits.

## 100. pmOS edge rootfs bump: built and verified on the PC, NOT yet flashed (2026-11-24)

Goal (Jimmy): move the rootfs to a current postmarketOS edge to get the newer Phosh look. Analysis, decisions and results:
- **Pins:** pmaports `f3f92690` (2026-10-18) -> `7ebb67fe` (2026-11-24, `setup.sh`); pmbootstrap stays at 3.12.1 (the newest release; pmaports needs >= 3.11.0). Phosh and phoc 0.58.0 -> **0.59.0** (Phosh now from Alpine community, no longer in pmaports), mesa 26.2.6 -> 26.3.1, bluez 5.88, wireplumber 0.5.19, pipewire 1.6.11, linux-firmware 20261019-r1 (same file names), `postmarketos-base` 79 (merged /usr: `/sbin` -> `usr/bin`, `/usr/sbin` -> `bin`; `openrc-run` resolves), `postmarketos-base-ui` 67.
- **Findings and decisions (all Jimmy's):** (1) Phosh 0.59 renamed its schemas to `mobi.phosh.*` and has no `autosubmit-length`: the auto-unlock patch of EVIDENCE 46 (`pmos/phosh`, Phosh 0.58) is no longer built (`build-pmos.sh` skips it; the recipe stays in `pmos/phosh` as a reference for porting the patch), the 6-digit passcode needs the unlock button again. (2) New look: our wallpaper override `a5y17lte-gschema.override` is removed, `gnome-backgrounds` (51.0.1, the new default `blobs-l/d.svg`) and `librsvg` are added. (3) The hand-installed packages are now dependencies of the device package (3-r12): `alsa-utils`, `pipewire-pulse`, `pipewire-spa-bluez` (with `bluez`, `linux-firmware-qca` already there). (4) The new pmaports default group list lacks `audio` and `video`: `build-pmos.sh` sets `install_user_groups=audio,netdev,plugdev,video,wheel` in the pmaports checkout; the image has `user` in audio, video, netdev, plugdev and wheel. Kernel package 7-r8 (patches 0017-0022; the mixer and codec drivers are not enabled in the config).
- **Disk:** the root filesystem is 100 % full (868 of 916 GB used, 1.3 GB free at the start). The old rootfs image was preserved as `build/pmos/samsung-a5y17lte-root-m14f-2026-11-07.img.zst` (472 MB, round trip sha256 `b9a0598e…4b355`, the same as the image that is on the phone now) and the uncompressed original deleted (the only copy of what the phone runs: the compressed copy replaces it). Cleanup before the build, with Jimmy's yes: both pmbootstrap chroots and the HTTP cache (`pmbootstrap zap -hc -o`), and by exact file name the 8 patched-Phosh 0.58.0-r1 packages, 17 old device/kernel packages (device 3-r0..r7, kernel 7.2-r0..r3). The stale `upstream/pmaports/temp/phosh` was moved to the scratch folder, not deleted. Kept: distfiles, ccache, the apk caches, device 3-r11/3-r12 and kernel 7.2-r5/r8 packages.
- **Build:** `./build-pmos.sh` ran under a free-space guard (600 MB). pmbootstrap's install finished ("DONE!"), then the guard stopped the script at the first post-processing step (560 MB free); the filesystem of the copy was clean, so the tail of `build-pmos.sh` (re-copy from the chroot, fstab, runlevels, hwclock, resolv.conf, e2fsck, hash) was re-run on its own. Lesson: a guard that kills a script that edits an image with `debugfs` must not trigger in the post-processing phase.
- **Image** `build/pmos/samsung-a5y17lte-root.img`, 1871708160 B, sha256 `8fc3fe3fd22936d8f52af43d690c90716f1e39dd130fc1e0527d97df95fa7c54`; **gates, all passed:** `e2fsck -fn` clean (22985 files, 389202/456960 blocks); versions: phosh 0.59.0-r1, phoc 0.59.0-r0, squeekboard 1.43.1-r6, device 3-r12, kernel 7.2-r8, mesa 26.3.1, firmware 20261019-r1, 898 packages;
  default runlevel has bluetooth, a5y17lte-btfw, a5y17lte-keyled, a5y17lte-usbnet, dbus, elogind, greetd, networkmanager, polkit, rfkill, sshd, routewrangler (new, a NetworkManager routing policy daemon, to watch with our USB fallback route), openrc-settingsd; the QCA and ath10k firmware, our greetd/phoc/session files and `blobs-l.svg` are present; no leftover 99 override;
  **module ABI:** the `.gnu.linkonce.this_module` section (struct module) is 0x280 bytes in all 11 modules, equal to the m14f boot build's modules, vermagic `7.2.0-a5y17lte SMP preempt aarch64` on all, same module set (the DYNAMIC_DEBUG failure of EVIDENCE 91 would show as a mismatch); `glib-compile-schemas --strict --dry-run` on the image's schemas exits 0.
- **Not flashed:** the phone was in TWRP with **5 % battery** (it sat there with the screen on); no write at that level (EVIDENCE 58, memory note). To do: Jimmy charges it powered off to above ~30 %, back to TWRP, then stream the image to `by-name/SYSTEM` (the write is Jimmy's approved step), compare with the image by streaming `cmp` and checking that every difference is in an unused block of the image (no disk room for a pulled copy), reboot, grow the filesystem with `ext4-grow`, reboot test, check Phosh, Wi-Fi/Bluetooth, the default route and the audio groups; then the post-install cleanup list (chroots, the compressed old image after a few days, old logs; fallback boot images and untracked m8a/m8b/m10a are not on any delete list).

## 101. pmOS edge rootfs flashed, grown and reboot-tested (2026-11-24)

- **Flash** (TWRP, Jimmy's go-ahead, battery ~40 % by his word: TWRP's gauge said 7 % but the cell was 3.79 V and charging): `adb exec-in "dd of=by-name/SYSTEM bs=4M conv=fsync"` of the EVIDENCE 100 image (sha256 `8fc3fe3f…7c54`), 10.5 min. **Read-back check:** a streamed `cmp -l` of the first 1870659584 B against the image: 0 differences. My first read-back hash did not match only because I read 446 x 4 MiB, 1 MiB short of the 1871708160 B image. The last MiB differs in blocks 456790-456959 (666006 bytes): all 170 are "not in use" in the image's ext4 (`debugfs testb`), stale data from the previous SYSTEM contents under the image's zero tail, as in EVIDENCE 33. The phone's kernel then mounted and grew it, which is the real test.
- **Boot** (m14f boot image, unchanged): Nura with Phosh 0.59 came up, USB link back without a replug. The SSH host key is new (sshd generates it at first boot; the image has none, so it could not be checked beforehand): `ssh` with `UserKnownHostsFile=/dev/null`; the old entry in the PC's `~/.ssh/known_hosts` is left for Jimmy to replace (`ssh-keygen -R 172.16.42.1`).
- **Grow:** `ext4-grow / 1241088` over SSH (static binary pushed to /tmp): 456960 -> 1241088 blocks, `df -h /` 4.5G, 2.9G free.
- **`sudo reboot` test:** back in ~45 s; phoc and phosh running, no crashed services, default route via usb0 (metric 700) and NetworkManager coexist with `routewrangler` (started), `user` is in wheel, audio, video, netdev, plugdev, clock set, Bluetooth up (the first QCA setup at 0.9 s fails because the firmware is not readable that early, `a5y17lte-btfw` redoes it at ~21 s: "setup on UART is completed", same as before the bump; hci0 present, not soft blocked), ath10k_sdio loaded with the generic `board.bin` fallback ("failed to fetch board data" for the board-2.bin lookup, then board_file api 1) as before.
- **Lost with the fresh rootfs:** the saved Wi-Fi network (`/etc/NetworkManager/system-connections` is empty; wlan0 is down until Jimmy enters the password in Phosh again); the 6-digit auto-unlock (decision in EVIDENCE 100). Not yet looked at by eye: the new Phosh look/wallpaper on the screen, the lock screen.

## 102. Lock-screen swipe and vibration checks after the edge bump (2026-11-24)

- **Swipe up on the lock screen** (Jimmy: "swipe-up-to-unlock doesn't seem to register"). `evtest` on `event0`: 40 clean strokes (bottom edge, 600-1400 px up, 20-90 points, no jumps): the Zinitix driver is fine. Phosh 0.58 -> 0.59 diff: `lockscreen.c` unchanged in the swipe path (schema rename to `mobi.phosh.*`, a built-in `pin-length` auto-submit, an OSK helper). Two debug runs (`G_MESSAGES_DEBUG=all`, session script temporarily edited and restored): the first coincided with ~4.7 s wallpaper decodes (3 x 2.2 s `glycin` SVG renders of `blobs-d.svg`, libinput "event processing lagging by 54-60 ms"); a second run on an idle lock screen (after the screen blanked at the 60 s idle delay and was woken with the power button) shows `phoc_gesture_drag_begin` for every swipe and Phosh `button-pressed` events for keypad taps: the keypad was on screen and answered. No regression found in the input path or in the lock-screen code; what exactly Jimmy expected from the swipe is not settled (asked). A pre-rendered 1080x1920 PNG pair (rendered on the phone with GdkPixbuf in about 2 s each) is set as wallpaper in Jimmy's user settings (desktop, dark, screensaver), reversible with `gsettings reset`; the device package still ships the SVG defaults.
- **Vibration** (Jimmy: it vibrated on the OLD Nura build, so the motor is not dead). feedbackd 0.8.10 and its device themes 0.8.9 are the only versions in the package cache, so they did not change; the device package never had a vibrator setting; the boot image was m14f before and after; the typing pulse is 7 ms at 20 % (`button-pressed`), `gpio-vibrator` plays it. A direct 0.5 s and 1 s full-strength rumble from python (`EVIOCSFF` on `event1`): no buzz (Jimmy). PMIC supplies: `ldo34` and `vtouch_3.3v` (LDO35) are disabled, as in EVIDENCE 45. Vendor `sec_vib` driver read (read-only, Timeshift copy, `drivers/motor/sec_vib.c`): for the A5 and A7 boards it only does `gpio_direction_output(gpd2-3, 1)` / `0` for the timeout (external LDO type 1); no regulator, no pinctrl, nothing else, so our driver does the same. **Bisect step 1:** BOOT = `m9d` (the image that added the vibrator) with the new rootfs: the same 1 s pulse, no buzz (Jimmy). BOOT restored to m14f (sha256 `92743204…`, read back on the phone and on the PC). Conclusion: not a kernel change between m9d and m14f and not a userspace change that I can find; cause open (the old build's rootfs is deleted, so what made it vibrate cannot be reproduced).
- **Lessons.** (1) `adb exec-in "dd of=…" < image` cut the m9d image at exactly byte 14820101 twice (deterministic) while it worked for m14f and for the 1.87 GB rootfs; always read back and compare. The reliable path: `adb push` to TWRP's tmpfs `/tmp`, `sha256sum` it there, then `dd` on the phone, then compare on the phone and over `adb exec-out`. (2) A second USB device (a POCO X3 bring-up phone, "Luma", from another project) plugged into the PC uses the same 172.16.42.1: SSH silently went to that device (every login was refused, nothing ran there). Check `ip route get 172.16.42.1` and the USB product name before trusting an SSH answer when two phones are connected. (3) The phone's `/tmp` is a tmpfs: debug scripts and backups placed there vanish at the reboot (a backup of `a5-phosh-session` was lost that way; it was restored by reversing the edit and compared with the repo copy).

## 103. Real audio drivers: the earpiece plays from the mixer and codec drivers (2026-11-24)

- **Written** (Jimmy: "go straight to the real drivers"): `samsung,cod3026x` binding and `sound/soc/codecs/cod3026x.c` (patches 0023/0024; `SND_SOC_COD3026X`): a platform driver (the address 0x04 is reserved for the I2C core) that takes the PMIC bus adapter and the address from the DT (`samsung,i2c-adapter`, `samsung,i2c-address`), waits for the mixer (`samsung,mixer`, because the mixer clocks the codec and releases its pads), uses a regmap over `i2c_transfer`, saves the OTP trim registers 0xd0-0xde at probe (the first access, so the probe fails loudly if the codec does not answer), one DAI `cod3026x-aif` (48 kHz, S16_LE, stereo, I2S, codec as consumer, 24-bit word length), DAPM `DAC` -> `EPDRV`/`HPDRV` -> `Earpiece`/`Headphone` with the vendor sequences and delays (read from the Timeshift copy of the vendor `cod3026x.c`, read-only), controls `Earpiece Volume`, `Headphone Volume` (inverted, -57 dB, 1 dB), `DAC Gain` (the vendor TLV table), and pin switches. DT: `cmu_dispaud` (syscon 0x148d0000), `audio_mixer` (0x14880000, `resets = <&lpass_rst 0>`, clock divider 0x410 = 3, PMU), `audio_codec`, and the card `A5-Test` (still `mclk-fs` 512) pointing at it; config `SND_SOC_EXYNOS7880_AUDMIXER=y`, `SND_SOC_COD3026X=y`. Compile and checkpatch clean (0 warnings).
- **m15a** (`c6189790…`, BOOT, flashed by the RAM-disk method, read back on the phone and the PC): mixer and card probe at boot; the codec registered (the card exists, so the OTP read at 0x04 worked); **oops** at 36 s when wireplumber read an ALSA control: `snd_soc_dapm_get_pin_switch` -> `strlen` of a bad pointer, NULL pointer dereference at 0x71 (`SOC_DAPM_PIN_SWITCH()` is for card controls; its handlers take the card from the control, I used it in the codec component). The oops was inside `snd_ctl_ioctl`, so every later ALSA control call blocked (an `amixer` sat in D state); the kernel and the rest of the system kept running. **Fix** (m15b, `f4a5634b…`, flashed and read back the same way): two own boolean controls (`Earpiece Switch`, `Headphone Switch`) with get/put that use the component's DAPM context.
- **m15b result:** no oops; controls listed and read; card `A5-Test` with the codec DAI; registers of the codec while the stream plays: `17=11 37=80 40=79 41=a8 76=2a d4=4d d7=4d` (the earpiece path of EVIDENCE 94: PW_AUTO + APW_EP, earpiece mixer, DAC on, chop bits, offset D4 = D7 trim; word length 24 bit and I2S in 0x41; 0x32 = 03 so earpiece volume 0). First tone: silent, because the PipeWire sink `alsa_output.platform-sound.stereo-fallback` was **muted** (`pactl get-sink-mute` = yes, volume 40 %); after `pactl set-sink-mute … 0` and 60 % volume a 4 s 440 Hz tone from `paplay` was heard clearly in the earpiece (Jimmy: "i can hear it from ear speaker"). So PipeWire -> I2S0 -> PL330 -> mixer -> codec -> earpiece works from the kernel drivers alone, nothing from `/tmp`.
- **Open:** (1) the Headphone pin is on by default (`snd_soc_dapm_disable_pin` in the component `probe` runs before the widgets exist; both paths were powered together, `Headphone Switch` read "on"): move it to the DAI probe, rebuild. (2) headphones untested (needs a headset). (3) why the sink was muted after the boot (WirePlumber state or the rootfs defaults): set the default in the device package once known. (4) packaging: kernel package patches 0023/0024 and the new config, device package audio setup. (5) the loudspeaker (TFA9896 start). (6) the codec's DAC volume range was left at the codec default; `Earpiece Volume` 0 = quiet (0..15 dB).

### 103b. Headphones work (m15b, 2026-11-24)

Jimmy plugged in wired headphones; on the running m15b: PipeWire sink at 30 %, `Earpiece Switch` off, `Headphone Switch` on (the pin was on by default, see the open items of 103), `paplay` of the 440 Hz tone: no oops, bug or warning in the kernel log, and Jimmy: "works". So the vendor headphone sequence (DNC start gain, OTP trim D4/D5, skip-volume, 180 ms mixer delay) runs on this phone from the driver. Not tested: both outputs at once, jack detection (no jack driver, the switches are manual), volume steps. One unrelated line in the log at 214 s: `Zinitix-TS 3-0020: Failed to read in touchpoint struct` (a single failed touch read, on the touch bus, not the codec's; kept in mind for the lock-screen swipe report). The Headphone-default fix (DAI probe) is in the m15c build, not flashed yet.

## 104. The loudspeaker works: TFA9896 with the DSP bypassed (2026-11-24, Jimmy: "works" at 30 %)

- **Why EVIDENCE 98 was silent:** it only cleared the power-down bit (`SYS_CTRL` = 0x004c: CFE, AMPE and AMPC set), which leaves the CoolFlux DSP in the signal path with no firmware, and the I2S input select `CHSA` (bits 7:6 of reg 0x04, 0x8088) on the DSP output. The mainline driver `sound/soc/codecs/tfa989x.c` (GPL; NXP register sequences, Stephan Gerhold, for the TFA9890/9895/9897) bypasses the DSP: `CHSA` = 0 (amplifier input = I2S 1 left channel), speaker impedance 8 ohm and DCDC compensation off in reg 0x0a, and `DCA`, `CFE`, `AMPC` cleared in `SYS_CTRL`; the amplifier is then switched on with `AMPE` (bit 3) and power-down (bit 0, inverted). The register map of our dump (revision at 0x03 = 0x1b96, I2S 0x04, `SYS_CTRL` 0x09, 0x0a) is the same family. No firmware container and no Samsung blob is used.
- **Patches:** `0025` binding (`nxp,tfa9896`) and `0026` driver (`TFA9896_REVISION 0x96`, the driver compares the low byte of 0x1b96; no extra init) for tfa989x; `0027` binding (`samsung,speaker-amp`) and `0028` for `cod3026x.c`. DT: `i2c_amp` (i2c-gpio gpc9-0 SDA / gpc9-1 SCL), `speaker_amp: amplifier@34` (`nxp,tfa9896`), `samsung,speaker-amp = <&speaker_amp>` in the codec node; config `SND_SOC_TFA989X=y`.
- **m15d** (`c7ea82e6…`): the amplifier probed (`tfa989x 5-0034`, revision accepted; registers after the probe `03=1b96 04=8008 09=0009 0a=0792`: DSP bypassed, 8 ohm, 48 kHz), but it was NOT part of the sound card: `simple-audio-card` takes one DAI per side (`sound-dai` maxItems 1), so the second entry was dropped, the card's DAPM tree had no `tfa989x` component, and the card-level pin switch (`simple-audio-card,pin-switches = "Speaker OUT"`) logged `DAPM unknown pin Speaker OUT`. (A first m15d build had also failed on a DT ordering error: properties must precede subnodes; my check had grepped only lowercase "error".) `audio-graph-card2` can do multi-codec links but its DT is intricate.
- **Design that worked (m15e, `ba05eca2…`):** no second DAI; the codec driver gets an optional `samsung,speaker-amp` phandle, finds the amplifier's regmap (`of_find_i2c_device_by_node` + `dev_get_regmap`, probe deferred until tfa989x has set it up), adds a `SPKDRV` widget and `Speaker` output with a `Speaker Switch` control (default off, like the headphones), and on power-up clears the amp's power-down bit, waits 20 ms and sets `AMPE` (reverse order on power-down).
- **Result:** with the earpiece off and the sink at 30 % (-31 dB): the tone is heard from the loudspeaker (Jimmy: "works"). Registers while playing: `SYS_CTRL` 0x0008 (powered, amplifier enabled, DSP bits clear), status 0x00 = 0xd85e (clocks and PLL locked), 0x04 = 0x8008. No oops. Notes: (1) the sink first showed `Mute: yes` after the reboot and 10 % is -60 dB on the PipeWire cubic scale (useless for testing), the saved ALSA mixer state is restored at boot (the Headphone Switch came back on in the last test), so set all outputs and the volume explicitly; (2) the amp is mono here (left channel of the stream) and runs without the DSP's speaker protection: keep levels moderate; (3) not done: packaging (kernel package patches 0023-0028 and the config, the device package: default mixer state/UCM so Phosh can pick the output), left/right handling, output selection from Phosh, a jack/headset detection driver.

## 105. Packaging of the audio drivers: kernel package 7.2-r9 and a rebuilt rootfs, built and verified, NOT flashed (2026-11-24)

- **What changed.** Kernel package `7.2-r9`: patches 0023-0029 added to `source=` (COD3026x binding and driver, TFA9896 in `tfa989x`, `samsung,speaker-amp`, the speaker path, all outputs off at start); the config already had `SND_SOC_EXYNOS7880_AUDMIXER`, `SND_SOC_COD3026X`, `SND_SOC_TFA989X`. Patch 0029 (new): the codec now also starts with the **Earpiece** off. Reason: the sound server picks the output. Finding on the phone (m15e): nothing is restored from `/var/lib/alsa` (empty); the switch changes come from **WirePlumber**, whose ACP layer knows the mixer switches `Speaker Switch` and `Headphone Switch` and offers two ports on the sink, `analog-output-speaker` ("Speakers", priority 10000) and `analog-output-headphones` ("Headphones", 9900), applying them per route (the saved `~/.local/state/wireplumber/default-routes` held "headphones", volume 2.7 %, and a muted `analog-output`, which explains the earlier muted sink and the quiet start); the earpiece has no ACP path, so on a fresh rootfs the kernel default would have played on the earpiece and the speaker together. No device-package change was needed (device package stays 3-r12).
- **Boot image to go with it:** `out/a5y17lte-mainline-m15f-boot.img`, 16435216 B, sha256 `1b47f8400c1e09cbd400edf4ef927df49c13fbd86677c10944a84d8a6e52b30e` (`DECON=1 MILESTONE=m15f ./build-mainline.sh`, commit ae6c90d, 0 errors).
- **Rootfs:** `./build-pmos.sh` ran in about 3 minutes with the free-space guard at 200 MB (it did not trip; 1.1 GB free at the end): `build/pmos/samsung-a5y17lte-root.img`, 1871708160 B, sha256 `56be787bea76e4e019cdb05e95652122f7aca7697de89db3777ce9eba8a9a983`. **Gates, all passed:** `e2fsck -fn` clean (22985 files, 389204/456960 blocks); 898 packages; linux-postmarketos-exynos7880 7.2-r9, device-samsung-a5y17lte(-openrc) 3-r12, phosh 0.59.0-r1, phoc 0.59.0-r0, feedbackd 0.8.10, alsa-utils/alsa-ucm-conf 1.2.16, pipewire 1.6.11, wireplumber 0.5.19, bluez 5.88, firmware 20261019-r1; the same default runlevel as EVIDENCE 100 (bluetooth, a5y17lte-btfw/-keyled/-usbnet, greetd, networkmanager, routewrangler, sshd, ...); QCA and ath10k firmware, session files and the Phosh schema override present; `user` in audio and video; **module ABI:** `struct module` size (0x280) equal in 11 of 11 modules against the m15f build, vermagic `7.2.0-a5y17lte SMP preempt aarch64`. Not checked in the image: the kernel config of the package (no `/boot/config` in the rootfs); the drivers are built into the BOOT image, not the rootfs, so the m15f boot image is what carries them.
- **Next (needs Jimmy in TWRP):** flash m15f to BOOT and this rootfs to SYSTEM (stream via `/tmp` on the phone, compare, `e2fsck`), grow with `ext4-grow`, check the three ports in Phosh/`pactl`, the WirePlumber defaults on a fresh user state, and the earlier items (Wi-Fi password re-entry, new SSH host key likely unchanged since the rootfs is new: it will be regenerated).

## 106. The packaged audio rootfs is on the phone and plays (2026-11-24)

- **Flash** (Jimmy: "yes flash it", phone in TWRP): BOOT = `m15f` (1b47f840…) by `adb push` to the tmpfs `/tmp`, hash on the phone, `dd` to BOOT, read-back hash equal on the phone and the PC. SYSTEM = the rootfs (56be787b…): `/tmp` (1.4 GB) cannot hold the 1.87 GB image and the PC disk was almost full, so it was written in three pieces of 152320 x 4 KiB blocks: each piece cut with `dd` on the PC, pushed, `sha256sum` on the phone equal to the PC hash (a72e9bcb…, 98275b83…, b03afbc5…), then `dd … seek=` to by-name/SYSTEM with `conv=fsync`. **Caveat, stated plainly:** my whole-partition read-back (two `dd` in one `adb exec-out` through `head`) gave `2ec25cdf…`, not `56be787b…`, and the follow-up streamed `cmp -l` got an empty stream because Jimmy rebooted the phone while it ran, so the cause of the read-back mismatch is unknown (the earlier m9d and rootfs read-backs also had stream problems: EVIDENCE 102); the phone then mounted the filesystem read-write without any EXT4 or I/O error (`EXT4-fs … mounted … r/w`), grew it, ran, and `apk` reports the expected packages. A full `e2fsck` of a pulled copy has not been done (the PC disk had 1.1 GB free at the time, 200 GB after Jimmy freed space).
- **Boot of the new rootfs:** kernel `7.2.0-a5y17lte` built 15:14 UTC (m15f), `linux-postmarketos-exynos7880` 7.2-r9, `device-samsung-a5y17lte(-openrc)` 3-r12, `phosh` 0.59.0-r1, `phoc` 0.59.0-r0; no oops; mixer, amplifier (`tfa989x 5-0034`, regulator `vddd` dummy) and card `A5-Test` probe. **Grown** with `ext4-grow / 1241088` (456960 -> 1241088 blocks, 4.5G, 2.9G free, "resized filesystem" in dmesg).
- **Audio on fresh defaults** (no `~/.local/state/wireplumber` routes, no manual mixer changes): `Earpiece Switch` off, `Headphone Switch` off, `Speaker Switch` on, PipeWire sink `alsa_output.platform-sound.stereo-fallback` unmuted, 40 % (-23.88 dB), active port `analog-output-speaker` ("Speakers"); a 4 s 440 Hz tone from `paplay` is heard from the loudspeaker (Jimmy: "works sound"). So the three outputs, the pin defaults and PipeWire's port selection work without any script or service of ours.
- **Cleanup done** (Jimmy: "delete the old unneeded files", limited to the class he approved before): `pmbootstrap zap -hc -o` (both chroots, the HTTP cache, outdated packages), my scratch analysis files and the leftover hash file of the deleted old image. Kept: all of `out/` (fallback boot images m14c, m13b, m12b, the untracked m8a, m8b, m10a), `build/modules`, the apk, distfile and ccache caches.
- **Still to check on this rootfs:** `sudo reboot` (fresh boot path), Wi-Fi after Jimmy re-enters the password (the saved network was lost with the fresh rootfs), Bluetooth, Phosh look, the lock-screen swipe (unexplained, EVIDENCE 102).

### 106b. Reboot test of the packaged rootfs (2026-11-24, Jimmy: "do the reboot test now")

`sudo reboot` on the running m15f + rootfs 56be787b: ssh back after ~35 s; filesystem still 4.5G (2.9G free), read-write, no EXT4 or I/O error, no oops; phoc and phosh running; no crashed services; default route via the PC on usb0 (metric 700); the clock set (15:58 UTC); Bluetooth "QCA setup on UART is completed" at 21.9 s (the btfw service, as before); audio unchanged without any action: `Earpiece Switch` off, `Headphone Switch` off, `Speaker Switch` on, sink unmuted, active port `analog-output-speaker`. So the grown filesystem, the boot path, the services and the audio defaults survive a reboot.

## 107. Open: swipe-up works on the lock screen but not on the home screen (2026-11-24, end of day)

State: BOOT m15f, SYSTEM rootfs 56be787b (Phosh 0.59), audio works, reboot test passed (EVIDENCE 106b). Nothing flashed since.
Jimmy's report: swipe-up works on the lock screen (HdyCarousel, anywhere on screen) but NOT on the home screen.
Hypothesis (not yet measured): the home screen needs a drag from the home-bar handle at the bottom edge
(15 logical px = 30 physical px at scale 2, Y 1890-1919); earlier recorded swipes started clustered at Y=1889,
so the touch controller may never report the last ~30 rows. DT touchscreen-size is 1080x1920; ABS_Y max 1919.
Tomorrow:
1. Phone: record `evtest /dev/input/event0` while Jimmy swipes up from the very bottom edge of the HOME screen
   (the 75 s recording of 18:01 has expired, restart it), find the start Y and the maximum Y per stroke.
2. If Y never exceeds ~1889: touch driver / DT edge handling or Y calibration; else compare the handle height of
   Phosh 0.58 vs 0.59 (sources: https://sources.phosh.mobi/releases/phosh/phosh-0.5X.0.tar.xz, PHOSH_HOME_BAR_HEIGHT)
   and check phoc's `phoc_gesture_drag_begin` log.
Other open items: Wi-Fi password must be re-entered in Phosh; SYSTEM whole-partition readback mismatch of the
packaging flash still unexplained (system boots, fs clean; full e2fsck of a pulled copy not done); vibration silent, cause unknown.

## 108. Wallpaper from the Yoga Tab 3 on the A5, live gsettings only (2026-11-26)

The tablet's wallpaper is the postmarketos-artwork-wallpapers 26.06-r3 image (green mountains, 2000x2000 PNG, a bitmap).
Converted to 8-bit RGB (no alpha) and installed on the A5 as /usr/share/backgrounds/a5-custom/yt3-wallpaper.png
(root, 0644, sha256 48b54723...ebe7f). Set live on org.gnome.desktop.background picture-uri / picture-uri-dark and
org.gnome.desktop.screensaver picture-uri (before: adwaita-l.jxl, adwaita-d.jxl, adwaita-timed.xml; undo with gsettings reset).
Note: gsettings must use Phosh's own session bus (DBUS_SESSION_BUS_ADDRESS from /proc/<phosh pid>/environ, /tmp/dbus-*);
/run/user/10000/bus does not exist. No package/rootfs change; fold into the device package if Jimmy keeps it.
Jimmy confirmed: green mountains visible, "swipe works" (unclear if this also covers the home-screen swipe-up of EVIDENCE 107; to re-check).

### 107b. Measured: the touch controller never reports the outer 30 rows (2026-11-26/27)

Raw `evtest /dev/input/event0` recording on the A5 (Settings open, Jimmy swiping from the very bottom edge), 8 strokes, 1073 lines:
- ABS_MT_POSITION_Y observed range 30..1889 (declared 0..1919). Every stroke started at the glass edge begins at exactly Y=1889;
  the three full-height upward swipes end at exactly Y=30. So the bottom 30 and the top 30 rows are dead (symmetric inset).
- Phosh's home-bar drag handle is 15 logical px = 30 physical px at scale 2 = Y 1890..1919: not reachable. The lock screen
  works because its swipe is a carousel that takes a swipe anywhere. Swipe-up from Settings (an app) fails for the same reason.
- ABS_MT_POSITION_X observed only 476..734 (swipes were mid-screen): the left/right inset is NOT measured yet.
- Mainline zinitix.c passes the raw x/y through touchscreen_report_pos() and writes the resolution registers
  (0x00C0/0x00C1) from touchscreen-size-x/y (1080/1920); the 30-row margin is therefore done by the IC (or its firmware),
  not by the kernel driver.
- Vendor reference: the Timeshift snapshot (2026-11-11_22-00-01) is gone (/timeshift/snapshots is empty); only ~/hadk
  itself holds the vendor ZT7538 driver, and reading that tree directly is outside what Jimmy allowed (Timeshift copy only).
Plan: find out whether the margin is a controller register (vendor driver) or fixed; fix in the kernel (rescale Y/X so the
inset area maps to the full range), measure left/right edges first.

### 107c. Cause and fix: constant 30-unit edge band in the ZT7538 (2026-11-27)

Vendor driver (read-only from ~/hadk, Jimmy OK'd; own words): `zinitix_bt532_ts.c` reports the raw x/y of the controller with
no scaling, declares the abs range as resolution + ABS_PT_OFFSET(-1), takes `zinitix,x_resolution/y_resolution` (1080/1920) only for
that range and for `cap_info.MaxX/MaxY`; the resolution registers 0x00C0/0x00C1 are #defined but never written (the controller keeps what its
own firmware config holds). Mainline zinitix.c writes them (1079/1919 read back live: 0x0437 / 0x077f; 0x0186 reads 1).
Live test (RAM write via i2ctransfer, gone at reboot): raising 0xC1 from 1919 to 1979 moved the bottom-edge start from Y=1889 to
Y=1949 (+60) while the top stayed at 30: the band is a constant 30 units per side, not a fraction. X shows the same inset
(left-edge touches start at 37-43, right-edge at ~1047 of 1079). Later samples of a moving finger can exceed the edge start (up to res-6).
Fix (kernel branch a5y17lte, patches 0030 binding `zinitix,edge-margin`, 0031 driver): ask the controller for a range larger by 2 x margin and
subtract the margin from the reported coordinates (clamped to 0..max); DT `zinitix,edge-margin = <30>` for the A5. Edge start then maps to
Y=1919 / X=0 or 1079. Boot image m16a (`DECON=1 MILESTONE=m16a ./build-mainline.sh`, built-in driver: boot image only, no rootfs change).
NOT yet in the kernel package (APKBUILD still r9 with patches through 0029; add 0030/0031 on the next package bump).

### 107d. m16a flashed to BOOT (2026-11-27)
From TWRP (battery 25 %, Jimmy OK'd): out/a5y17lte-mainline-m16a-boot.img (sha256 6321e56c...b0339, 16435216 B) pushed to /tmp, hash checked on the
phone, dd to by-name/BOOT (mmcblk0p10); read-back sha256 identical on the phone and over adb exec-out on the PC. SYSTEM/USERDATA untouched.
Test next: swipe up from the bottom edge in Settings (should go home), left/right edge swipes.

### 107e. m16a on the phone: edge margin fixed, swipe-up from an app works (2026-11-27)
Booted m16a (BOOT only changed). Resolution registers read back 0x0473 / 0x07bb (1139 / 1979 = size-1 + 60). evtest over 49 strokes: Y range 0..1919,
X range 10..1079 (was Y 30..1889). Bottom-edge swipes now start at Y=1909/1919 (inside the 30 px home-bar strip) and end at Y 4..27; top-edge swipes start at Y=0;
left/right edge swipes reach X 10 and 1079. Jimmy: "it worked" (swipe up from Settings goes home).
Side note: dmesg shows 13x "Zinitix-TS 3-0020: Failed to read in touchpoint struct" (I2C read errors on the bit-banged bus, seen from ~79 s uptime;
not checked whether older images had them; touch itself works). Open: kernel package (APKBUILD r9) still lacks patches 0030/0031 (m16a is a boot image only).

### 107f. Kernel package 7.2-r10 (2026-11-27)
APKBUILD pkgrel 9 -> 10, patches 0030 (zinitix binding edge-margin) and 0031 (zinitix driver) added to source= (exported with git format-patch; the file names are
cut at 52 characters: 0030-...-add-edge-margi.patch, 0031-...-at-the-scree.patch); build-pmos.sh's "every patch must be listed" check passes. Package and rootfs NOT rebuilt
yet (the phone already runs the same code through the m16a boot image, the driver is built in); the next ./build-pmos.sh builds r10.

## 109. Vibration restart: review of what is known (2026-11-27)
Known: gpio-vibrator (gpd2-3, active high) probes, FF_RUMBLE rumbles drive the pad high for the effect length (EVIDENCE 45), no buzz on m9d, m14f, m15x
and also not under the vendor kernel + sec_vib in TWRP; LDO34/LDO35 on made no difference. Contradiction: the BOOT was m14f both before and after the edge
rootfs bump (EVIDENCE 102) while Jimmy remembers a buzz on the old Nura build, so either the old rootfs set something (e.g. a service or PMIC state) that the new one
lacks, or the remembered buzz came from another situation (nothing in git ever had a vibrator driver before m9d, 2026-10-30).
Live read-only checks on m16a: gpd2-3 "out lo" idle; PMU pad-retention area 0x3000-0x3038 readable at 0x3000/3008/3010-301c/3020-3030-303c only (others bus error): 0x3008=0x20000000,
0x3010..0x301c and 0x3030..0x303c=0xffffffff, 0x3020/0x3024=1, 0x3028=0 (the audio retention release at 0x3028 bit 28 reads 0 although audio works, so these values are not a direct pad-state map).
Open: which pad-retention/power group gpd2 belongs to (needs vendor pmu/pinctrl source), and what Jimmy actually felt on the old build.

### 109b. Vendor gpd2 pin code read, long pulse test (2026-11-27)
Vendor pinctrl (~/hadk, read-only, Jimmy OK'd): gpd2 is a normal bank_type_4 bank, 6 pins at 0x120 with eint offset 0x24, the same layout as mainline's exynos7870/7880 table;
the vendor pin driver has no pad-retention code, and the vendor DT has no pin config for gpd2-3 (only the sec_vib node: ldo_type 1, ldo_en gpd2 3; revision 00 used the VDD_MOTOR_3P3 regulator
= LDO35). So the pad/pinctrl side is not the difference to Android; no PMU retention experiment needed.
Long pulse (m16a): python EVIOCSFF FF_RUMBLE strong/weak 0xffff, 3000 ms, played on /dev/input/event1 (gpio-vibrator) twice (01:27:12 and 01:27:43) without errors; Jimmy,
holding the phone: "no buzz, nothing felt". (The first attempt that evening crashed on my own device-name parsing and proves nothing.)
Software side exhausted: pad high for the effect length (EVIDENCE 45), same behaviour as the vendor driver in TWRP, LDO34/35 irrelevant. Remaining: Jimmy's memory of what vibrated on the old build; the motor or its connector.

## 110. Rootfs rebuilt with kernel package 7.2-r10, NOT flashed (2026-11-27)
`./build-pmos.sh` (about 2 minutes: ccache, only zinitix changed): build/pmos/samsung-a5y17lte-root.img, 1873805312 B, sha256 6e52c1805ead47707db552d629ed8e99abbc26c6eeb55054df0a93379c4cb438.
Checks: e2fsck -fn clean (23033 files, 389544/457472 blocks); 898 packages; linux-postmarketos-exynos7880 7.2-r10 in the image's apk db; /lib/modules/7.2.0-a5y17lte present;
vermagic of cfg80211.ko in the image = build/modules = "7.2.0-a5y17lte SMP preempt aarch64" (the .ko files differ in bytes, rebuilt, same vermagic). The touch fix is built in, so the phone behaves
the same with the m16a boot image whether SYSTEM is the old (r9) or the new rootfs; flashing it only makes the package state consistent. Vibration PARKED by Jimmy (EVIDENCE 109/109b).

## 111. Pause for a LineageOS side test (2026-11-27)
Jimmy flashed r10 rootfs to SYSTEM (hash-verified over the full 1873805312 B, EVIDENCE 110) and then announced a side test of unofficial LineageOS 22.2 (Android 15), which will overwrite
BOOT and SYSTEM; the phone is NOT to be touched until he says "re-flash mainline". Before that he backs up EFS/MODEM/PERSIST from TWRP to /media/jimmy/OS/backupa5.
Prepared on the PC (nothing sent to the phone): copies of both images with SHA256SUMS in ~/a5-reflash (m16a boot 6321e56c...b0339, rootfs r10 6e52c180...b4cb438) and
mainline/tools/reflash-mainline.sh (`check` = read-only look, `boot`, `system`; refuses to write if TWRP/by-name/partition sizes differ, e.g. after a repartition).
After the re-flash: ext4-grow to 4.5G, Wi-Fi password again in Phosh, wallpaper again (live gsettings, EVIDENCE 108), host key refresh for 172.16.42.1.

## 112. Mainline re-flashed after the LineageOS test; volume keys dead because the sound server starts too late (2026-11-27)
Re-flash (Jimmy: "re-flash mainline"): TWRP 3.7.0, `mainline/tools/reflash-mainline.sh check` (BOOT 33554432 B, SYSTEM 5083496448 B, both image hashes), `boot` (m16a, verified on the phone and the PC),
`system` (3 pieces through /tmp, then a full read-back: 6e52c180...b4cb438 = the r10 image). Booted: kernel 7.2.0-a5y17lte, ext4-grow to 1241088 blocks (4.5G, 2.9G free), wallpaper installed again
(the PNG had to be fetched from the tablet again, sha256 of the converted file 48b54723...ebe7f as before; kept in ~/a5-reflash/yt3-wallpaper.png), Wi-Fi: Jimmy entered the password. Touch, mountains, swipe-up from an app: Jimmy "works".
Touch IC registers read 0xffff over i2ctransfer while the driver runs (touch works anyway; the earlier 0x0473/0x07bb reads were on a quiet bus): not a fault.
**Volume:** the 22:19 boot had NO pipewire/wireplumber/pipewire-pulse process (the user's openrc default runlevel is empty; nothing starts them), `pactl` was refused, the volume keys reached the kernel
(49 EV_KEY events) but the volume stayed at 40 %. After `rc-service --user pipewire/wireplumber/pipewire-pulse start` the audio worked (tone heard, speaker, 40 %), the keys still did nothing until
`gsd-media-keys` was killed and respawned: then 22 key events moved the sink to 70 %. Cause: the session components (gsd-media-keys, Phosh's volume slider) connect to PulseAudio once at startup.
Fix in `pmos/device-samsung-a5y17lte/a5-phosh-session`: before `exec phosh-session`, loop (<= 10 s) on `rc-service --user pipewire-pulse start` (pulls in pipewire and wireplumber). Installed live in /usr/bin (backup /home/user/a5-phosh-session.orig); to be tested by a reboot, then device package 3-r13 + rootfs.
(Why the 106b reboot test had audio without this is unknown; vibration stays parked.)

### 112b. Volume fix verified over two reboots (2026-11-27)
First fix (start only `pipewire-pulse`) failed after a reboot: `rc-service --user` does not start dependencies, only pipewire-pulse ran (pipewire, wireplumber stopped, `pactl` refused).
Second fix (a5-phosh-session starts pipewire, wireplumber, pipewire-pulse in that order, each with a <= 10 s retry): after `sudo reboot` all three and gsd-media-keys run by themselves
(sink alsa_output.platform-sound.stereo-fallback, Speakers port, 64 % from the saved state, unmuted); Jimmy: the volume keys work well (sink 64 % -> 58 % in the recorded window).
A USB link drop of the phone at 22:58 (no enx interface on the PC for a few minutes, phone NOT rebooted: uptime unchanged) came back after Jimmy replugged; no oops/BUG in dmesg. Device package: file is in the repo (pkgrel still 12; bump to 3-r13 with the next rootfs build).
Vibration un-parked by Jimmy ("lets fix vibrate").

## 113. Vibration: the motor works under LineageOS; what is NOT the difference (2026-11-27)
Jimmy: "it vibrated on lineage" (LineageOS 22.2, universal7880 unofficial, ~/Downloads/a5/boot.img + zip; Lineage kernel/device sources in ~/Downloads/android_kernel_samsung_universal7880 and
android_device_samsung_*; read-only, vibrator parts only). So the motor and its circuit are fine; something in our setup differs.
Lineage boot.img (unpacked copy in the scratchpad): kernel with 35 appended DTBs (rev00..rev05, HWID07, HWID08 for EUR/CAN/KOR, A7 etc.). Every A5 DT from rev01 on has
`sec_vib { ldo_type = <1>; ldo_en = <&gpd2 3 1> }` (rev00: regulator VDD_MOTOR_3P3), identical to ours. Lineage's `drivers/motor/sec_vib.c` is the same as the Sailfish one:
`gpio_direction_output(gpd2-3, 1/0)` only; the HAL is the stock vibrator@1.0-impl over /sys/class/timed_output/vibrator/enable; the S2MU004 haptic block is compiled out (`#if 0`).
Lineage's default pin table sets gpd2-3: function 1 (output), pull-down, drive 0, value 0; ours already is output, pull-down, drive 2 (read live from GPD2 CON/PUD/DRV at 0x139b0120): same function.
Tests that did NOT make it buzz (all m16a, Jimmy holding the phone): 3 s full-strength FF_RUMBLE twice; the same with PMIC LDO10 on (the only LDO that Lineage marks always-on and ours has off; reg 0x35 0x10 -> 0xd0, restored);
three 2-3 s pulses fired by the phone itself while the USB cable was UNPLUGGED (battery only). PMIC LDO map read live (regs 0x2b-0x51); PMU pad-retention groups all read config/status 1; GPIO_MODE regs 0x1300/0x1320 = 0, 0x1340 = 1 (set by the mixer driver).
Vendor release of pad retention (AUD, TOP, UART, MMC0-2, SPI, BOOTLDO: write bit 28 of each OPTION reg) happens in the vendor's low-power exit path; gpd1-4 (touch supply, same pad family) works on our boot, so the gpd2 group is probably not held.
Untried and risky: writing PMU GPIO_MODE / retention bits blind (gpd2-1 is IF_PMIC_RSTB, gpd3-4 the panel reset: a wrong write can reset the PMIC interface or blank the panel).
Decisive next step: boot Lineage once more and dump its live state while the motor runs (regulator_summary, /sys/kernel/debug/gpio, the GPD2 pad registers and the PMU registers via /dev/mem, PMIC LDO map), then diff against ours.

## 114. App store on the phone (2026-11-27, Jimmy: "park it and install software ... app store?")
Vibration parked again (EVIDENCE 113). Installed on the running phone (live apk, SYSTEM write at Jimmy's request): `gnome-software` 51.1 + `gnome-software-plugin-apk2` 0.0.3 (18 packages,
incl. apk-polkit-rs, alpine-appstream-downloader; 916 packages, still 2.9G free). `apk-polkit-server` added to the default runlevel and started; the app catalogue (AppStream metadata of Alpine edge
main/community/testing, 11 MB) downloaded with `alpine-appstream-downloader /usr/share/swcatalog`. Launcher: org.gnome.Software. Not installed: flatpak + gnome-software-plugin-flatpak (available in the repos, optional).
build-pmos.sh: `gnome-software,gnome-software-plugin-apk2` added to extra_packages and apk-polkit-server to the runlevel check loop (the catalogue still has to be downloaded on the phone; a fresh rootfs
therefore has the store but an empty catalogue until `alpine-appstream-downloader /usr/share/swcatalog` has run once; not yet automated).

### 114b. Store verified, Firefox ESR instead of GNOME Web (2026-11-27)
Jimmy: "store works, installed firefox and removed web". On the phone: `firefox-esr` installed through GNOME Software, `epiphany` (GNOME Web) removed; 1.7G used, 2.6G free.
build-pmos.sh extra_packages: `epiphany` replaced by `firefox-esr` so a rebuilt rootfs matches the phone. (Firefox under software rendering without a GPU: performance is the known limit.)

## 115. Back key check (2026-11-27)
Jimmy: the physical Back key does nothing. evtest on the touch-key device (event2, a96t316 firmware 0x0d): 17 Back presses arrive as clean KEY_ESC press/release pairs (the recents key was not pressed in that run, 0 KEY_APPSELECT).
The kernel driver does not allow changing its key codes at runtime (EVIOCGKEYCODE/V2: EINVAL), so a KEY_BACK test would need a DT change + boot image. `wev` (installed, then removed) in the Phosh session: 45 Back presses
received by a Wayland client as `Escape (65307)` with press and release, i.e. the path kernel -> phoc -> client is fine. Jimmy afterwards: "it works in settings now" (no code change was made in between;
the earlier failure was not reproduced, cause unknown). Recents key and Home still to be tried by hand. Nothing changed in the repo.

## 116. YouTube did not load in Firefox: the network rewrites plain DNS for this phone (2026-11-27/28)
Symptom (Jimmy): Wikipedia loads, YouTube does not. Cause found: DNS answers for google.com, youtube.com, facebook.com come back as 62.74.133.x addresses that do not answer (TCP 443 closed, also from the PC),
from the home router 192.168.2.1 AND from 1.1.1.1/8.8.8.8/9.9.9.9 queried directly (nslookup on the phone); AAAA lookups for youtube.com return SERVFAIL (musl getaddrinfo then fails the whole lookup);
the PC gets the real 142.251.x.x addresses from the same servers; wikipedia.org resolves correctly. The phone reaches the real Google IPs fine (TCP 443 to 142.251.151.4 open, wget with a Host header works) and
DNS over HTTPS (https://1.1.1.1/dns-query, accept: application/dns-json) returns the real answers. So something on the path (router/ISP filter, maybe keyed to the phone's random Wi-Fi MAC 72:ac:ec:7f:f4:ca,
permaddr placeholder 00:03:7f:50:00:01) tampers with plain UDP/53 answers for this client; not a phone, MTU or clock problem (MTU 1492 learned on the route, no OOM, 1 GB RAM free).
Fix on the phone (live): `/usr/lib/firefox-esr/defaults/pref/a5y17lte-doh.js` (network.trr.mode 2, uri https://1.1.1.1/dns-query, bootstrapAddr 1.1.1.1) -> Firefox resolves through DoH, Jimmy: "youtube loads now".
Not fixed: every other program (apk, wget, NetworkManager checks) still uses the tampered plain DNS; system-wide fix options: a local DoH/DoT stub (dnscrypt-proxy, stubby, unbound) or changing the router's filter.
Mobile layout: installed `mobile-config-firefox` 5.5.2 (pmOS package: mobile UI tweaks, UA "Mobile;" by default, YouTube rule = Firefox-Android UA so m.youtube.com keeps the mobile site); it ships its own
distribution/policies.json (so my earlier policies.json DoH file was removed in favour of the pref file above). Not yet in the packages (build-pmos.sh / device package) at this point.

### 116b. Rootfs with device package 3-r13 built (2026-11-28), NOT flashed
First try failed at pmbootstrap's `sudo mkdir` (the PC's sudo credential had expired: "a password is required"; the build is not usable without `sudo -v` first). Second run, rc=0: build/pmos/samsung-a5y17lte-root.img,
2205155328 B, sha256 613fb52f2572718ba1669959cb5c1c15e37c10b903181f8aac4969777a0e8518; e2fsck -fn clean (24220 files, 467855/538368 blocks); 909 packages; device-samsung-a5y17lte 3-r13 (a5-phosh-session starts pipewire,
wireplumber, pipewire-pulse), linux-postmarketos-exynos7880 7.2-r10, gnome-software 51.1 + plugin-apk2, firefox-esr 153.8.0 (no epiphany), phosh 0.59.0-r1; runlevel default has apk-polkit-server, polkit, greetd, usbnet,
keyled, bluetooth, btfw. Without mobile-config-firefox and the DoH pref (still to be added to the build). Image is 2.2 GB: the 3-piece flash script still fits the phone's 1.4 GB /tmp (last piece 957 MB).

### 116c. Rootfs with device package 3-r14 built (2026-11-28), NOT flashed yet
Jimmy confirmed YouTube loads (m.youtube.com) and asked for: add the two Firefox changes, then flash. Device package 3-r14: `a5y17lte-doh.js` (Firefox DoH prefs) installed to
/usr/lib/firefox-esr/defaults/pref/; build-pmos.sh extra_packages gains `mobile-config-firefox`. Build rc=0 (the PC's sudo credential had to be refreshed first): build/pmos/samsung-a5y17lte-root.img, 2205155328 B,
sha256 a5841d237746d0222d06c5cffcc1e793d0f31423f3bcc161e5e454ee0fd52b46; e2fsck -fn clean (24290 files, 467938/538368 blocks); 910 packages; device-samsung-a5y17lte 3-r14, linux-postmarketos-exynos7880 7.2-r10,
mobile-config-firefox 5.5.2-r1 (its policies.json present), firefox-esr 153.8.0, gnome-software 51.1, no epiphany; the DoH pref file and the a5-phosh-session PipeWire loop are in the image.
~/a5-reflash now holds this image as samsung-a5y17lte-root.img (the r10 image is kept there as samsung-a5y17lte-root-r10.img); reflash-mainline.sh updated to the new hash (BOOT stays m16a).
After the flash: ext4-grow, wallpaper (live gsettings), Wi-Fi password, store catalogue (`alpine-appstream-downloader /usr/share/swcatalog`), SSH host key refresh.

## 117. Rootfs r14 flashed and set up (2026-11-28)
From TWRP (Jimmy: "1 then 2"): `mainline/tools/reflash-mainline.sh system` wrote build/pmos/samsung-a5y17lte-root.img (a5841d23...52b46) in 3 pieces (152320 + 152320 + 233728 blocks, each hash-checked on the
phone before the dd), then a full read-back: sha256 identical (about 20 minutes; the 2.2 GB image needs longer than the 1.9 GB one). BOOT stays m16a. `adb reboot` from TWRP (the phone was still in TWRP).
Booted: kernel 7.2.0-a5y17lte, pipewire + wireplumber + pipewire-pulse + gsd-media-keys all running by themselves (a5-phosh-session in device package 3-r14), sink Speakers 40 % unmuted, apk-polkit-server started,
Firefox DoH pref file + mobile-config-firefox files present. ext4-grow to 1241088 blocks (4.5G, 2.6G free), wallpaper installed again from ~/a5-reflash/yt3-wallpaper.png (hash 48b54723...) and set live,
store catalogue downloaded (`alpine-appstream-downloader /usr/share/swcatalog`, over the USB/PC route). SSH host key refreshed on the PC. wlan0 DOWN: Jimmy must enter the Wi-Fi password in Phosh.

## 118. GPU bring-up prep: what S-Boot leaves on, and the m17a patch set (2026-11-28, PC-side only, nothing flashed)
Jimmy: "start GPU/Panfrost bring-up prep ... do the PC-side work tonight ... do NOT flash anything yet". Starting points: MrLu1z's branch (read-only clone in the scratchpad; its CMU patch is
mangled and invents CMU_MIF clocks, see the saved review) and the tree itself: **mainline 7.2 here already has `clk-exynos7870.c` with a complete CMU_G3D block and its binding, and Panfrost already
knows `arm,mali-t830`**, so no new clock or GPU driver is needed.
Vendor facts (Lineage kernel `drivers/soc/samsung/pwrcal/S5E7880`, `drivers/gpu/arm/t83x/.../gpu_exynos7880.c`, read-only; PMU/CMU numbers from S5E7880-pmusfr.h/-cmusfr.h): CMU_G3D base 0x11460000 with the same offsets as the 7870
driver (PLL lock 0x000, PLL_CON0 0x100, muxes 0x200/0x204/0x208, dividers 0x400/0x404, gates 0x800-0x808); the "switch" input is CMU_CCORE's G3D switch (div 0x10680460, gate 0x10680860), not CMU_MIF;
power domain control at PMU+0x4000 (config) / +0x4004 (status), "on" value 0xF (`PMU_G3D_SYS_PWR_REG` {0xF,...}); regulator `vdd_g3d` = **BUCK3** (0.5-1.3 V, boot-on, always-on; Jimmy's note said BUCK2); Mali-T830 MP3 at 0x11400000,
SPI 282 job / 283 mmu / 281 gpu; the vendor DVFS table runs 343...1034 MHz all at 900 mV.
Live reads on the phone (m16a/r14, read-only, domain on so the CMU is safe to read): PMU 0x106b4000 = 0xf, 0x106b4004 = 0x3000f (G3D domain ON); CCORE g3d switch div = 1 (/2), gate = 1 -> 399.75 MHz (BUS_PLL/2 = 799.5 / 2);
CMU_G3D: PLL_CON0 = 0xa1570d01 (enabled, locked: M=343, P=13, S=1 -> 26 MHz x 343 / (13 x 2) = **343 MHz**), MUX_G3D_PLL = MUX_SWITCH_USER = bit 12 set, MUX_G3D bit 12 clear (core clock = the G3D PLL), DIV_BUS 0 (/1), DIV_APB 3 (/4),
gates 0x800/0x804/0x808 = 0x3/0x1ff/0x7f (open); PMIC BUCK3 B3CTRL1 = 0x98 (enabled), B3CTRL2 = 0x22 (~0.71 V). So S-Boot leaves the GPU powered, clocked at exactly the vendor's lowest operating point.
Design (m17a, `DECON=1 MILESTONE=m17a ./build-mainline.sh`): no new driver. Patches 0032 (binding: `samsung,exynos7880-cmu-g3d` + `samsung,exynos7870-cmu-g3d` fallback) and 0033 (binding: `samsung,exynos7880-mali` before `arm,mali-t830`);
DT: fixed placeholder clock `gout_mif_cmu_g3d_switch` 399.75 MHz (the 7870 driver's parent name), `cmu_g3d` @11460000, `gpu` @11400000 (core clock CLK_GOUT_G3D_CLK, OPP table with 343 MHz / 900 mV only, `mali-supply` = buck3 = vdd_g3d);
config: PM_DEVFREQ, DEVFREQ_GOV_SIMPLE_ONDEMAND, DRM_PANFROST=m (the module is loaded by hand, nothing autoloads it, and the r14 rootfs does not have it yet). **No power-domain node on purpose:** the domain is already on and a
runtime power-off would make CMU_G3D unreadable (the clock driver reads its registers; reading a powered-down block hangs this SoC). Kernel package 7.2-r11 lists patches 0032/0033 (not built).
Expected first-attempt blockers: GPU hang at the first job (voltage 0.9 V is set by the OPP, the PLL stays 343 MHz); the panfrost probe failing on a missing supply/clock; thermal is unmonitored (no TMU driver): keep tests short.
Result (2026-11-28 01:20): `DECON=1 MILESTONE=m17a ./build-mainline.sh` rc=0, out/a5y17lte-mainline-m17a-boot.img, 16633872 B, sha256 4ce681f30ee08e667dec9e43eb3ef902a8b649777bb1d2976c05bee23ea1511b
(copy with m16a/r14 in ~/a5-reflash, SHA256SUMS updated). Checks: the compiled DTB has `gpu@11400000` (compatible "samsung,exynos7880-mali","arm,mali-t830", SPIs 0x11a/0x11b/0x119 = 282/283/281, core clock = cmu_g3d index 6 =
CLK_GOUT_G3D_CLK, mali-supply = buck3, OPP 343 MHz / 900 mV); .config has DRM_PANFROST=m, PM_DEVFREQ=y, DEVFREQ_GOV_SIMPLE_ONDEMAND=y; build/modules has panfrost.ko (depends: gpu-sched only) and gpu-sched.ko, vermagic
"7.2.0-a5y17lte SMP preempt aarch64" like the other modules. NOT flashed. Tools: `mainline/tools/gpu-test.sh check|load` (check = read-only; load = sync, insmod gpu-sched + panfrost from build/modules, dmesg) and
`BOOT_IMG=~/a5-reflash/a5y17lte-mainline-m17a-boot.img BOOT_SHA=4ce681f3...1511b mainline/tools/reflash-mainline.sh boot` for the BOOT-only flash.
Plan for the morning: Jimmy puts the phone in TWRP; `reflash-mainline.sh check` then `boot` (BOOT only, m16a stays as the fallback); boot; `gpu-test.sh check` (the CMU_G3D clocks must show 343 MHz, buck3 ~0.7 V); only then `gpu-test.sh load`.

## 119. m17a on the phone: Panfrost works, but a GPU job-chain hang appeared and then disappeared (2026-11-28 night)
Jimmy flashed m17a to BOOT (TWRP, `BOOT_IMG=... mainline/tools/reflash-mainline.sh boot`, read-back identical on the phone and the PC) and rebooted; SYSTEM stays the r14 rootfs. Results:
- **Boot clean, read-only check (`gpu-test.sh check`)**: cmu_g3d clocks as predicted from the live registers (fout_g3d_pll 343 MHz, gout_g3d_clk 343 MHz, dout_g3d_apb 85.75 MHz, switch placeholder 399.75 MHz), `vdd_g3d` registered (612 mV idle, 0.5-1.3 V), no clock/CMU errors.
- **First load of gpu-sched + panfrost (`gpu-test.sh load`, the phone has no scp: files piped through ssh): probe OK on the first try**: `panfrost 11400000.gpu: clock rate = 343000000`, `mali-t830 id 0x830 major 0x0 minor 0x1`, `shader_present=0x7 l2_present=0x1` (MC3),
  `[drm] Initialized panfrost 1.6.0`, /dev/dri/renderD128; only "Failed to register cooling device" (no thermal). vdd_g3d then 900 mV with 1 user, devfreq 11400000.gpu at 343 MHz. (CONFIG_MODULE_UNLOAD is off: a loaded panfrost cannot be removed without a reboot.)
- **Mesa 26.3.1 (rootfs already had mesa-dri-gallium): `eglinfo` surfaceless -> "Mali-T830 MC3 (Panfrost)", OpenGL 3.1 / ES 3.1.** glmark2-es2-drm picked the display card (card1, DECON) and used llvmpipe: not a GPU test (tools installed live for the test: mesa-demos, glmark2, gcc, musl-dev,
  mesa-dev; these are on SYSTEM and not in the packages).
- **Own headless test `scratchpad/gputest.c` (EGL surfaceless + GLES2, FBO, N full-screen triangles, glFinish, read one pixel; pushed as gputest2 with W/H/flush args): correct pixels from the GPU** (10 draws 512x512 in 0.016 s).
- **Then a hang**: jobs with more than ~26 draws in ONE job chain hung (25 OK, 28+ failing, deterministic over ~15 minutes): `panfrost: gpu sched timeout, js=1 (fragment), status=0x8, head!=tail`, then after the reset
  `Unhandled Page fault in AS0 at VA 0x0 ... TRANSLATION_FAULT_2 READ, source id 0x4A0` and `js fault, js=0, status=DATA_INVALID_FAULT/JOB_BUS_FAULT`; the pixel read back as 0. Not failing: one huge draw (4096x4096 in 24 ms), 60 draws with a glFinish after each (0.8 ms each), anything up to 25 batched draws.
  IRQs fine (job and mmu counters rise; /proc/interrupts 313/314/315 = gpu/job/mmu). **Not the cause (each tested while it was failing):** voltage (PMIC BUCK3 VSEL 0x50/0x60/0x68 = 900/1000/1050 mV, same result), GPU clock (CMU_G3D DIV_BUS /1, /2, /4, same result),
  SRAM margin and clock gating (SYSREG_G3D EMA regs 0x12/0x12/0x22/0 and DRCG enables, equal to the vendor defaults), the SoC heat (8 busy CPU threads for 70 s, battery 31.2 -> 31.7 C, jobs fine), the device tree (the 7870's gpu node in the same tree is equivalent), the PMIC voltage model (vendor and mainline both: 400 mV + code x 6.25 mV).
- **Then it stopped failing by itself**: after a PAN_MESA_DEBUG=sync run that aborted ("Incomplete job or timeout"), every job from 20 up to 200 draws (64x64) passed 6 out of 6, also after 70 s of CPU load, after a module re-insert attempt, after 30 s idle (runtime PM) and with 850 MB of RAM hogged (free memory 1.2 GB -> 0.37 GB).
  Memory layout for reference (/proc/iomem): RAM at 0x40000000-0x66ffffff (~624 MB) and 0x83c00000-0xffffffff (2 GB); EVIDENCE 47-56 found that the display DMA only reaches low RAM, so a "GPU pages above 0x80000000 hang" theory is still open (the hog test did not provoke it).
Open: what differed during the failing quarter hour (state left by the first heavy run, memory placement, or something timing related). A soak test logging pass/fail with context is running overnight (see EVIDENCE 120).

## 120. ROOT CAUSE of the Panfrost job-chain hang found and fixed (2026-11-28 night, nothing flashed)
Jimmy went to sleep and gave a free run for the night ("keep m17a on BOOT, don't touch SYSTEM, draft any fix patches, document the cause").
**Cause: `# CONFIG_PM is not set` in our kernel, so Panfrost's runtime-resume path (the only place that enables the MMU interrupt mask) never runs; the MMU interrupt mask stays 0 after the probe, and a second bug in
`panfrost_mmu_as_get()` keeps it wrong after the first failure.**
How it was found:
1. A fresh boot reproduced the failure at 39 s of uptime (the earlier "failing then fine" behaviour was the cycle described below, not heat, voltage, clock, memory placement or eMMC I/O; each of those was tested and ruled out, EVIDENCE 119).
   The failing quantity is the number of draws in ONE job chain (> ~26 in 64x64 draws): such a job needs the GPU's tiler heap to grow, i.e. a GPU page fault on the heap (VA 0x2000000) that the kernel must map (`panfrost_mmu_map_fault_addr`, 2 MB at a time, about 3 ms).
2. Diagnostic modules (~/a5-reflash/panfrost-diag.ko/.patch, panfrost-diag2.ko/.patch: prints in the MMU interrupt path, a register dump in the timeout handler, a trace of every write to MMU_INT_MASK; module built in-tree with `make M=drivers/gpu/drm/panfrost modules`, loaded by hand from /tmp, source tree restored):
   at the timeout `MMU_INT raw=1 stat=0 mask=00fe00fe`: the AS0 page fault (AS0 FAULTADDRESS 0x2000000) was pending but the AS0 bits of MMU_INT_MASK were off, so the interrupt was never delivered; after the timeout the GPU reset writes the mask (0xffffffff, reads back 00ff00ff), the same fault fires and is mapped OK in 3 ms (`ret=0 took 3084 us`).
3. Proof from user space: while failing, MMU_INT_MASK read 0x00fe00fe at idle; writing 0xffffffff through /dev/mem (GPU registers at 0x11400000 + 0x2008) made the failing job pass at once.
4. Why the mask is wrong: (a) after the probe it is 0x00000000 (trace: no mask write at probe; `panfrost_drv.c` does `pm_runtime_set_active()` without resuming, `panfrost_mmu_init()` only requests the IRQ, and `panfrost_mmu_reset()` is only called from `panfrost_device_reset()` in the runtime-resume path;
   with CONFIG_PM=n there is no runtime PM at all, `/sys/devices/.../power/runtime_status` does not exist, no suspend/resume cycle ever happens). The first heap-growing job hangs; the 500 ms timeout resets the GPU which sets the mask to ff00ff and the pending fault is served, but a second fault (at VA 0, a queued job after the reset)
   is "unhandled": `as_faulty_mask` = 0x10001 and the thread writes the mask `fffefffe` (readback fe00fe). (b) `panfrost_mmu_as_get()` then re-enables the AS but writes `~as_faulty_mask` BEFORE clearing the bit, so the AS0 interrupts stay masked in the hardware while the driver's flag reads 0 ("faulty=0" with mask fe00fe in the trace).
   Every later heap growth hangs again, every timeout repeats the cycle: self-perpetuating until an attempt happens to leave no stray fault.
Fix (kernel branch a5y17lte, exported as patches 0034/0035, kernel package 7.2-r12 lists them, not built): 0034 `drm/panfrost: enable the MMU interrupts at init` (clear + unmask in `panfrost_mmu_init()`), 0035 `drm/panfrost: unmask a faulty AS after clearing its faulty flag` (clear the bit before writing the mask).
Test of the fixed module (~/a5-reflash/panfrost-fixed.ko, loaded by hand on a freshly rebooted phone at 45 s uptime, m17a kernel unchanged): mask right after the probe 00ff00ff; jobs of 20, 28, 60, 200, 1000, 2000 draws (64x64) and 100 draws (512x512) all correct; mask 00ff00ff afterwards; no sched timeout / js fault / unhandled fault in dmesg.
An overnight soak of the fixed module follows (EVIDENCE below). Both patches are generic and probably worth sending upstream (the as_get ordering is an upstream bug independent of our board; the init part matters for any kernel without runtime PM).
Alternative not chosen: CONFIG_PM=y for the whole kernel (would turn on runtime PM for every other driver). Tools: mainline/tools/gpu-soak.sh + mainline/tools/gpu/{gpu-stress.c,soak.sh,hog.py}; the phone has gcc/musl-dev/mesa-dev/mesa-demos/glmark2 installed live for this (not in the packages).

## 121. Panfrost next steps prepared (2026-11-28 night)
- **phoc/wlroots on the GPU, headless check** (a throwaway instance with `WLR_BACKENDS=headless WLR_RENDERER=gles2 WLR_RENDER_DRM_DEVICE=/dev/dri/renderD128 MESA_LOADER_DRIVER_OVERRIDE=panfrost phoc -C /etc/phosh/phoc.ini -E "sleep 18"`, own XDG_RUNTIME_DIR in /tmp, the real session untouched):
  "Using OpenGL ES 3.1 Mesa 26.3.1 / GL renderer: Mali-T830 MC3 (Panfrost)", the headless output was added, ran 25 s, no panfrost error in dmesg. Only "Failed to obtain a high priority context".
- The display driver (`drivers/gpu/drm/tiny/exynos7880-decon.c`) uses `DRM_GEM_SHMEM_DRIVER_OPS`, i.e. it can import dmabufs of another device (sg_table import), which is what wlroots' multi-GPU path needs
  (render on renderD128, scan out on the DECON card); untested.
- `mainline/tools/phosh-gpu-test.sh try [seconds]`: switches /usr/bin/a5-phosh-session to gles2 on renderD128 (the original is kept in /home/user/a5-phosh-session.gpu-orig), restarts greetd, and after [seconds] a watchdog ON THE PHONE
  restores the original and restarts greetd again; `restore` does it by hand. NOT run (needs Jimmy to look at the screen).
- What a rootfs needs to have the fixed Panfrost: kernel package 7.2-r12 (patches 0034/0035 + CONFIG_DRM_PANFROST=m, panfrost.ko and gpu-sched.ko; built-in dependencies already in m17a) and a modules-load or a udev rule to load it; the module is not autoloaded on purpose so far.
  Needs `sudo -v` on the PC for ./build-pmos.sh (the sudo credential expires).

### 120b. Soak result of the fixed Panfrost module (2026-11-28 night)
Fixed module (panfrost-fixed.ko, patches 0034/0035) on a freshly booted m17a, loaded at 45 s uptime, soak loop running since 60 s (jobs of 20/28/60/200 draws at 64x64 and 60 draws at 512x512 every round,
random 5-60 s gaps, 8 busy CPU threads every 5th round, a 700 MB memory hog every 7th, page-cache fill every 11th): iterations and uptime at the last check: 131 4651  (iterations, seconds), **0 failing jobs, 0 sched timeouts / js faults / unhandled page faults**,
MMU_INT_MASK stays 00ff00ff. The same loop on the unfixed module failed from the first job over 26 draws (first iteration at 39 s of uptime).

## 122. Panfrost fix PERMANENT: rootfs r15 flashed (2026-11-28 morning)
- Built `./build-pmos.sh`: device pkg 3-r15 (adds /etc/modules-load.d/a5y17lte-gpu.conf = `panfrost`), kernel pkg 7.2-r12 (patches 0034/0035). Image 2205155328 B, sha256 1645fc52a2afc05b618a87db6a6fa88ba13db48bbb84235cb95e2148bcfda286, e2fsck clean; copies in ~/a5-reflash (-r15, -r14, -r10). Jimmy gave the OK for the SYSTEM write.
- Flashed from TWRP with `reflash-mainline.sh system` (now takes SYS_IMG/SYS_SHA env overrides): written in 3 pieces, whole-partition read-back = 1645fc52…. BOOT untouched (m17a, read back 4ce681f3… before).
- First boot: panfrost + gpu_sched loaded BY THEMSELVES at 9.4 s ("Initialized panfrost 1.6.0 for 11400000.gpu"), /dev/dri/renderD128 present, clock 343 MHz. Only message of note: "Failed to register cooling device" (no thermal zone for the GPU; harmless). Phosh still renders in software (WLR_RENDERER=pixman, GSK=cairo): the GPU is not used by the desktop yet.
- Soak on the autoloaded module (gpu-stress cases 20/28/60/200 draws, 512 px): every case ok including the 28-draw case that hung before the fix; timeouts=0 faults=0, 0 kernel GPU errors (first 4 iterations; soak left running).
- Redone after the flash: ext4-grow to 1241088 blocks (4.5G), wallpaper (3 gsettings keys), new SSH host key accepted. Still to do by Jimmy: Wi-Fi password; store catalogue.

## 123. Phosh on the Mali-T830: renders fine, but our DECON driver rejects the buffers (2026-11-28 morning)
- Test: `phosh-gpu-test.sh try` = a5-phosh-session with WLR_RENDERER=gles2 on /dev/dri/renderD128 (no pixman/cairo/swrast overrides), greetd restarted, phone-side watchdog revert. Run on r15 + m17a.
- Test-tool bug found and fixed: greetd runs `initial_session` only if /run/greetd.run does not exist, and that file survives `rc-service greetd restart`. Without `rm -f /run/greetd.run` a restart lands on the agreety text login (looks like "the session crashed"). The script now removes it before every restart. (Also: never `pkill -f <text that is in your own ssh command line>`.)
- Result: phoc starts the gles2 renderer on Panfrost without problems (EGL display with dma-buf import/export, GLES2 context, panfrost-job IRQ count rises) but the output never comes up. Log (WLR_DEBUG=1, 2401 repeats in 40 s):
  `[backend/drm/atomic.c:82] connector DSI-1: Atomic commit failed: Invalid argument (flags ATOMIC_TEST_ONLY | ATOMIC_NONBLOCK)` -> "Output test failed, retrying without modifiers" (buffer: 1080x1920 XR24, modifier LINEAR, allocated by GBM on the render node) -> same failure -> `swapchain.c:109 Swapchain for output 'DSI-1' failed test`. Phosh/gnome-session never start, the screen only shows phoc's console text.
- Meaning: the GPU side works; the display path does not accept a buffer allocated by Panfrost's GBM (imported dma-buf from renderD128 into card1). The DECON hand-off driver (EVIDENCE 47-56: shmem shadow planes, copy into S-Boot's framebuffer) has never been fed an imported dma-buf. Not yet determined whether the import (prime), the framebuffer/plane check or the shadow-plane vmap of a Panfrost buffer returns -EINVAL.
- Next steps (no flash needed to look): (1) trace which check returns EINVAL (dynamic debug off in m17a: add a drm.debug=0x1e run or a diag boot image), (2) make the DECON plane accept imported GEM buffers (drm_gem_shmem_prime_import / vmap through the dma-buf, CPU-copy path) or (3) let phoc allocate scanout buffers on the display card and render into them (WLR_RENDER_DRM_DEVICE=card1 does not work: simpledrm/DECON has no render node); the practical fix is (2). Until then Phosh stays on pixman; the session script on the phone is the original again.

## 124. The CPU cores run at ~1000 MHz: no CPU clock driver (2026-11-28)
- Context: Phosh on the GPU (EVIDENCE 123) felt only slightly better. Only phoc is on the GPU; GTK clients (phosh, squeekboard) do not open the render node (see 125 when written), and Firefox faults the GPU (js fault INSTR_INVALID_ENC, ~26/s, only with Firefox's own GL; with LIBGL_ALWAYS_SOFTWARE=1 for Firefox: 0 faults, phoc ~52 jobs/s). A pure-CPU check was missing.
- Measurement (phone, r15 + m17b, /tmp/spd.c: 16 dependent `add` per loop, 1.6e9 adds, A53 latency 1 cycle): every core 0-7 gives 979-1011 MHz. So S-Boot leaves both clusters at ~1014 MHz (vendor table row 9, 800 mV); there is no cpufreq (no /sys/.../cpufreq), nothing raises or lowers it.
- Vendor reference (upstream/k7880 public kernel tree, arch/arm64/boot/dts/exynos7880.dtsi cpufreq node + drivers/soc/samsung/pwrcal/S5E7880): two clusters of 4 x Cortex-A53, cluster 0 = cpu@0..3, cluster 1 = cpu@100..103, both max 2002 MHz (CL1 step 1 = 1924 MHz), 17 steps down to 344.5 MHz. Supply = BUCK1 (S2MPU05) for both. Table (MHz / uV): 2002,1872 -> 1200000; 1794..1482 -> 1100000; 1352..1144 -> 900000; 1014..756.6(CL0)/..845 -> 800000; 676..448.5 -> 800000; 344.5 -> 700000. Boot QoS was 2002 MHz.
- Clock tree (vendor pwrcal S5E7880): CMU_CPUCL0 0x10900000, CMU_CPUCL1 0x10800000; PLL CPUCLn_PLL type 14170 (pll141xx) at +0x0100 (LOCK +0x0000, CON1 +0x0104); muxes CLK_CON_MUX_CPUCLn_PLL +0x0200 (osc / PLL), CLK_CON_MUX_CLK_CPUCLn (PLL path / "switch" path from CMU_CCORE CLKCMU_CPUCLn_SWITCH, used while the PLL is relocked), dividers CLK_CON_DIV_CLK_CPUCLn_{1,2,ACLK,PCLK,ATCLK,...}; PMU CPUCLn 0x10920000/0x10820000, SYSREG 0x10910000/0x10810000.
- Mainline status: drivers/clk/samsung/clk-exynos7870.c has only the CPUCL0/1 TMU/WDT gates in CMU_PERI, no CPUCL CMU. Our DT has cpu nodes (psci) but no clocks/OPP; the PMIC node has no buck1.
- What a cpufreq port needs: (1) a CPUCL0/1 CMU (PLL + the two muxes + dividers, 14170 PLL rate table from pwrcal), (2) BUCK1 (S2MPU05) as a regulator in the DT with the right ramp/range (vsel formula like BUCK3: 400 mV + code*6.25 mV), (3) OPP tables per cluster, (4) cpufreq-dt, (5) CONFIG_CPU_FREQ + PM_OPP; the kernel is CONFIG_PM=n (pm_opp needs PM): switching PM on changes Panfrost's behaviour again (EVIDENCE 120: the MMU mask fix exists because PM=n, and runtime PM would then run), so it must be re-tested; (6) thermal: no TMU driver, 2 GHz without thermal control is a risk, start with a capped table (e.g. <= 1482 MHz at 1100 mV) and watch the battery temperature.
- Risks: wrong voltage/frequency order hangs or damages; reading/writing a powered-off or wrong CMU register hangs this SoC (rule: only the CPUCL CMUs, which are always on, and only after reading vendor code). Nothing written to the phone for this item.
- NEXT (suggested): read-only dump of CMU_CPUCL0/1 PLL/mux/div registers and BUCK1 vsel (S-Boot's state) to confirm 1014 MHz and the divider layout, then write the CMU driver.

## 125. GTK clients on the GPU session (2026-11-28)
- GTK4 apps DO use the Mali: gnome-calculator under the gles2 phoc session opens /dev/dri/renderD128 (3 fds), maps libgallium-26.3.1 (Panfrost), "Using renderer 'GskGLRenderer'", OpenGL ES 3.1 via EGL (GDK_DEBUG=opengl,dmabuf: dmabuf main device 226:128), 0 js faults, panfrost-job IRQs ~290/s while it starts.
- Phosh and squeekboard do NOT use GL: they map no EGL/gallium and open no render node (GTK3 on Wayland has no GL renderer: always cairo on the CPU). So in the GPU session only phoc's compositing and GTK4 apps are accelerated; Phosh's own shell drawing stays software. Nothing wrong to fix here.
- Firefox is the only client that faults the GPU (EVIDENCE 123 notes); its launcher is overridden on the phone only (~/.local/share/applications/org.mozilla.firefox-esr.desktop: LIBGL_ALWAYS_SOFTWARE=1 MESA_LOADER_DRIVER_OVERRIDE=swrast), not in the packages.
- Conclusion: the general lag is mostly the CPU at ~1 GHz (EVIDENCE 124) plus Phosh's software drawing; the GPU is not the bottleneck.

## 126. CPU clock and CPU supply dump: S-Boot's state, read-only (2026-11-28)
- Method: /tmp/cpudump.py on the phone (r15 + m17b, normal boot, as root): mmap of /dev/mem, read-only, one 32-bit read at a time, each register name written and fsynced to a file BEFORE the read (so a hang would show where). No hang; both CMU_CPUCL0 (0x10900000) and CMU_CPUCL1 (0x10800000) are always on and readable. BUCK1/BUCK3 read with `i2cget -f -y 1 0x66 <reg>` (SMBus byte read on the bus the PMIC driver owns).
- Both clusters identical:
  | reg | offset | value |
  | PLL_LOCK | 0x000 | 0x000001c2 |
  | PLL_CON0 | 0x100 | 0xa0750300 = enabled, locked, M=117 P=3 S=0 -> fout = 26 MHz x 117 / 3 = **1014 MHz** |
  | PLL_CON1 | 0x104 | 0x0100f380 |
  | MUX_PLL / MUX_SWITCH_USER / MUX_CLK | 0x200 / 0x204 / 0x208 | 0x00201000 / 0x00201000 / 0x00200000 (STAT 0x600/0x604/0x608: 0x2000 / 0x2000 / 0x1000) = the PLL path, not the CCORE switch path |
  | DIV_1 / DIV_2 | 0x400 / 0x404 | 0 / 0 |
  | DIV_ACLK / PCLK / ATCLK / PCLKDBG | 0x408..0x414 | 1 / 7 / 7 / 7 |
  | DIV_CNTCLK / RUNMON / HPM / PLL | 0x418..0x424 | 3 / 3 / 7 / 1 |
- The PLL input is 26 MHz (vendor rate table: 1794 MHz = M207 P3 S0, 1001 MHz = M154 P4 S0, same as 26 x M / (P x 2^S)). The 1014 MHz equals the measured ~1000 MHz of EVIDENCE 124 and vendor table row 9 (800 mV). The core clock is the PLL output directly (DIV_1/DIV_2 = 0).
- PMIC S2MPU05 at 0x66 on i2c-1 (i2c-gpio-pmic): B1CTRL2 (0x1b, BUCK1 = CPU supply) = 0x3f = code 63 -> 400 mV + 63 x 6.25 mV = 793.75 mV (vendor: 800 mV at 1014 MHz, the sub-6.25 mV rounding is the register step). B3CTRL2 (0x21, vdd_g3d) = 0x50 = 900 mV, which checks the formula against the GPU's known 900 mV. B1CTRL1 = 0x59, B2CTRL1/2 = 0xd8/0x38, B3CTRL1 = 0x98 (enable fields differ between rails; BUCK1's low byte 0x59 is not the 0xC0 "on" pattern of BUCK2, so its enable mode needs a look at the datasheet-equivalent in the vendor driver before the DT node sets always-on).
- Voltage codes for the vendor OPP table (code = (uV - 400000) / 6250): 1200 mV = 0x80, 1100 mV = 0x70, 900 mV = 0x50, 800 mV = 0x40 (we saw 0x3f), 700 mV = 0x30.
- Meaning for the driver: S-Boot sets the PLL at 1014 MHz, locked, and the PLL path is selected; changing frequency means (a) raise BUCK1 first when going up, (b) move to a known rate by relocking the PLL (the vendor way uses the CCORE switch path while the PLL relocks: set CPUCLn_MUX_CLK to the switch input, program PLL_CON0 M/P/S, wait for lock, switch back), (c) lower BUCK1 after going down. Nothing was written to the phone.

## 127. CPU clock driver + cpufreq-dt written and built, NOT flashed (2026-11-28)
- Kernel patches (a5y17lte branch, mainline/patches): 0037 binding (samsung,exynos7880-cmu-cpucl0/1 + clock IDs, clocks oscclk + switch), 0038 clk-cpu.c `CPUCLK_LAYOUT_E7880` (cores move to the CCORE switch path while the PLL relocks; DIV_1 at 0x400 ratio 2 above 1014 MHz, raised before an increase, lowered after a decrease, so ACLK/PCLK/ATCLK never exceed their boot rates), 0039 clk-exynos7870.c: CMU_CPUCL0/1 (pll_1417x with a rate table, muxes mout_cpuclN_pll (NO_REPARENT: never selects the oscillator) and mout_cpuclN_switch_user, cpuclN_clk = CPU_CLK). PLL M/P/S (26 MHz in, VCO kept 1-2 GHz): 1482=171/3/0, 1352=156/3/0, 1241.5=191/4/0, 1144=132/3/0, 1014=117/3/0, 962=222/3/1, 845=195/3/1, 756.6=291/5/1, 676=156/3/1, 546=126/3/1, 448.5=207/3/2.
- DT (mainline/dts): cmu_cpucl0@10900000 / cmu_cpucl1@10800000, fixed clocks "gout_mif_cmu_cpuclN_switch" = 799.5 MHz (measured, EVIDENCE 126), cpu0-7 with clocks + operating-points-v2 (per-cluster tables, opp-shared, clock-latency 300 us), board: buck1 = "vdd_cpu" (window 700..1100 mV, settling time 150 us up/down, NO always-on/boot-on so the kernel never rewrites B1CTRL1), cpu-supply = buck1 on all 8 CPUs. The two clusters share the rail: the regulator core keeps the highest request of all consumers.
- OPP table (capped, vendor voltages): 1482 MHz @1100 mV; 1352/1241.5/1144 @900 mV; 1014/962/845/756.6/676/546/448.5 @800 mV. 1586-2002 MHz (1100/1200 mV) and 344.5 MHz (700 mV; the switch path runs at 799.5 MHz during a relock, so nothing below 800 mV) are left out on purpose: no thermal driver yet.
- Config: CPU_FREQ, CPUFREQ_DT, governors performance/powersave/userspace/ondemand/conservative, default governor USERSPACE (boot behaviour unchanged: stays at 1014 MHz until a frequency is set), PM_OPP=y; CONFIG_PM is still OFF, so Panfrost's validated behaviour (EVIDENCE 120) is unchanged.
- Build: `DECON=1 MILESTONE=m18a ./build-mainline.sh` rc=0, no warnings from the new code. out/a5y17lte-mainline-m18a-boot.img, 16705552 B, sha256 561dd277220561d819eb40a471f1b659ef8919b7008c20459c43caec2f7febd1 (copy in ~/a5-reflash). Kernel package 7.2-r14 lists 0037-0039. Nothing written to the phone.
- Test plan for m18a (BOOT only, Jimmy's OK needed): (1) boot, check dmesg (cmu cpucl probe, cpufreq-dt policy0/policy4, no regulator errors), B1CTRL2 still 0x3f and B1CTRL1 still 0x59, uptime stable; (2) with the userspace governor step each cluster up one OPP at a time (448.5 ... 1014 first, then 1144, 1241.5, 1352, 1482), after each step read B1CTRL2 (expected code (uV-400000)/6250), run /tmp/spd (EVIDENCE 124), watch dmesg and the battery temperature; stop at the first anomaly; (3) then ondemand; (4) rerun the Panfrost soak. Risks: a hang at a frequency/voltage step (recovery: force power off, then TWRP route), no thermal limit.

## 128. m18a on the phone: CPU clock driver works; shared-rail OPP bug found; m18b (2026-11-28)
- m18a flashed (BOOT only, read-back 561dd277…). First boot: cpufreq-dt up, policy0 (cpu0-3) and policy4 (cpu4-7) at 1014000, userspace governor, 11 OPPs (448.5-1482 MHz), B1CTRL2 still 0x3f; B1CTRL1 read 0x58 (was 0x59 on the previous boot; never written by us, treated as a status bit).
- Frequency changes with unchanged voltage (800 mV): cluster 0 and cluster 1 each 1014 -> 845 -> 1014 MHz via scaling_setspeed. The PLL relock through the switch path works: measured with /tmp/spd.c 840 / 843 MHz at 845 and 1009 / 1011 MHz at 1014. B1CTRL2 = 0x40 (800 mV, the OPP request replaced S-Boot's 793.75 mV). No kernel messages, battery temperature 30.6 C.
- Step to 1144 MHz (900 mV) FAILED safely: `vdd_cpu: Restricting voltage, 900000-800000uV`, `_set_opp_voltage: failed to set voltage (900000 900000 900000 mV): -22`, cpufreq `Failed to change cpu frequency: -22`. Cause (my DT): `opp-microvolt = <800000>` makes each cpu a consumer of the shared BUCK1 with an exact range [800000, 800000]; cluster 1's request blocks any other voltage. Frequency stayed at 1014 MHz, nothing was changed on the phone.
- Fix (m18b, DT only): every CPU OPP now `opp-microvolt = <target target 1100000>` (min = target, max = the 1.1 V cap), so the regulator core uses the highest minimum of the two clusters. The GPU OPP is unchanged (`<900000>`). `DECON=1 MILESTONE=m18b ./build-mainline.sh`, out/a5y17lte-mainline-m18b-boot.img, sha256 d7520635e08ae1807b71133ae1dc938998a3dab5b85a01de1a3ee65af6d85750 (copy in ~/a5-reflash). Not flashed yet.

## 129. m18b on the phone: voltage steps work; DIV_1 is in the core path; m18c (2026-11-28)
- m18b flashed (BOOT only, read-back d7520635…). With `<target target 1100000>` OPP voltages the first voltage step works: cluster 0 1014 -> 1144 MHz: B1CTRL2 = 0x50 (900 mV), no kernel messages, battery 30.4 C. BUT /tmp/spd measured only 563 MHz at "1144 MHz": my cfg table set CLK_CON_DIV_CLK_CPUCL0_1 (0x400) to ratio 2 above 1014 MHz, and that divider is in the path of the cores themselves (not only of ACLK/PCLK): 1144 / 2 = 572. Going back to 1014 MHz restored DIV_1 = 0 and 1009 MHz.
- The vendor code never changes these dividers while scaling (S5E7880-dfs.c only switches mux/PLL; the vendor kernel runs 2 GHz with S-Boot's divider values), so ACLK/PCLK/ATCLK simply follow the core rate. m18c: every cfg entry has div0 = 0 (ratio 1), comments in clk-cpu.c / clk-exynos7870.c corrected, patches 0038/0039 re-exported (history rewritten with fixup + autosquash; commit message of 0038 reworded).
- m18c: `DECON=1 MILESTONE=m18c ./build-mainline.sh`, out/a5y17lte-mainline-m18c-boot.img, sha256 c9cf4caf09f7fb7fc69573cb199ef2b721d31ed98552de96577ff8297b5c6b92 (copy in ~/a5-reflash). Not flashed yet. Note for the test: with ratio 1 ACLK = f/2 (741 MHz at 1482) and PCLK = f/8 (185 MHz), above the 507/127 MHz S-Boot runs them at; the vendor kernel does the same at higher rates, but watch for hangs at 1241.5 and above.

## 130. m18c on the phone: CPU frequency scaling works up to 1482 MHz (2026-11-28)
- m18c flashed (BOOT only, read-back c9cf4caf…). With DIV_1 at ratio 1 the measured speed follows the setting (/tmp/spd, 1 add/cycle): 1144 -> 1137 MHz, 1241.5 -> 1232, 1352 -> 1340, 1482 -> 1460 (cluster 0) / 1445 (cluster 1). Supply (B1CTRL2): 0x50 (900 mV) for 1144-1352, 0x70 (1100 mV) for 1482, 0x40 (800 mV) at <= 1014; with both clusters at different OPPs the rail follows the highest request.
- Full load (8 busy cores, both clusters 1482 MHz, 60 s): stable, battery temperature 31.1 -> 31.6 C, rail 1.1 V, no kernel messages, cores still 1476-1480 MHz afterwards.
- Relock stress: 640 transitions on cluster 0 (16 OPP jumps x 40 rounds, in a mixed order, cluster 1 moving to the complementary OPP at each step): 0 mismatches, no messages.
- ondemand (both policies): idle 448.5-546 MHz at 800 mV; under 8-core load both clusters reach 1482 MHz / 0x70 within 3 s and fall back to 448.5 MHz / 0x40 afterwards; time_in_state shows all steps used. Nothing in dmesg.
- Not done: 1586-2002 MHz (needs a thermal story first: only the battery temperature is visible; no TMU driver), 344.5 MHz, schedutil, the Panfrost soak with the new kernel, idle states (cpuidle), a rootfs with this kernel package. Default governor in the config changed from userspace to ondemand (next image); the running m18c still has userspace as default, ondemand was set by hand through sysfs (lost at reboot).

## 131. m18d built (ondemand default, schedutil available) and first audio findings (2026-11-28)
- Jimmy's feedback with ondemand set by hand: key-press latency (first "147" slower than the second: ondemand ramp-up from 448 MHz), occasional stutter scrolling GNOME Software, occasional audio crackle (pre-existing, from before the CPU work).
- m18d: `DECON=1 MILESTONE=m18d ./build-mainline.sh` rc=0, out/a5y17lte-mainline-m18d-boot.img, 16707600 B, sha256 b20e61f409d8372a5250289c61f9cf2130bdc1cbf53d613adefed6010a6650e8 (copy in ~/a5-reflash). Same as m18c plus CPU_FREQ_DEFAULT_GOV_ONDEMAND=y (default governor) and CPU_FREQ_GOV_SCHEDUTIL=y (selectable at run time through scaling_governor, to compare with ondemand). Not flashed yet.
- Audio, first look (live phone, read-only): PipeWire (pipewire, wireplumber, pipewire-pulse via OpenRC user services) runs with NO realtime scheduling: its data-loop thread has policy 0 (SCHED_OTHER), nice 0; `Max realtime priority` limit = 0; no rtkit installed (/usr/libexec/rtkit-daemon missing), no /etc/pipewire override; default quantum 1024 @ 48000 Hz; the card is the simple-card "A5-Test" (PL330 + I2S). pw-top/pw-cli are not installed, so xruns cannot be counted yet. With a normal-priority audio thread any busy core (or a low CPU clock under ondemand) can delay a refill and give a crackle: the most likely cause, to be confirmed by measuring xruns with and without a realtime audio thread.

## 132. Governor comparison (m18d, 2026-11-28)
Test: burst of fixed work on cpu0 after 0.7 s idle, median of 9 (extra time over `performance`). Tools: ramp.c/burst.c (scratchpad, not in git).
- ondemand up_threshold 95 / 60 / 30: +8 / +6 / +5 ms on a 3 ms burst, +9 ms on 11 ms, +12 / +10 / +9 ms on 32 ms. sampling_rate cannot go below 8000 us (write rejected: tick floor).
- schedutil: jumps to ~900 MHz in 2 ms but needs 60-85 ms to reach 1482; 11 ms burst = 35.8 ms (worse than ondemand), 108 ms burst slightly better (111 vs 118).
- ondemand 60 with scaling_min_freq 676 MHz: 3 ms burst +4 ms, 11 ms +9; with 1014 MHz: +1.5 / +6 / +6 ms (idle power cost not measured).
- Conclusion: ondemand beats schedutil for short input bursts; lower up_threshold and a higher minimum clock shave a few ms, none removes the ~one-sample (8 ms) delay.

## 133. Audio underrun test, first round (m18d, 2026-11-28)
Method: stop the user's PipeWire services, run pipewire/wireplumber/pipewire-pulse by hand with PIPEWIRE_DEBUG=2 and a log file, play a 45 s tone with paplay (sink muted) while 6 busy loops run, count xrun/underrun lines. PULSE_LATENCY_MSEC 40, 10, 5, 2: 0 xrun lines every time. No PipeWire diagnostic tools on the phone, and /proc/asound has no pcm entries, so xruns can only be seen in the PipeWire log.
Realtime: with `ulimit -r 95` + setpriv (chrt -f works as user), the data-loop thread still reported SCHED_OTHER; module-rt logged "could not set nice-level to -11: Permission denied" (RLIMIT_NICE is 0). Not yet understood whether that blocks the RT switch. Services were restored through rc-service afterwards.
Open: the crackle was heard under real use (Phosh, GNOME Software), not under synthetic load; a log-based test may miss non-xrun causes (I2S/PL330 buffer position, 512 x fs clock). Next: reproduce while an app is scrolling, set rlimit rtprio+nice for the user in the device package (limits.conf / rc_ulimit), check data-loop becomes SCHED_FIFO, compare.

## 134. PipeWire realtime through the pipewire group (2026-11-28)
The pipewire package already ships /etc/security/limits.d/25-pw-rlimits.conf (@pipewire: rtprio 95, nice -19, memlock) and the group pipewire (gid 105) exists but was empty. `addgroup user pipewire` on the phone: a NEW login then has `ulimit -r` 95 / `-e` 39 (pam_limits works through base-session), and a hand-started PipeWire's data-loop.0 thread becomes SCHED_FIFO (was SCHED_OTHER). 5 ms latency under 6 busy loops: still 0 xrun lines (no reproduction of the crackle yet).
Made permanent in build-pmos.sh (install_user_groups now includes pipewire); NOT yet built or tested on a fresh rootfs. The running phone needs a new login (greetd restart or reboot) so the user services inherit the limits.

## 135. Audio crackle bisect (2026-11-28)
- Realtime PipeWire (EVIDENCE 134) did NOT cure the crackle; PipeWire's buffer is ~680 ms, so scheduling is not the cause.
- Direct `aplay -D hw:0,0` (PipeWire stopped), 48 kHz S16 stereo, large and small buffer: clean. Through PipeWire: crackle (tone and YouTube).
- PipeWire format is the same (S16_LE, 2 ch, 48000, period 1024 x 32, tsched on). Its own log shows 0 xruns/underruns in every run (also under load, 2-40 ms latency, CPU on `performance`).
- wireplumber rule `api.alsa.disable-tsched = true`: crackle gone but sound "like fast-forward"/wrong speed (IRQ-driven wakeups give wrong position). `disable-mmap`: no change.
- `api.alsa.period-size = 256, period-num = 8` (~/.config/wireplumber/wireplumber.conf.d/51-a5-alsa.conf on the phone, still there): one tone was clean right after the restart, later tones (48 and 44.1 kHz, also on `performance`) crackled again; YouTube still crackles.
- Hypothesis now: PL330 cyclic DMA / I2S position reporting (hw_ptr granularity or residue) that PipeWire's timer-driven writes depend on; aplay is immune (IRQ/blocking writes). Next: read the DMA residue/pointer behaviour in the pl330 driver and the I2S dai, test `snd_pcm` pointer from a small C program (hw_ptr vs time), try `api.alsa.headroom`.
- Side effect found: my test scripts left the sink volume at 0; restored to 0.48.

## 136. THE SOUND CARD RUNS AT 81.3 kHz, NOT 48 kHz (2026-11-28)
mainline/tools/pcm-position.c (C, alsa-lib-dev live-installed on the phone; PipeWire stopped): opens hw:0,0 at 48000 Hz S16 stereo, writes as the buffer drains, samples the reported position (written - delay) every 1 ms for 6 s.
Result, identical for period x periods = 256x8, 1024x4, 1024x32: the position advances at 81328.5 frames/s (fit over 5000 samples, residual under 10 frames, never backwards, no xruns), i.e. 1.694 x the 48000 Hz that was requested. The position counter is smooth (steps <= 300 frames, ~one per 1 ms sample), so it is not a granularity problem: the hardware simply consumes audio 1.69 x too fast.
Consequences: everything plays 1.69 x too fast / too high (a tone still sounds "clean", YouTube sounds like fast-forward), and PipeWire's 48 kHz timer clock cannot keep up with the card's clock, which is the crackle. This also explains why disable-tsched sounded like fast-forward.
So the earlier crackle hypotheses (scheduling, mmap, period size, DMA position) were wrong; the cause is the I2S/audio clock tree (see NEXT in CLAUDE.md: "the 512 x fs I2S clock"). Next: read how 148a0000.i2s, the CMU_AUD (or fixed-clock stand-ins) and the card's mclk-fs/bitclock settings produce the bit/master clock, measure the real clock rate, fix the DT/driver so 48 kHz audio is 48 kHz.

## 137. Where the 81.3 kHz comes from: I2S RCLK is the APB bus clock, not AUD_PLL (2026-11-28)
Read-only registers while playing (/dev/mem): CMU_DISPAUD AUD_PLL = 98.304 MHz (0x148d01c0 = 0xa01e0103), MI2S mux (0x234) = AUD_PLL, MI2S div = 1, mixer div (0x410) = 3 (all as S-Boot left them). I2S (0x148a0000): IISCON 0x8040c305, IISMOD 0x00400000, IISPSR 0x8700 (PSR_EN, prescaler 8). With the exynos7 variant layout (i2s.c i2sv7_regs: bfs 0, rfs 4, rclksrc bit 11, mss bit 12, cdclkcon bit 22) that is: master, RCLK 256 fs, BCLK 32 fs, RCLKSRC bit 11 = 0, CDCLK bit 22 set.
Arithmetic: measured 81328.5 Hz x 256 fs x 8 (PSR) = 166.56 MHz = DISPAUD_BUS (333 MHz) / DIV_APB (2): with IISMOD[11] = 0 the I2S takes the APB ("iis") clock as RCLK source, NOT the MI2S/AUD_PLL clock the driver assumes (DT fixed clocks "98.304 MHz" for both iis and i2s_opclk*, so the driver computes PSR = 98.304 MHz / 48000 / 256 = 8; the real 166.56 MHz / 8 / 256 = 81.3 kHz). Ratio 166.56/98.304 = 1.694.
Tests with the stream prepared (pcm-position.c POKE hook + a /dev/mem write of IISMOD): setting IISMOD[11] = 1 (opclk path), also with bit 22 cleared, stops the I2S completely (0 frames/s), so the CODCLK input path (AUD_PLL -> MI2S mux -> div -> gates -> I2SCODCLKI) delivers no clock yet. Setting the bit mid-stream also stalls it. The driver restores IISMOD from its saved copy on runtime resume, so an idle write is lost.
Consequence: 48 kHz can't be exact from 166.56 MHz (166.56 MHz / 48000 = 3470 = 2 x 5 x 347: no 256/384/512 x PSR 1..64 fit). Two ways: (a) make the opclk path work (find why the I2SCODCLKI clock does not arrive: CDCLK direction, an enable in the audio SYSREG, the clock gate state in 0x82c, the 'dispaud_mi2s_aud' vs 'd1_i2s' roles); (b) change the DISPAUD bus rate so 166.56 MHz becomes a multiple of 256 x 48000 = 12.288 MHz (e.g. 196.608 MHz), which also affects the display bus.
Needs the vendor ASoC machine driver (not in the k7880 tree) or experiments with a patched kernel; nothing here is flashed.

## 138. RCLKSRC is IISMOD bit 10: 48 kHz exactly (2026-11-28)
Writing IISMOD bit 10 (xor 0x400) with /dev/mem 2 s into a running stream: the position rate goes 81328 -> 69262 -> 47999 frames/s (exact 48 kHz, stable for 3+ s). Bits 11 and 22 (the exynos7 layout in i2s.c) only stop the I2S. So this I2S has the exynos5420 (v6) register layout (rclksrc 10, mss 11, cdclkcon 12), not the exynos7 one the DT used.
m19a (DECON=1 MILESTONE=m19a, 16707600 B, sha256 12945390…7b095, NOT flashed): i2s0 compatible = samsung,exynos5420-i2s; the I2S clock provider is enabled (#clock-cells) and `assigned-clock-parents` picks the MI2S clock for the RCLK_SRC mux; i2s_opclk0 = new fixed clock (APB bus, 166.56 MHz), i2s_opclk1 = the 98.304 MHz MI2S clock, so the driver divides the right clock (PSR 8 -> 48 kHz).
Test after flashing: mainline/tools/pcm-position.c with PipeWire stopped must report ~48000 frames/s, then a tone / YouTube through PipeWire.

## 139. m19a result and m19b (2026-11-28)
m19a booted but still ran at 81.3 kHz: the boot log has a clk_disable/clk_unprepare WARN in i2s_set_sysclk() called from simple_init_dai(): simple-audio-card calls snd_soc_dai_set_sysclk(RCLKSRC_0) for the I2S's first DT clock, and the driver then reset IISMOD[10] to 0 (APB clock) and released an op_clk the clock provider had not enabled, undoing the assigned-clock-parents.
Patch 0040 (ASoC: samsung: i2s: keep the RCLK source chosen in the DT): ignore RCLKSRC_0/1 requests when the CLK_I2S_RCLK_SRC clock is exposed (the same rule i2s_set_fmt() already follows). Kernel package pkgrel 15 (not built as a package yet).
m19b = m19a + 0040: out/a5y17lte-mainline-m19b-boot.img, sha256 8e1521ec…8d48e, NOT flashed. Check: no WARN, pcm-position ~48000 frames/s.

## 140. m19b: the sound card runs at 48 kHz (2026-11-28)
m19b flashed (BOOT only, hash verified on phone and PC). Boot log: no WARN/Call trace. mainline/tools/pcm-position.c, PipeWire stopped: 48002/47999 frames/s (fitted 47999.5), no xruns, step sizes <= 64 frames (was 81328 frames/s with 1.69 x too fast, EVIDENCE 136).

## 141. Audio confirmed clean (2026-11-28)
Jimmy, on m19b: the PipeWire tone and YouTube are clean (no crackle, normal speed). Root cause chain: I2S RCLK from the APB clock (81.3 kHz instead of 48 kHz) -> PipeWire could not follow the card's clock. The PipeWire changes tried on the way (realtime through group `pipewire`, wireplumber 256 x 8 periods) were NOT needed; the realtime group stays as a harmless improvement, the period rule is to be removed from the phone.

## 142. Phosh session ends on its own (2026-11-28, open)
Twice the Phosh session vanished with greetd showing its login screen (first while Firefox played YouTube, second ~10 min after boot, idle). No kernel message, no OOM/segfault, no log file anywhere (Phosh's stdout/stderr go nowhere). Restarting pipewire/wireplumber/pipewire-pulse by hand while Phosh runs does NOT kill it (tested once with a log), so that earlier guess is not confirmed.
Live on the phone only (not in git): /usr/bin/a5-phosh-session redirects `exec phosh-session >> /tmp/phosh-session.log 2>&1` to catch the next crash (copy of the original in /root/a5-phosh-session.orig). Read /tmp/phosh-session.log after the next drop; revert before the next rootfs.

## 143. Double key press = touch contact bounce (2026-11-28)
Symptom (Jimmy): tapping "4" types 44. evtest on /dev/input/event0 (Zinitix) while tapping 5+ times: most taps are one clean BTN_TOUCH down/up (80-225 ms), but some taps show a lift-off and a new touch at the SAME place within 8 ms: e.g. tracking id 254 down 338,1226 -> up after 30 ms -> id 255 down 8 ms later (1224) -> up after 8 ms -> id 256 down 23 ms later (337,1225); and id 261 down 326,874 -> up after 8 ms -> id 262 down 8 ms later at 325,873. One scan interval is ~7.6 ms: the controller drops the contact for one scan and reports it as a new touch. Not a keyboard repeat.
Fix: patches 0041 (binding `zinitix,release-debounce-ms`) and 0042 (driver: a lift-off is held back for that time, a contact reappearing within 60 units continues the old touch, otherwise the touch ends when the time runs out; slots kept alive in each frame because of INPUT_MT_DROP_UNUSED; flushed on stop). DT: `zinitix,release-debounce-ms = <25>`. Kernel package pkgrel 16 (not built as package).
m19c = m19b + 0041/0042 + DT: out/a5y17lte-mainline-m19c-boot.img, sha256 847199313d33…051dd, NOT flashed. Check: tap "4" 30 times, no 44; tap response should feel the same (release arrives 25 ms later).

## 144. m19c did not stop the double taps; m19d (2026-11-28)
m19c booted fine; Jimmy: 30 taps on "4", it still doubles. evtest on m19c: bounces still there, e.g. id 49 down, up 7.5 ms later, id 50 down 7.5 ms after that (no 25 ms hold seen). Reason: the controller does not only report an UP; sometimes the contact is just missing from one scan, and INPUT_MT_DROP_UNUSED in input_mt_sync_frame() then lifts the slot at once. Also one gap was ~40 ms (id 47 -> 48).
m19d: patch 0042 reworked (checkpatch clean): per-slot `active` flag, a contact missing from a scan is treated as a held-back lift-off too, a lift-off for a slot that was never active is ignored; DT `zinitix,release-debounce-ms = <50>`. Kernel package pkgrel 17. Image out/a5y17lte-mainline-m19d-boot.img, sha256 a62e5c29…799b3, NOT flashed (m19c on the phone now).

## 145. m19d fixes the double taps (2026-11-28)
m19d flashed (BOOT only, hash verified on phone and PC), boots clean. Jimmy: "4" and "7" tapped 30 times each, no doubles. (m19c, 25 ms hold for explicit lift-offs only, still doubled; the controller also leaves a contact out of single scans.) Not checked: whether taps feel slower (release is held back up to 50 ms), fast typing of the same key twice.

## 146. Numbers keypad: every other digit doubled; root cause = EXIST-only frames (2026-11-28)
After m19d Jimmy still had trouble on the numbers keypad: typing 1234567890 gave 1223445667889900 (2, 4, 6, 8, 9, 0 doubled). First captures were empty (evtest/libinput need root; event numbers change between boots: event0 was the touch-key pad on one boot, the touchscreen on another).
libinput debug-events (libinput-tools installed live, removed again) showed lift + re-touch pairs 8-30 ms apart at the same place in ~5 of 25 taps although the m19e trace (dev_printk per scan) showed no early release. Comparing both from the same run: the controller sends the second scan of nearly every touch with sub_status 0x01 (contact exists, no DOWN/MOVE/UP bit; 20 such frames in a 65-touch run). zinitix_report_finger() returned early on it, the slot was not reported in that frame, and INPUT_MT_DROP_UNUSED in input_mt_sync_frame() lifted it; the next scan (0x05) started a new touch = a double tap. m19c/m19d had only merged explicit lift-offs and missing contacts.
Fix (patch 0042 amended, m19f): a frame with only the EXIST bit keeps an active, not held-back slot alive at the reported position; and a re-touch within 30 ms of a held-back lift-off continues the old touch at any position (the 60-unit far-jump rule applies only after 30 ms). m19e = m19d + per-scan trace (not in git). m19f: out/a5y17lte-mainline-m19f-boot.img, sha256 37320b07108e41f6e4bc63f20129d71bac07a7123d47a15e19b62f2e66dd1d36, flashed BOOT only, hash verified on phone and PC.
Result: Jimmy tapped 1234567890 slowly and retried 2, 4, 6, 8, 9, 0: no doubles, no wrong digits, no missing taps. Confirmed.

## 147. Vibration: pad-retention release experiment, no buzz; parked again (2026-11-28)
Jimmy chose the "blind PMU experiment" (no Lineage re-flash). Source reading first: Lineage's A5 DTs (rev 01+) have the same `sec_vib { ldo_type = <1>; ldo_en = <&gpd2 3 1> }` as ours, the HAL is stock vibrator@1.0 over timed_output, nothing else in the device trees mentions a motor supply.
Live state read on m19f: PMU pad-retention STATUS regs 0x3024/0x3104/0x3124/0x3144/0x31c4/0x3244 all 1 and OPTION regs 0 (AUD, TOP, UART, MMC0, SPI, BOOTLDO; audio and the touch supply work with the same values, so status 1 does not mean "held"). GPD2 at 0x139b0120: CON 0x1f00 (pin3 output, pin2 EINT, pins 0/1 input), DAT 0, PUD 0x55 (pull-down), DRV 0x12492.
Experiment (all live /dev/mem writes, nothing persistent, a reboot undoes it): gpd2-1 (IF_PMIC_RSTB) made an output driven high first (CON 0x1f10, DAT 2) so that a released pad cannot pull the PMIC reset line low; then the vendor's release (bit 28, 0x10000000) written to PAD_RETENTION_UART_OPTION 0x3128 and 3 s FF_RUMBLE pulses played on gpio-vibrator (twice, Jimmy holding the phone): no buzz. Then the same release for MMC2 0x30c8, TOP 0x3108, MMC0 0x3148, MMC1 0x3168, SPI 0x31c8, BOOTLDO 0x3248 (LPDDR3/MIF left alone on purpose, memory interface) and another 3 s pulse: no buzz. The phone stayed up throughout. The OPTION registers read back 0 after the write (write-only trigger), so the writes leave no readable trace.
Conclusion: pad retention is not the difference. Still open: what Lineage does that TWRP's vendor kernel and mainline do not (the TWRP vendor kernel does not buzz either), motor/connector contact on this unit, or a supply the Lineage state dump would show. Next step stays the Lineage live-state dump (EVIDENCE 113), which needs a BOOT+SYSTEM re-flash. Vibration PARKED again (Jimmy, 2026-11-28).

## 148. Camera survey: rear sensor (2026-11-28, Jimmy: "start with the rear camera")
Vendor sources read only (Lineage kernel android_kernel_samsung_universal7880, `exynos7880-a5y17lte_common.dtsi`, `fimc-is-device-module-3p8.c`, `fimc-is-cis-3p8.c`); nothing copied.
Both sensors are Samsung S5K3P8 (rear "3P8SX" with PDAF, front "3P8SN"). Rear module `fimc-is_sensor_3p8_pdaf`: sensor on hsi2c_3 (0x138A0000, pins gpf0-0 SDA / gpf0-1 SCL, 400 kHz) at 7-bit 0x2d; MCLK0 on gpe0-0 (function pinctrl "mclk0_fn"), clock = `sclk_isp_sensor0` in CMU_CCORE of the 7880 (0x10680000: MUX 0x02c4 = parents {BUS_PLL_DIV2, OSCCLK}, DIV 0x04c4, STAT 0x06c4, ENABLE 0x08c4; the vendor sets 26 MHz; CORRECTED in EVIDENCE 149, the 7870's CMU_MIF at 0x10460000 is a different layout and a read there gives a bus error); reset gpd3-5 (active high = out of reset); rails: VDDA 2.8 V = gpd4-0 (CAM_2P8_A_EN), VDDD 1.0 V core = gpd5-4 (CAM_1P0_EN), AF 2.8 V = gpd4-4 (CAM_AF_2P8_EN), VDDIO 1.8 V = S2MPU05 LDO7 "VDDIO_1.8V_CAM" (off on our boot). Other parts: rear EEPROM 0x50 on hsi2c_4 (0x138B0000, gpf1-0/1), AF actuator AK7372 at 7-bit 0x0c on hsi2c_4, flash KTD2692 on two gpios (gpc0-2/3 per the S2MU004 notes), CSI virtual channel 1 carries PDAF data.
Vendor power-on order (NORMAL scenario): reset low; AVDD gpd4-0 high (200 us); DVDD gpd5-4 high (200 us); AF supply high (7 ms); LDO7 1.8 V IO on (3 ms); reset high (500 us); MCLK pin to function 2 (mclk running); then I2C. Chip ID: 16-bit register 0x0000 (model id, expected 0x3108), 0x0002 revision, 0x0100 mode_select.
Mainline status: no S5K3P8 driver; Exynos4/5 CSIS + FIMC-LITE drivers only; FIMC-IS (ISP firmware) has no mainline driver. Chain: (1) rails + MCLK + I2C chip-id read, (2) sensor V4L2 driver, (3) CSIS/FIMC-LITE raw capture, (4) libcamera software ISP. Step 1 can first be tried live from userspace: gpioset for the enables, `i2cset` on the PMIC for LDO7, /dev/mem for the CMU_MIF mux/div/gate and the gpe0-0 pad function, bit-banged I2C on gpf0-0/1 (python gpiod); everything reversible by reboot.

## 149. Rear S5K3P8 live probe: no ACK, chip ID NOT read (2026-11-28)
Tool: mainline/tools/cam3p8-probe.py (python, root, /dev/mem pad registers + i2cset on the PMIC bus + a bit-banged I2C master on gpf0-0 SDA / gpf0-1 SCL; always powers everything back off; env RST=0/1 and MFN=pad function). Pad banks at 0x139b0000: gpd3 0x140, gpd4 0x160, gpd5 0x180, gpe0 0x1a0, gpf0 0x1c0. S2MPU05 LDO7 = reg 0x31 (0x28 = 1.8 V off, 0xe8 = on; L1CTRL is 0x2b, L10 = 0x35 matches the earlier LDO10 test).
State read first: CMU_CCORE ISP_SENSOR0 MUX 0x00201000 (bit 12 = 1: OSCCLK, bit 21 set), DIV 0, STAT 0x2000, ENABLE 1: the 26 MHz source clock of the sensor MCLK is already running.
Sequence (vendor order): reset gpd3-5 low, AVDD gpd4-0, DVDD gpd5-4, AF gpd4-4, LDO7 on, reset high, MCLK pad gpe0-0 function 2, wait 120 ms, scan I2C 0x08-0x77 plus read model id 0x0000 at 0x2d. Observed: SDA/SCL read 0/0 before the rails and 1/1 after LDO7 is on (the bus pull-ups sit on the 1.8 V camera IO rail, so LDO7 really switches); pad registers read back as written (gpd4-0, gpd4-4, gpd5-4 outputs high); NO device ACKs anywhere (0x2d is the only address expected on this bus). Variants tried with the same result: reset level inverted, MCLK pad function 1/2/3, with and without the AF rail.
Not confirmed: whether the sensor is powered (AVDD/DVDD enables are GPIOs of external regulators, no readback), whether the MCLK reaches the pad (no CMU_ISP/CAM block set up, ISP power domain not touched), and whether the bit-banged master is right (not checked against a known device on this bus). The phone stayed up, everything is powered off again. Next: check the ISP/CAM power domain and clock path to the MCLK pad (CMU_ISP 0x144D0000 reads), and the vendor DT regulator/gpio flags for the rail enables; or the Lineage live-state dump (EVIDENCE 113) now covering the camera rails too.

## 150. Camera: ISP power domain and CMU_ISP are fine; the silence is common to both camera I2C buses (2026-11-28)
Read-only (Jimmy: "read the CMU_ISP and power domain state"). PMU (0x106b0000) ISP_CONFIGURATION 0x4040 = 0xf, ISP_STATUS 0x4044 = 0x0003000f (domain powered on, left on by S-Boot), CLKRUN_CMU_ISP 0x4240/0x4244 = 1, ISP_OPTION 0x4048 = 1. Because the domain is on, CMU_ISP (0x144D0000) can be read without a bus hang: ISP_PLL_CON0 0xa1c20d01, every CLK_CON_MUX_* 0x00201000 and STAT 0x2000 (reset default, OSC selected), all CLK_ENABLE_* (0x800-0x824) enabled, PDN_ISP 1. CMU_ISP has no sensor-MCLK registers at all (the vendor map lists none): the sensor MCLK comes only from CMU_CCORE ISP_SENSOR0 (EVIDENCE 149), already enabled. So no ISP power/clock gap on our boot.
Master check (mainline/tools/cam3p8-probe.py, BANK=0x1e0 selects the gpf1 bus): the bit-banged master really pulls each line low and releases it (pad reads 2/1/0 when SDA/SCL/both driven low, 3 when released). On the other camera bus (gpf1-0/1, hsi2c_4: rear EEPROM 0x50 and AK7372 AF 0x0c, AF rail gpd4-4 on) there is also no ACK, with the pull-ups up once LDO7 is on. The vendor drives all rail enables as plain levels (gpio_request_one, value 1 = high), as we do.
Conclusion: master, ISP domain, ISP CMU and MCLK source are not the problem; two devices on two buses stay silent, so a common supply is probably still missing (the 2.8 V AVDD and 1.0 V DVDD are external regulators behind gpd4-0 / gpd5-4 with no readback; the EEPROM and AF may sit on other rails). Decisive next step is the Lineage live dump (EVIDENCE 113) including the camera GPIOs and PMIC LDOs while the camera app runs, or reading the board schematic-equivalent in the vendor sources for the rail topology.

## 151. Lineage live dump: plan and tools (2026-11-28, Jimmy: "do the Lineage live dump", answer "you flash, I dump")
The Lineage 22.2 zip (~/Downloads/a5, sha256 27f8f0a5...7283) is a retrofit-dynamic-partitions block OTA: system + vendor are logical partitions inside the SYSTEM partition (group 4500488192 B, system 4162375680 B, vendor 245600256 B), it requires a recovery with retrofit support (the Lineage recovery.img, sha256 2b109a2a...c1b) and writes BOOT (boot.img 6a1d6b22...fd4); the post-build fingerprint reads user/release-keys, so adb root may not exist (to be seen on the phone). Jimmy flashes it himself (RECOVERY, SYSTEM, BOOT; what happens to USERDATA is his call); I do not write the eMMC for this. Afterwards TWRP + m19f + the r15 rootfs are re-flashed on his word (reflash-mainline.sh; TWRP image needs restoring first).
Tools (read-only): mainline/tools/physpeek.c (static aarch64 /dev/mem reader, BUSERR-safe; built to build/physpeek-aarch64, not in git) and mainline/tools/lineage-dump.sh LABEL [vib] (regulator_summary, debugfs gpio and pinmux, sysfs regulators, GPD2..GPF1 pad registers, PMU pad-retention/ISP/GPIO_MODE, CMU_CCORE sensor clock, CMU_ISP, vibrator/camera dmesg). Captures wanted: idle, vib (vendor vibrator on for 4 s, taken during the buzz), camera (camera app open on the rear camera).

## 152. Lineage live dump results (2026-11-28)
LineageOS 22.2 (build.type userdebug, kernel 3.18.140-7870q, SELinux enforcing) flashed by Jimmy; "Rooted debugging" enabled in the developer options gives adb root. Kernel has NO /dev/mem (physpeek useless there). Files: mainline/lineage-dump/ (regulators idle/camera-open, pinconf of 139b0000, camera power-sequence log lines).
Crash: dumping /sys/kernel/debug/regmap/106b0000.system-controller (the whole PMU syscon) made Lineage reboot (some PMU registers bus-fault when read); battery was 100 %, no brownout. Never dump that regmap whole.
Rails, idle (sysfs): enabled LDO1 0.9 V, LDO3 1.8, LDO4 1.125, LDO5 1.125, LDO6 1.2, LDO8 3.0, LDO9 0.8, LDO10 0.8, LDO25 1.8, LDO31 2.8, LDO33 3.0, LCD_3P0, LCD_1P8, vtouch_2.8v, vtouch_3.3v (touch keys), BUCK1/2/4/5, vdd_g3d; VDDIO_1.8V_CAM (LDO7) disabled. No vdd_ldo34/35 regulator is registered under another name. Vibrator: no regulator, GPIO or pad-config change between idle and a 6 s timed_output pulse (debugfs gpio never shows gpd2-3: the vendor driver does not request it; pad config of gpd2-3: PUD 1 (pull-down), DRV 0), so this capture adds nothing to the vibration question; LDO10 on was already tried (EVIDENCE 113).
Camera (rear camera running, 4608x3456, SETFILE S5K3P8_PD_LSI_21631): the only regulator change is VDDIO_1.8V_CAM enabled (users 1). Power sequence from the log (gpio numbers = gpd2 120 + n): sen_rst gpd3-5 low (131), gpio_cam_avdd_en gpd4-0 (134) high, gpio_core_en gpd5-4 (145) high, gpio_cam_af_en gpd4-4 (138) high, VDDIO_1.8V_CAM on, sen_rst high, then the MCLK pin function 2: exactly what cam3p8-probe.py did (EVIDENCE 149). The rear EEPROM (i2c-3 = 138b0000 = hsi2c_4, 0x50, AF 0x0c) is read at boot with ONLY VDDIO_1.8V_CAM on ("fimc_is_sec_rom_power_on: pin_ctrl VDDIO_1.8V_CAM"), so it does not need AVDD/DVDD; Lineage's rear sensor bus is i2c-2 = 138a0000 (hsi2c_3).
Conclusion: rails, order, pins and buses of the probe match Lineage's, and the EEPROM needs only LDO7, yet the probe found nothing at 0x50 on gpf1-0/1 with LDO7 on. So the fault is in the probe (bit-banged master or the pad mapping/timing), not in the rail topology. Next test on Nura: swap SDA/SCL, try slower clocking, read pad levels while the EEPROM should drive ACK, then retry the sensor at 0x2d.
Restore: Lineage replaced RECOVERY, BOOT and SYSTEM; TWRP, m19f and rootfs r15 must be put back (reflash-mainline.sh) when Jimmy says.

## 153. Lineage live dump, part 2: front camera and sensor hub (2026-11-28, Jimmy: "collect more live state while it's up")
Safety rule kept: no PMU/syscon regmap dump (EVIDENCE 152), only sysfs/debugfs reads and per-device i2cdump. Data in mainline/lineage-dump/{front,sensors}/.
**Front camera** (Lineage camera app on the front camera): only VDDIO_1.8V_CAM (LDO7) changes, it is SHARED with the rear camera; no other regulator moves. Vendor log sequence: sen_rst gpio 140 = gpd4-6 low, gpio_cam_avdd_en gpio 133 = gpd3-7 (VTCAM_2P8_A_EN) high, gpio_core_en gpio 141 = gpd5-0 (VTCAM_1P2_EN) high, VDDIO_1.8V_CAM on, sen_rst high, MCLK pin function 2 (gpe0-1, drive 1; MCLK source CMU_CCORE ISP_SENSOR1 0x2c8/0x4c8/0x8c8), no autofocus. Sensor S5K3P8 (setfile 190412_S5K3P8_LSI_21631) on Lineage i2c-4 = 0x138c0000 hsi2c (vendor "hsi2c_5", pins gpf0-2 SDA / gpf0-3 SCL), device 0x10 (the vendor "i2c-1 at 0x20" is the 8-bit form and a sensor index, not Linux bus 1). Front EEPROM: Lineage i2c-8 = 0x13880000 (s3c2410-i2c, vendor i2c_1, pins gpc1-2 SDA / gpc1-3 SCL), device 0x51; "FRONT EEPROM header version = O16LLJA00MM". Flash KTD2692 on gpd3-2/3.
Reference bytes for checking a bit-banged master on Nura (Lineage i2cdump, read-only): rear EEPROM 0x50 on 0x138b0000: 0x00 = 00 00 00 13 fe ec 0f fe 07 40 01 f8 0f fd 01 00, 0x10 = fe ef 0f fe 8b 50 fe 61 d5 39 05 00 e7 ff ff ff; front EEPROM 0x51: 0x00 = 01 ff 01 00 00 ff ff ff ff ff 00 00 00 00 00 00 (repeats every 0x20 in the first bytes). The rear EEPROM answers with only LDO7 on.
**Sensor hub:** spi2.0 on 13930000.spi, modalias STM32F, bound to driver `ssp` (vendor drivers/sensorhub/stm32). Other SPI: spi0.0 = ese_p3 (13920000), spi1.0 = et5xx fingerprint (100c0000, driver egis_fingerprint). SSP probe log: mcu_int1 = gpio 16, mcu_int2 = gpio 30, ap_int = gpio 118, rst = gpio 163 (= gpf4-2, "mcu_rst", out HIGH while running), boot0 = gpio 120 (= gpd2-0, "mcu_boot0", out LOW); IRQ 570. MCU STM32F410TBY6TR, device ID 85, firmware rev 18011800 (old = new: no download), sensor positions A 5, G 5, M 7, P 0. Sensors behind the hub: K6DS3TR accel+gyro (STM), LPS25H barometer (STM), TMD3725 light+proximity (AMS), AK09916C magnetometer (AKM); /sys/class/sensors/* with raw_data etc. Movement test (20 s, phone tilted/shaken, proximity covered): accel x -3045..3716, y -2273..3864, z -3893..5305 (about 4096 counts/g, flat = 9,6,4077), proximity 0..255; the first still capture stayed within +-25. Magnetometer read -1,-1,-1 and lux 0 while idle (those sensors are not enabled unless asked).
FIRMWARE: no firmware load at boot. The driver would use `ssp_stmf410_a2017.fw` (BL_FW_NAME, vendor ssp_firmware.h; also ssp_stmf410_a2017.bin for UMS) only to update; that file is NOT on this Lineage image and the MCU runs its own flash (EVIDENCE 74/75's junk SPI answers were then protocol, not a dead hub). So mainline needs no firmware blob: only the SSP SPI protocol (vendor ssp_spi/ssp_dev code), reset/boot0/int GPIOs and the IRQs.
Slips of mine, harmless: reading sysfs `mcu_reset` resets the hub (OK) and reading `mcu_update` tries a firmware update (failed: file missing, hub unaffected, rev still 18011800, sensors still read). Do not cat unknown sysfs files of the ssp device blindly.

## 154. Restore of Nura after the Lineage dump: BOOT m19f, SYSTEM r15 (2026-11-28, night)
Jimmy put TWRP back; `reflash-mainline.sh check` (SYS_IMG/SYS_SHA overridden for r15: samsung-a5y17lte-root-r15.img, 2205155328 B, sha256 1645fc52a2afc05b618a87db6a6fa88ba13db48bbb84235cb95e2148bcfda286), `boot` (m19f, read-back verified on phone and PC) and `system` (3 pieces, each hash-verified on the phone before the write). The script's final whole-image read-back gave bbbb7b77...2550 instead of 1645fc52..., so I did NOT call it verified and compared byte by byte (adb exec-out dd | head -c 2205155328 | cmp -l against the r15 file, phone in TWRP, SYSTEM not mounted):
- 737250 differing bytes in only 882 distinct 4 KiB blocks: block 0 (ext4 superblock; first difference at byte 1069 = s_mtime, last-mount time), block 221174 (215 bytes), block 262144 (journal superblock) and blocks 267989-268859 (inside the journal inode extent 262144-278527 of the r15 image), blocks 481280-481287 (8 blocks). Everything else (about 2.2 GB) is identical to the r15 image.
- Reading: the written filesystem differs from the image only in superblock, journal and a few metadata blocks, which is what ONE read-write mount by TWRP (auto-mount) plus its journal commits looks like, the same effect as EVIDENCE 33 (TWRP mounts SYSTEM, so a later whole-image hash disagrees). This is an inference from where the differences are, not a proof.
- NOT done: the e2fsck -fn on a complete pull of the partition. Jimmy booted the phone into Nura while the pull ran (it stalled at ~470 MB, the partial file gave "short read" in e2fsck and was deleted), and after a Nura boot the partition has changed again, so that check can no longer be made on the TWRP-time state.
- Evidence that the write is good in practice: the phone booted Nura from it (Jimmy: booted, USB up).
Left to do on the restored phone (nothing done tonight, no writes): ext4-grow to the full partition, wallpaper, store catalogue, Wi-Fi password; phone-only leftovers of EVIDENCE 142/147-151 (alsa-lib-dev, gcc, Phosh logging, megapixels, libinput-tools) are GONE with the re-flash (megapixels is in device pkg 3-r16 for the next rootfs); /tmp tools are gone too. Still open for tomorrow: permanent ondemand tuning, GPU on Phosh, rootfs rebuild with kernel pkg r17 and patches through 0042, Phosh session-drop logging, vibration, camera (EVIDENCE 149-153: probe fault is ours, reference EEPROM bytes recorded).

## 155. Permanent-settings rootfs r17 built and flashed (2026-11-29)
Package changes (Jimmy's list A-E): device pkg 3-r17, kernel pkg 7.2-r17 (patches through 0042, checksums recomputed by build-pmos.sh), megapixels in depends.
- A. GPU on Phosh by default: /usr/bin/a5-phosh-session reads /etc/a5y17lte/session.conf (RENDERER=gles2 default, pixman = software fallback, flip over ssh without a reflash). gles2 = WLR_RENDERER=gles2 + WLR_RENDER_DRM_DEVICE=/dev/dri/renderD128 and none of the cairo/swrast/LIBGL overrides (the same set as mainline/tools/phosh-gpu-test.sh); it waits up to 10 s for renderD128 and falls back to pixman. Firefox's own GL faults the Mali (EVIDENCE 123/125): its launcher (org.mozilla.firefox-esr.desktop with LIBGL_ALWAYS_SOFTWARE=1 MESA_LOADER_DRIVER_OVERRIDE=swrast) lives in /usr/share/a5y17lte/xdg/applications and the session puts /usr/share/a5y17lte/xdg first in XDG_DATA_DIRS (first attempt in /usr/local failed the apk check "Packages must not put anything under /usr/local"; session.conf moved from /etc/conf.d for the same checker). To verify after boot: that Firefox really takes the override.
- B. a5y17lte-cpufreq OpenRC service (device-samsung-a5y17lte-openrc, in the default runlevel, build-pmos.sh now checks it): governor ondemand on every policy, up_threshold 60 (written to whichever ondemand directory exists), scaling_min_freq 676000, all in /etc/conf.d/a5y17lte-cpufreq. Numbers from EVIDENCE 132 (3 ms burst +8 ms at 95, +4 ms with 60 + 676 MHz, +1.5 ms with 1014 MHz; idle power cost not measured). Where the ondemand tunables sit on this kernel is not yet confirmed.
- C. Kernel pkg = same patches/DT/.config as the m19f boot image; modules dir 7.2.0-a5y17lte.
- E. Wallpaper: pmos/device-samsung-a5y17lte/a5y17lte-wallpaper.png (green mountains, sha256 48b54723...) installed as /usr/share/backgrounds/a5-custom/yt3-wallpaper.png with /usr/share/glib-2.0/schemas/99_a5y17lte.gschema.override for background, dark background and lock screen. Audio defaults stay PipeWire's fresh-state ones (Speakers port, 40 %). Also new: persistent Phosh session log ~/.local/state/a5-phosh-session.log (EVIDENCE 142).
Build: first run failed in the device package postcheck (/usr/local), fixed, second run exit 0. Image build/pmos/samsung-a5y17lte-root.img, 2316304384 B, sha256 4aa45f2ee7937cac4c7fdd49a792a5c137f1201a3d3f1671f759b359457fa347, e2fsck -fn clean (26807/282816 files, 491479/565504 blocks), all new files present in the image (checked with debugfs), packages device 3-r17, kernel 7.2-r17, megapixels 2.1.0-r0, phosh 0.59.0-r1; copy ~/a5-reflash/samsung-a5y17lte-root-r17.img.
Flash (Jimmy: "wait for the build, then flash r17"; SYSTEM only, BOOT stays m19f): reflash-mainline.sh system, three pieces hash-checked on the phone, whole-image read-back = 4aa45f2e... = the image hash (exact match this time; the r15 write in EVIDENCE 154 differed only by TWRP's mount activity). The read-back takes ~35 min now because adb reads the whole 5 GB partition.
To check after the reboot: GPU renderer in use, governor and min clock, the Firefox launcher, wallpaper, Megapixels in the app grid, session log, then ext4-grow, store catalogue, Wi-Fi password.

### 155b. r17 booted: checks (2026-11-29)
Booted from r17 + m19f (BOOT unchanged), a new SSH host key (old known_hosts line replaced). Automatic, no manual step: phoc runs with WLR_RENDERER=gles2 and WLR_RENDER_DRM_DEVICE=/dev/dri/renderD128 (read from /proc/<phoc>/environ), panfrost loaded, renderD128 present; both cpufreq policies (policy0, policy4) ondemand with scaling_min_freq 676000, max 1482000, global ondemand/up_threshold = 60 (the tunable is the GLOBAL /sys/devices/system/cpu/cpufreq/ondemand, not per policy), a5y17lte-cpufreq and greetd started; XDG_DATA_DIRS of Phosh starts with /usr/share/a5y17lte/xdg (GLib resolves org.mozilla.firefox-esr.desktop to our launcher); gsettings background and screensaver picture-uri = a5-custom/yt3-wallpaper.png; Megapixels desktop file present; session log file is written under ~/.local/state. ext4-grow / 1241088 blocks (done: 1185088 blocks added): df 4.5G, 1.8G used, 2.5G free. Not yet checked by Jimmy's eyes: Phosh looks/feels right on the GPU, Firefox actually runs with software GL (check its environment after launching), audio/touch after the rebuild, Wi-Fi (password has to be entered again), store catalogue.

## 156. r17 first use: scroll gesture glitches, UI stutter, YouTube video glitches (2026-11-29, open)
Jimmy on r17 + m19f (Phosh on the GPU session): (1) in Settings -> About, swiping up to scroll sometimes opens Phosh's overview or a side panel (Settings' sidebar) instead of scrolling; (2) visible but small frame stutter during animations; (3) YouTube in Firefox (software GL launcher): AUDIO clean (the I2S clock fix, patch 0040, holds under load), VIDEO has tiny glitches, the same at 240p and 360p, so probably not decode bandwidth.
Checked over ssh: ~/.local/state/a5-phosh-session.log has no compositor error; one GTK4 client logs GLSL "GL_EXT_shader_texture_lod unsupported" and Mesa "Failed to choose spill node" (it falls back), one Gdk "frame timings presented 172.677 ms off"; CPU 73 % idle with Firefox running, 746 MB available, zram unused, cores 676-962 MHz at idle, panfrost IRQs ~8/s idle. Phosh has no setting for the home-bar swipe zone (15 logical px = 30 physical, hard-coded; EVIDENCE 107b), the side panel looks like libadwaita's sidebar swipe in Settings.
Open, not blocking (Jimmy: note for later): (a) touch capture of the failing About-page scroll (start/end positions, drift, edge proximity) to see whether the driver (edge margin 30, debounce 0042) or the gesture code is at fault; (b) video: YouTube "Stats for nerds" dropped-frame counter and per-process CPU while a video plays, to separate CPU decode (no VPU driver, software GL in Firefox) from the display path (DECON driver copies damage rectangles with the CPU, no vsync/TE sync) and phoc frame timing.

## 157. YouTube video drops: 67 % with VP9 and also with H.264 (software decode); real fix = hardware decoder (2026-11-29)
Test (Jimmy, Firefox 153.8 ESR with the software-GL launcher, 360p/240p YouTube, Stats for nerds): codec vp09 + opus, 640x360@25: 1195 dropped of 1769 (67 %); 426x240@25: 1978 of 2755 (72 %), 2454 of 3616 (68 %); buffer health 50-85 s (network fine); YouTube also dropped the stream to 240p by itself. Load during VP9 playback: both clusters at 1482 MHz in 13 of 20 samples, load average 4.4-5.0 on 8 cores.
Attempt 1: user.js prefs media.mediasource.vp9.enabled=false and media.av1.enabled=false (both names exist in this build, loaded into prefs.js after a full restart): YouTube still served VP9 (it picks the codec through MediaCapabilities/canPlayType, not only MediaSource.isTypeSupported).
Attempt 2: a small h264ify-style WebExtension (source kept in mainline/tools/h264only-extension/, NOT packaged; manifest v2, content script using wrappedJSObject + exportFunction to make isTypeSupported, canPlayType and mediaCapabilities.decodingInfo reject vp8/vp9/av1; installed unsigned in the profile with xpinstall.signatures.required=false). On the first restart the old tab kept VP9 (the codec decision is made once per page load); on a fresh tab and a fresh video the codec became avc1.4D4015, so the hooks work. Result: 184 of 276 (66.7 %), 618 of 915 (67.5 %), 1063 of 1569 (67.7 %) dropped at 240p: no meaningful change, the picture still looked stuttery.
Conclusion: forcing H.264 works technically but does not help; software decode (VP9 or H.264, ffmpeg on the A53 cores, software GL in Firefox) cannot keep up on this phone. Not baked into the device package. The real fix is the hardware decoder (the Exynos7880 MFC; mainline has the s5p-mfc driver family but this SoC's MFC version, firmware and reset/clock setup are unchecked): a later project. Audio is unaffected throughout (I2S fix, EVIDENCE 140).
Undone on the phone: the .xpi and user.js are deleted; the four test prefs Firefox had copied into prefs.js (media.av1.enabled, media.mediasource.vp9.enabled, xpinstall.signatures.required, extensions.autoDisableScopes) are removed once Firefox is closed (Firefox rewrites prefs.js on exit). Wrong readings of mine on the way: I first read the lower load average as an H.264 gain; it came from YouTube dropping to 240p. Jimmy's first avc1 report was also a misread of the stale tab.

## 158. Camera bus probe v2: still silent everywhere (2026-11-29)
Corrections to the notes of the day: the rear S5K3P8 bus is Lineage i2c-2 = 0x138a0000 (hsi2c_3, pads gpf0-0 SDA / gpf0-1 SCL, 0x2d), which is what the very first probe (EVIDENCE 149) already used (the probe drives pads, Linux bus numbers never entered); i2c-4 (0x138c0000, gpf0-2/3, 0x10) is the FRONT sensor; rear EEPROM = 0x50 on i2c-3 (0x138b0000, gpf1-0/1), front EEPROM = 0x51 on i2c-8 (0x13880000, gpc1-2/3); MCLK pad rear gpe0-0, front gpe0-1; front rails gpd3-7 (2.8 V), gpd5-0 (1.0 V), reset gpd4-6.
mainline/tools/cam-probe2.py (BUS=eeprom|feeprom|rear|front, SWAP, RAILS=min|full, LDOS=<ldo numbers to switch on>, RET=1 to release the PMU pad retention; always powers off and restores the LDOs). Pad banks at 0x139b0000: gpc1 0x040, gpd3 0x140, gpd4 0x160, gpd5 0x180, gpe0 0x1a0, gpf0 0x1c0, gpf1 0x1e0 (gpc1/gpd/gpf offsets from the 7880 table in pinctrl-exynos-arm64.c).
Results (all with the 1.8 V camera IO rail LDO7 on, lines read 0 before and 1/1 after, i.e. the pull-ups are powered): rear EEPROM 0x50 (reference bytes from Lineage: 00 00 00 13 fe ec 0f fe 07 40 01 f8 0f fd 01 00) and front EEPROM 0x51 (01 ff 01 00 00 ff ff ff ff ff ...): NO ACK, with SDA/SCL as listed and swapped, with only LDO7 (exactly what Lineage does to read them at boot), with LDO31 (2.8 V) and/or LDO10 (0.8 V) also on, and with the pad-retention groups released. Rear sensor 0x2d with all rear rails, LDO31+LDO10 and retention released: no ACK, full 0x08-0x77 scan empty.
PMIC check: against Lineage's regulator list the only LDOs Lineage keeps enabled that Nura leaves off are LDO10 (0.8 V) and LDO31 (2.8 V); enabling them changed nothing. LDO register map: LDO N at reg 42+N (N <= 8), 43+N (N >= 10), LDO9 has two registers (LDO7 = 0x31 as used).
Conclusion: since two EEPROMs that Lineage reads with only LDO7 stay silent too, the bit-banged /dev/mem master itself (or something about driving these pads from userspace) is the suspect, not the sensor rails. It cannot be told apart without a working reference. Next: let the kernel's i2c-gpio driver, proven on six buses here, do the I2C: a test DT with i2c-gpio nodes for the four camera buses (gpf0-0/1, gpf1-0/1, gpf0-2/3, gpc1-2/3) and the rails/reset/MCLK pads held on, then i2cdetect/i2cdump from userspace; needs a BOOT image (m20a) and Jimmy's OK to flash.

## 159. m20a: camera test image (2026-11-29)
`DECON=1 MILESTONE=m20a ./build-mainline.sh`: m19f + a camera TEST block in exynos7880-a5y17lte.dts (rails always on, four i2c-gpio camera buses, MCLK0/1 pads on function 2, PMIC LDO7 "vddio_1.8v_cam" always-on; resets deliberately left alone). out/a5y17lte-mainline-m20a-boot.img, sha256 0537a6eaafa271607340c23fc5b48eaabed085dafa00958166e8a6eae8eb72bb, copy in ~/a5-reflash, NOT flashed. Plan after the flash (BOOT only, rootfs r17 unchanged): i2cdetect -l shows four new adapters; i2cdump the rear EEPROM (0x50, expect 00 00 00 13 fe ec 0f fe ...) and the front EEPROM (0x51, 01 ff 01 00 00 ff ...); if they answer, the mapping and the i2c-gpio route are right: then set the rear reset (gpd3-5) and front reset (gpd4-6) high with gpioset and read the sensors' model id at 0x0000 (0x3108) on 0x2d / 0x10. If the EEPROMs stay silent under the kernel master as well, the problem is the hardware path (power/level/pad state), not my userspace master.

### 159b. m20a flashed and tested: both camera sensors identified (2026-11-29)
m20a flashed (BOOT only, read-back hash verified on phone and PC; r17 rootfs unchanged). Boot: the four camera i2c-gpio buses are i2c-6 (rear sensor, gpf0-0/1), i2c-7 (rear EEPROM + AF, gpf1-0/1), i2c-8 (front sensor, gpf0-2/3), i2c-9 (front EEPROM, gpc1-2/3); regulators vddio_1.8v_cam (LDO7) 1800 mV, cam_2p8_a_rear 2800, cam_1p0_rear 1000, cam_af_2p8 2800, vtcam_2p8_a 2800, vtcam_1p2 1200 all enabled; no kernel errors.
With the kernel's own I2C master: rear EEPROM i2c-7 0x50 reads 00 00 00 13 fe ec 0f fe 07 40 01 f8 0f fd 01 00 and the AF motor ACKs at 0x0c; front EEPROM i2c-9 0x51 reads 01 ff 01 00 00 ff ff ff ff ff 00 00 00 00 00 00: both are byte-identical to the Lineage references (EVIDENCE 153). So the pad/bus/rail mapping of EVIDENCE 153/158 is right and the earlier silence (EVIDENCE 149/150/158) was my userspace /dev/mem bit-bang master, not the hardware.
Resets set from userspace (gpioset -z, gpd3-5 = rear, gpd4-6 = front; gpiochip10/11 on this boot): rear S5K3P8 at 0x2d on i2c-6 and front S5K3P8 at 0x10 on i2c-8 both ACK and read model id 0x3108 (register 0x0000), revision 0xb0 (0x0002), mode_select 0x00 (0x0100, standby), frame_count 0xff (0x0005, not streaming). The MCLK pads (gpe0-0/1 function 2, CMU_CCORE ISP_SENSOR0/1 already on) are configured as in the Lineage log; whether the sensors need the clock for I2C is not separated.
Step 1 of the camera plan (rails, bus, reset, clock, chip ID) is DONE for both sensors. Next: step 2, a minimal V4L2 sensor driver for the S5K3P8 (register tables from the vendor setfile, read-only), real DT rails/reset/clock instead of the always-on test block, then the CSIS/FIMC-LITE capture path and libcamera's software ISP.

## 160. Camera step 2: V4L2 driver for the S5K3P8, m20b built (2026-11-29, NOT flashed)
Jimmy: "continue with step 2 ... we PARK after step 2". gpioset holders of m20a stopped on the phone first. Vendor register tables read read-only from ~/hadk/kernel/samsung/universal7880 (fimc-is-cis-3p8-setA.h/-setB.h, fimc-is-cis-3p8.c, vendor DT; register values are hardware data from Samsung's GPL source, noted in the driver header).
Findings from the vendor code: tables are triples {addr16, value16, size 2}; sequence = write 0xFCFC=0x4000, 0x6010=0x0001 (ARM/firmware start), wait 3 ms, global table, mode table, 0x0100=0x0001 (mode_select) to stream, 0x0100=0 to stop; "setfile A" = non-PDAF (front), "setfile B" = PDAF (rear); the USE_SMART_BINNING_* switches are commented out in vendor-config_a5a7y17.h, so the "original binning" variants apply; EXTCLK 26 MHz; 4 data lanes (CSI_DATA_LANES_4); 2312x1732@30: second PLL 26 MHz / 4 * 112 = 728 Mbit/s per lane (link frequency 364 MHz in the driver), line length 0x1400, frame length 0x0E3B. The Bayer pattern is NOT in the vendor driver (SGRBG10 is a guess, to be checked with a raw capture).
Kernel branch a5y17lte (patches 0043 binding samsung,s5k3p8.yaml, 0044 driver drivers/media/i2c/s5k3p8.c + s5k3p8-tables.h + Kconfig/Makefile; checkpatch: only the by-design missing Signed-off-by and the MAINTAINERS note): standard subdev (v4l2_subdev_init_finalize, state, enum_mbus_code/frame_size, set/get_fmt, get_selection, enable_streams/disable_streams, link-freq and pixel-rate controls, MEDIA_ENT_F_CAM_SENSOR, async sensor registration, /dev/v4l-subdevN), one mode, supplies avdd/dvdd/dovdd, reset gpio, clock "mclk" (must be 26 MHz), `samsung,pdaf` selects setfile B. Power sequence as the vendor's (reset low, supplies, 3 ms, clock, reset high, 10 ms); power is a plain use count (the kernel has CONFIG_PM=n); probe powers the sensor up, checks model id 0x3108, powers it down. A debugfs hook `<dev>/stream` (write 1/0, goes through v4l2_subdev_enable_streams) stands in for the missing capture driver so streaming can be tested (frame_count register 0x0005 changes while streaming).
Config (mainline/config/a5y17lte.config): MEDIA_SUPPORT + MEDIA_SUPPORT_FILTER (without it every TV/radio/SDR category defaults on), MEDIA_CAMERA_SUPPORT, MEDIA_CONTROLLER, VIDEO_DEV, VIDEO_CAMERA_SENSOR, VIDEO_S5K3P8=y (first attempts missed VIDEO_DEV and VIDEO_CAMERA_SENSOR, the driver was silently not built). DT (mainline/dts/exynos7880-a5y17lte.dts): the m20a test block replaced by real nodes: fixed 26 MHz clocks cam_mclk0/1 (CMU_CCORE ISP_SENSOR0/1 is left running by S-Boot, no CCORE driver yet) with the gpe0-0/1 function-2 pinctrl states on the sensor nodes, PMIC LDO7 (no always-on), four rail regulator-fixed nodes (no always-on), the four i2c-gpio camera buses, sensor@2d (rear, pdaf) and sensor@10 (front) with 4-lane endpoints and no remote endpoint (no capture path yet). Not described: AF supply gpd4-4, EEPROMs, AK7372, flash.
m20b: `DECON=1 MILESTONE=m20b ./build-mainline.sh`, out/a5y17lte-mainline-m20b-boot.img, 16908304 B, sha256 6365efc9f76e0dc5688545f3634b049a10cb9f8b334156d609be07aa5de175d2, copy in ~/a5-reflash (m19f stays the daily fallback; m20a is the always-on test image). Not flashed.
Expected after the flash: dmesg "s5k3p8 ...: S5K3P8 found, revision 0xb0" for both sensors, two /dev/v4l-subdev*, resets low and rails off again when idle (check with the regulators in /sys/class/regulator); streaming test: `echo 1 > /sys/kernel/debug/<bus>-<addr>/stream`, read the frame counter twice with `i2ctransfer -f -y <bus> w2@<addr> 0x00 0x05 r1` (it must change), `echo 0 > .../stream`.

### 160b. m20b flashed and tested on the phone: both sensors probe and stream (2026-11-29)
m20b flashed (BOOT only, read-back hash 6365efc9... verified on phone and PC; r17 rootfs unchanged). Boot log: "s5k3p8 6-002d: S5K3P8 found, revision 0xb0" (rear, i2c-6) and "s5k3p8 8-0010: S5K3P8 found, revision 0xb0" (front, i2c-8), no errors, "mc: Linux media interface: v0.10". At idle all five camera regulators are disabled with 0 users (the probe powers up, identifies and powers down).
NO /dev/v4l-subdev* and no /dev/media*: a sensor subdev only gets its device node once a bridge/capture driver registers a v4l2_device and its async notifier binds the sensor (step 3, CSIS/FIMC-LITE); my earlier expectation of two subdev nodes without a bridge was wrong.
Streaming test through the debugfs hook (/sys/kernel/debug/6-002d/stream and 8-0010/stream, `echo 1` / `echo 0`): rear: vddio_1.8v_cam, cam_2p8_a_rear, cam_1p0_rear enabled and the front rails disabled, frame_count (reg 0x0005, 16-bit address read with i2ctransfer -f) 0x0c, 0x13, 0x19 at 0.2 s steps (about 30 frames per second), mode_select (0x0100) = 1; front: its own vtcam_2p8_a and vtcam_1p2 enabled, rear rails disabled, frame_count 0x0c, 0x12, 0x18, mode_select 1. After `echo 0` both sensors are powered off (I2C no longer answers: ENXIO) and the rails are off again. So the power sequence, the global and mode tables (including the firmware patch load) and streaming on/off work on both sensors; what is NOT yet known: the MIPI output (needs the CSIS receiver), the Bayer pattern, image quality.
Camera step 2 is DONE; steps 3 (MIPI CSIS + FIMC-LITE capture path, which also gives the subdev nodes) and 4 (libcamera software ISP) are parked for their own sessions (Jimmy).

### 160c. Rear sensor streaming test repeated on request (2026-11-29)
Jimmy asked for the rear-sensor streaming test to be run again and shown (m20b still on the phone, rootfs r17). Commands (root, over ssh): `echo 1 > /sys/kernel/debug/6-002d/stream`, `i2ctransfer -f -y 6 w2@0x2d 0x00 0x05 r1` four times 0.2 s apart, `i2ctransfer -f -y 6 w2@0x2d 0x01 0x00 r1`, `echo 0 > /sys/kernel/debug/6-002d/stream`.
Output: frame_count 0x09, 0x0f, 0x15, 0x1c (6-7 frames per 0.2 s, about 30 fps); mode_select 0x01; vddio_1.8v_cam, cam_2p8_a_rear and cam_1p0_rear enabled while streaming (front rails untouched); after the stop the next read fails with "Error: Sending messages failed: No such device or address" and the three rear rails are disabled again. Same result as EVIDENCE 160b; it shows the sensor runs its firmware and counts frames, not that its MIPI output arrives anywhere (no receiver until step 3).

## 161. Camera step 3 scoping: capture path for the S5K3P8 (2026-11-29, research only, nothing written to the phone)
Jimmy: "Change of plan - keep going with step 3 ... research first, tell me the scope before writing code". Sources read read-only: vendor DT (~/hadk/kernel/samsung/universal7880/arch/arm64/boot/dts/exynos7880.dtsi), vendor fimc-is2 sensor/csi2 files (fimc-is-hw-csi-v4_0.[ch]), defconfig hybris-a5y17lte, and mainline 7.2 (drivers/media/platform/samsung/exynos4-is, drivers/phy/samsung/phy-exynos-mipi-video.c).
Hardware of the 7880 (vendor DT): MIPI-CSIS0 0x14420000 (SPI 144, rear sensor) and CSIS1 0x14460000 (SPI 145, front), FIMC-BNS 0x14410000 (SPI 137), FIMC-3AA 0x14480000 (SPI 148/149), FIMC-ISP 0x14400000, MC-Scaler 0x14430000, VRA 0x14440000/0x14450000, SysMMUs 0x14470000/0x14490000/0x144a0000..., D-PHY "mipi-phy-s4": reset bits 0 (CSIS0) and 1 (CSIS1) in the CAM sysreg word 0x144F1040, PMU isolation at 0x0714 (CSIS0) and 0x0718 (CSIS1), power domain pd-isp (PMU 0x4040), vendor config CSIS_V4_1 + FIMC_IS_V5_10_0. THERE IS NO FIMC-LITE on this SoC (Jimmy's step 3 assumed one): the vendor path is CSIS -> BNS -> 3AA -> ISP, all driven by FIMC-IS firmware, or CSIS straight to memory through the CSIS's own DMA.
Measured on the phone (m20b, read-only /dev/mem): CSIS0 and CSIS1 VERSION = 0x04010000 (v4.1.0), CMN_CTRL 0x00004000, CLK_CTRL 0x000000f0, DPHY_CMN_CTRL 0, DMA0_CTRL 0 at +0x1000: both blocks answer and sit at their reset defaults (power domain and CMU_ISP gates were already on, EVIDENCE 150). CSIS v4.1 registers (vendor table): CMN_CTRL 0x04, CLK_CTRL 0x08, INT_MSK/SRC0/1, DPHY_STATUS/CMN_CTRL/BCTRL/SCTRL (settle, lane enable, dp/dn swap), ISP_CONFIG/RESOL/SYNC and SDW_* per channel 0-3 (virtual channels), frame counters, line interrupts, and four DMA channels (DMA0_CTRL 0x1000, FMT, SKIP, ADDR1-8 from 0x1010, byte counter), shadow-register update, error interrupts (SOT, ECC, CRC, lost FS/FE, overflow).
Mainline fit: (1) PHY: phy-exynos-mipi-video.c already has a samsung,exynos7870-mipi-video-phy variant (PMU 0x070c/0x0714/0x0734, cam0-sysreg resets); the 7880 needs its own small variant (PMU 0x0714/0x0718, resets bits 0/1) + binding + CONFIG_PHY_EXYNOS_MIPI_VIDEO (off now): small. (2) CSIS: mainline exynos4-is/mipi-csis.c supports s5pv210/exynos4210/exynos5250 CSIS (v3.x, no DMA, other register map) and hands DMA to FIMC-LITE (not present here), the s5p-fimc FIMC-IS driver is for the Exynos4x12 ISP firmware: they DO NOT fit. A new driver is needed: CSIS v4.1 receiver + its DMA as a V4L2 capture node (subdev with sink/source pad, media controller, vb2-dma-contig queue, async binding of the sensor so /dev/v4l-subdevN and /dev/media0 appear). Templates: mipi-csis.c / imx-mipi-csis.c for the subdev side, fimc-lite.c / sun6i-csi for the vb2 side; registers and sequences from the vendor 583-line hw file (facts only, written fresh). (3) Clocks: CMU_ISP (0x144D0000) has no mainline driver for either SoC; its gates are on from S-Boot, but the RX byte clock user muxes (0x230-0x24c, selecting OSC or the PHY byte clock) have to be switched when the PHY runs: small clk/syscon work. (4) DT: CSIS0/1 nodes (reg, SPI 144/145), the PHY, sysregs, sensor<->CSIS endpoints; no genpd (ISP domain stays on, CONFIG_PM=n). (5) DMA: SysMMU of the ISP is probably in bypass, so physical 32-bit addresses (like the display DMA, < 0x80000000, EVIDENCE 47-56): CMA buffers, 32-bit mask. (6) Sensor driver additions for a usable camera: exposure/gain (and test-pattern) controls (vendor: coarse integration 0x0202, gain 0x0204), the real Bayer order (unknown, SGRBG10 is a guess; find it from a raw frame), maybe more modes. (7) Userspace: Megapixels (libmegapixels) needs a media graph (sensor -> CSIS -> video node), a device config file with the raw format, and does the debayer itself; raw-frame test first with v4l2-ctl and a PC-side debayer.
Scope: no mainline driver fits; it is one new CSIS+DMA driver (about 1500-2500 lines) plus small PHY/clock/DT/sensor additions, then Megapixels config; roughly 4-6 days of work with several BOOT-only flashes (m20b/m19f stay as fallbacks), the main risk is that the first frames do not arrive (D-PHY settle, lane/clock setup, DMA format) with only the CSIS error/frame-counter registers as eyes. Proposed stages, each useful alone: A) PHY + CSIS receive without DMA: lock, count frame start/end and errors (proves the MIPI link; about 1 day); B) DMA capture to a /dev/videoN node, dump one raw frame and debayer it on the PC (finds the Bayer order); C) Megapixels integration, sensor controls.

## 162. Camera step 3, stages A and B built: m21a (2026-11-29, NOT flashed)
Jimmy: "3 c everything" = do step 3 through all stages. Everything below is built, nothing written to the phone yet.
Vendor facts used (read-only, EVIDENCE 161): CSIS v4.1 registers (CMN_CTRL 0x04: CSI_EN b0, SW_RESET b1, LANE_NUMBER [9:8] = lanes-1, INTERLEAVE [11:10], DESKEW b12, UPDATE_SHADOW [19:16]; INT_MSK0/SRC0 0x10/0x14 (FRAMESTART [27:24], FRAMEEND [23:20], errors [19:0]), INT_MSK1/SRC1 0x18/0x1c (LINE_END [3:0], DMA_FRM_START [7:4], DMA_FRM_END [11:8], DMA_ERROR b12, ABORT_DONE b13, OTF_OVERLAP [17:14]), both write-1-to-clear; DPHY_CMN_CTRL 0x24: ENABLE_CLK b0, ENABLE_DAT [4:1], HSSETTLE [31:24]; ISP_CONFIG(ch) 0x40+0x10*ch: VC [1:0], DATAFORMAT [7:2] (RAW10 = MIPI data type 0x2b), PARALLEL b11, DOUBLE_CMPNT b12 (=1 on the 7880); ISP_RESOL: HRESOL [15:0], VRESOL [31:16]; DMA(ch) 0x1000+0x100*ch: CTRL (DISABLE b0, UPDT_PTR_EN b1), FMT (PACK12 b14, DIM b15), ADDR1..8 at +0x10, BYTE_CNT +0x40), start order = SW reset, HS settle (32 for the 2312x1732 modes), lanes, channel config, interrupt masks (0x011fffff / 0x00003ff0), DMA, shadow update, D-PHY clock lane + CSI_EN. Measured on the phone before: PMU 0x0714/0x0718 = 0 (D-PHY isolated), ISP sysreg 0x144F1040 = 0 (D-PHY in reset), the eight RX byte clock selectors CMU_ISP 0x230-0x24c = 0x00200000 (oscillator selected, bit 12 = 0), CSIS0/1 VERSION 0x04010000.
Kernel patches on branch a5y17lte (checkpatch: only the by-design missing Signed-off-by): 0045 PHY: samsung,exynos7880-mipi-video-phy variant in phy-exynos-mipi-video.c (+ PMU regs, binding): CSIS0 isolation 0x0714 reset bit 0 of the CAM0 sysreg, CSIS1 0x0718 bit 1, DSIM0 0x070c bit 0 of the DISP sysreg; 0046 binding samsung,exynos7880-csis.yaml; 0047 driver drivers/media/platform/samsung/exynos7880-csis/exynos7880-csis.c (~1000 lines): platform driver per receiver, D-PHY via phy_power_on, RX byte clock selectors switched to the PHY clock through the CMU_ISP syscon (and polled), full CSIS programming for 4 lanes / VC0 / RAW10 / 2-D DMA, one media device per receiver with the receiver subdev (sink pad = sensor, source pad = video node, pass-through formats), a vb2 dma-contig capture node (/dev/videoN, V4L2_CAP_IO_MC, formats SGRBG10 and SGRBG10P, buffers sized for 16 bit per pixel because the DMA packing is unknown), async notifier that binds the sensor (the sensor then gets /dev/v4l-subdevN), interrupt handler that counts frame start/end, DMA start/end, errors and completes buffers (frames without a queued buffer go to a scratch buffer), debugfs <dev>/stats (counters, last DMA byte count, FRM_CNT, D-PHY status), <dev>/pack12 (DMA packing bit, default 1) and <dev>/hs_settle.
Config: MEDIA_PLATFORM_DRIVERS, V4L_PLATFORM_DRIVERS, PHY_EXYNOS_MIPI_VIDEO, VIDEO_EXYNOS7880_CSIS (built in; MEDIA_PLATFORM_DRIVERS was another silently missing symbol). DT: mipi_phy in the PMU node, syscon_cam0 (0x144f1040), syscon_disp (0x148f100c), cmu_isp (syscon 0x144d0000), csis0 (0x14420000, SPI 144, phy 0, muxes 0x230-0x23c) and csis1 (0x14460000, SPI 145, phy 2, muxes 0x240-0x24c) with endpoints linked to the sensors in the board DT.
Image: `DECON=1 MILESTONE=m21a ./build-mainline.sh`, out/a5y17lte-mainline-m21a-boot.img, 17041424 B, sha256 234e9eea38f53d90edb5a1f53ed1393f8d9076480ade2fc4b5747190702982b1, copy in ~/a5-reflash. m20b stays the intermediate fallback, m19f the daily one.
Test plan after the flash: dmesg "CSIS version 0x4010000" and "bound sensor ..." for both receivers; /dev/media0-1, /dev/video0-1, /dev/v4l-subdev*; stage A: stream with v4l2-ctl (needs v4l-utils on the phone) and read /sys/kernel/debug/14420000.csis/stats: frame_start/frame_end/dma_end must count up and err0_seen/err1_seen stay 0 (proves the MIPI link); stage B: dump frames to a file, the DMA byte count tells the packing (w*h*1.25 = 5005300 packed 10 bit, w*h*1.5 = 6006360 packed 12, w*h*2 = 8008448 16 bit) and a PC-side debayer gives the Bayer order; then sensor controls and the Megapixels config (stage C).

## 163. m21a on the phone: the MIPI link works, DMA needs the SysMMU out of the way, data layout still unclear (2026-11-29)
m21a flashed (BOOT only, hash verified); v4l-utils installed on the phone with Jimmy's OK (apk add v4l-utils, 1.32).
Boot: both receivers probe ("CSIS version 0x4010000", "bound sensor s5k3p8 6-002d" / "8-0010"), /dev/media0-1, /dev/video0-1 ("exynos7880-csis capture", V4L2_CAP_IO_MC), /dev/v4l-subdev0-3; media-ctl -p shows sensor -> receiver -> capture node with every link ENABLED,IMMUTABLE and SGRBG10_1X10/2312x1732 on all pads. (The v4l2 names are BA10 = SGRBG10 16 bit and pgAA = SGRBG10P packed; 'pGAA' is not a valid name.)
STAGE A PASSED: streaming the rear camera, the receiver counts frame_start == frame_end, 443 in 15 s (about 30 fps), FRM_CNT counts up, D-PHY clock lane active, only one INT_SRC0 error bit ever seen (0x100 = lost frame end on VC0, the truncated first frame), no SOT/ECC/CRC errors: the sensor's MIPI stream is received cleanly with HS settle 32 and 4 lanes (PHY power-on, clock selectors, CSIS programming all work).
DMA: with the stock state NO frame is written (dma_end 0, DMA_ERR_CODE 0x20 = DMAFIFO_FULL). Cause: the ISP SysMMUs (0x14470000/0x14490000/0x144a0000, v6.0) are left BLOCKED (CTRL 0x3, STATUS 0x1) and the vendor DT puts both receivers behind sysmmu_isp0. Writing 0 to CTRL of 0x14470000 (bypass; live, /dev/mem) makes the DMA deliver frames: dma_end counts up, 8252832 bytes per frame in 16 bit mode (6196768 in pack12 mode), buffers filled contiguously from the start, nothing written beyond that; the first frame is cut off (1280 bytes). So the driver must unblock/bypass that SysMMU (or use exynos-iommu); not done in the driver yet.
Still open: (1) every capture reports DMA_ERROR (INT_SRC1 bit 12, DMAFIFO_FULL) continuously (about 290 error interrupts per frame: the interrupt rate is high, 3800-5400 irqs for 20 frames), (2) the written byte count (4126416 samples) is 3 % more than 2312x1732, (3) the data does not decode into an image: 16 bit mode gives about 81 % samples at the sensor black level 64 (+-3) and the rest bright samples that sit at positions 2 mod 4 with gaps that are multiples of 4, arranged in bands with black bands in between (about 160 rows period) and a slight diagonal skew; 12 bit packed mode (pack12 = 1) decodes as 12 bit pairs with value 64 for the black part and repeats a 3-line record (black / data / saturated 1022-1024); the sensor's solid-colour test pattern writes (0x0600-0x0608) did not produce four clean values; DOUBLE_CMPNT cleared makes it worse (overflow error, no frames), so it stays 1; switching the receiver's clock gating off (CLK_CTRL 0x08, DMA_CLK_CTRL 0x1408) changes nothing; CCORE ISP_CAM/ISP clocks are enabled (BUS_PLL/2 selected, divider 1). Not yet tried: lighting the sensor (to tell a real dark image from garbage), DMA 1-D mode and other DATAFORMAT values, other buffer start alignment, HRESOL scaling, DMA bandwidth/BTS.
Tools: mainline/tools/csis-capture-test.py (Python V4L2 capture with 12 MB buffers pre-filled with 0xAA to see exactly which bytes the DMA writes, optional sensor test pattern TP=<bus>,<addr>, live register pokes REGOPS="off,set|clr|w,val;..." on the receiver). The SysMMU bypass and the debug pokes are live only (a reboot undoes them).

## 164. Camera step 3: stage B decoding experiments on m21a (2026-11-29)

Setup: m21a, rear camera, ISP SysMMU 0x14470000 bypassed live, receiver poked live through /dev/mem (REGOPS in csis-capture-test.py; new env TPV=<value> writes the same value to all four sensor test-pattern channels).

- Bright-scene test (Jimmy held the rear camera at a lamp): the 16-bit capture is statistically identical to the dark ones (81 % of samples at black level 64, same top values). A uniform sensor test pattern (0x0602-0x0608 = 0x200, 0x0600 = 1, writes acked, tested twice) changes nothing either. So the content does not follow the sensor's pixels.
- Frame layout in memory: the DMA output has bands of rows (about 160-row period, slightly skewed) that are clean black (64 +-3) alternating with bands of random-looking values up to 1023; in the 4-sample view only one sample in four carries the "data".
- DMA_FMT live pokes (0x1004, take effect on the next frame): bit 13 (DUMP) gives raw 4-byte units holding two 12-bit values in 3 bytes plus a zero byte (black = 0x100 = 64 << 2), same image as the normal mode; bit 15 (1-D) and bit 12 (byte swap) change the layout but give no image. The vendor header (fimc-is-hw-csi-v4_0.h) names DMA_FMT bit 14 PACK12, 13 DUMP, 12 BYTESWAP, 15 DIM.
- ISP_CONFIG DATAFORMAT (0x40) needs the shadow update (CMN_CTRL bit 16) to apply. RAW8 (0x2A) shows the raw payload bytes: the RAW10 packed pattern 16 16 16 16 x (four MSB bytes at black level 0x10 plus a random LSB byte), i.e. the link carries packed RAW10 at black level; frames are 5,179,440 bytes, 3.5 % more than 2312 x 1732 x 5/4. RAW12 (0x2C) gives 6,882,112 bytes; clearing DOUBLE_CMPNT still gives no frames.
- A period of 464 five-byte groups (2320 bytes) shows up in the raw RAW8 stream (autocorrelation 0.59), which matches neither 2890 bytes per line nor anything obvious; stride and frame size are still not understood.
- Changing the receiver lane count (CMN_CTRL bits 9:8) while streaming stops the frames: the sensor really sends four lanes.
- DMA_ERR_CODE 0x1404 reads 1 only at the first frame, 0 afterwards; DBG_DMAFIFO 0x1448 not read yet.
- Front camera (/dev/video1) did not stream: its RX byte clock selectors (CMU_ISP 0x240-0x24c read 0x4201000, status 0x640-0x64c read 0) never settle, bit 26 is set in their reset value; CMA fragmentation also made the 12 MB buffers fail after repeated tests. Not investigated further.

Reading: the receiver, the link (no CRC/ECC/SOT errors) and the DMA work, but the sensor's image content looks like black frames plus corruption that does not respond to light or the test pattern. Next candidates: the sensor side (analog/pixel supply or the setfile in use, a mode that really outputs the test pattern), the stream layout (3.5 % extra data, 2320-byte period), and the DMA FIFO overflow errors.

## 165. Camera step 3: the captured data is independent of the sensor; frame-size errors (2026-11-29)

More m21a experiments (rear camera, SysMMU bypassed). New tools: csis-capture-test.py got env I2CBUS=<bus>,<addr> + I2CW="reg,val;..." (sensor register writes after STREAMON) and TPM (test pattern mode).

- The data does not follow the sensor at all: analogue gain 0x0204 = 0x800 and exposure 0x0202 = 0xE00, doubled line length 0x0342 = 0x2800 (slower frame rate), sensor test pattern modes 1-4 with value 0x3ff/0x200 (0x0600 reads back what is written): the value histogram stays the same (64 = 1.6 M, 65, 60, 63, 67; 81 % black). The sensor itself is healthy: model id, frame counter, exposure 0x200, again 0x20, dgain 0x100 read back right while streaming; rails (2.8 V, 1.0 V, 1.8 V) are enabled, reset released.
- CSIS DBG_INTR_SRC (0xC8, fields from the vendor header: bits 0/4 VSYNC rise/fall, 8 early FS, 12 early FE, 16 truncated frame, 20 frame-size error, per channel) reads 0x00111011 while streaming: frame-size error + truncated frame + early FE on channel 0. The frame-size error clears (0x00011011) when ISP_RESOL is set so that H x V is about 4.1435 M pixels: 2312x1792 or 2392x1732 (not 2312x1732 = 4.004 M, not 2312x1740). The DMA extent per frame (8,252,832 B in 16-bit mode, 5,179,440 B in RAW8 mode, 6,196,768 B pack12, 6,882,112 B RAW12) is consistent with an input of about 5.18 MB per frame = 4.1435 M RAW10 pixels, i.e. 1792 lines of 2890 B instead of 1732 (60 extra lines) or 2392 pixels per line. Extent does not depend on RESOL.
- RAW8 stream (DATAFORMAT 0x2A + shadow update) is the packed RAW10 byte stream: MSB bytes 0x10/0x0F (black 64, 63) and a random LSB byte every 5th byte; stride in memory = HRESOL + 8 = 2320 B (16-byte alignment), so the DMA does honour the programmed line width.
- Vendor facts found: the 3P8 sensor format is V4L2 SBGGR10 (Bayer order BGGR, not our guessed GRBG); VC0 RAW10, VC1 RAW10, VC2 user data; only the 4624-wide modes have the PDAF tail VC; DMA_FMT 0x1004 bit 12 byte swap/13 dump; DBG_AXIM/TRXFIFO/DMAFIFO_INFO at 0x1440/0x1444/0x1448 (DMAFIFO max watermark reads 0x1e, TRXFIFO 1); S4S (CSIS1) D-PHY has its own byte clock enable bit 21 in DPHY_CMN_CTRL.
- Front camera: still not streaming (RX clock muxes of CSIS1 never settle, D-PHY clock lane stays in stop state), the sensor debugfs `stream` of 8-0010 got stuck at "Operation already in progress" after a failed start.

Open: where the 60 extra lines / 80 extra pixels come from and why the content never changes with the sensor. Ideas: sensor line length output (check 0x034C readback and the real MIPI packet WC), the two receivers/PHY mapping (is the rear sensor on D-PHY S4 and CSIS0?), a sensor mode that really changes the output size to find out whether the pixels respond, DMA FIFO overflow (DBG_DMAFIFO max 0x1e).

## 166. m21b built (2026-11-29, NOT flashed yet)
`DECON=1 MILESTONE=m21b ./build-mainline.sh`, out/a5y17lte-mainline-m21b-boot.img, sha256 392f5040f262275a8716a1fc624ef09f5312b3a7acb4fe43e898fd53858b277f, copy in ~/a5-reflash. New over m21a (kernel patches 0048/0049): the CSIS driver puts the ISP SysMMU into bypass itself (DT sysmmu_isp0 syscon 0x14470000, `samsung,isp-sysmmu`), `samsung,slave-phy` sets the S4S byte clock enable (bit 21 of DPHY_CMN_CTRL) for CSIS1, BGGR10 media bus code/pixel formats in the receiver and the sensor (vendor format SBGGR10), debugfs knobs per receiver: hres, vres, isp_config_set, isp_config_clr, dma_fmt_set (applied at the next stream start). m19f stays the daily fallback, m20b the intermediate one.

## 167. m21b on the phone: SysMMU bypass works in the driver; the front camera streams once PHY_2 is selected; both sensors output black (2026-11-29)
m21b flashed (BOOT only, reflash-mainline.sh check + boot, read-back verified) and booted: both receivers and sensors probe ("bound sensor", CSIS 0x4010000), media0/1, video0/1.
- The driver's SysMMU bypass works: rear capture without the manual /dev/mem write gives frames (SysMMU CTRL reads 0x3/STATUS 0x1 until the first stream).
- Front camera: with the slave byte clock bit alone still no HS clock (DPHY_STATUS 0xf1, no IRQs); the vendor fimc-is code (ischain/fimc-is-v5_10_0/fimc-is-hw-chain.c) sets bit 3 of SYSREG_ISP_MIPIPHY_CON (0x144F1040) for sensor instance 1: "MIPI PHY select to PHY_2 for CSIS1". With bit 3 set before streaming the front camera streams at 30.00 fps, DPHY_STATUS shows data lanes active, the RX clock selector settles, and the frames have EXACTLY 2312 x 1732 x 2 = 8,008,768 B (no frame-size error, no extra lines), 100 % of the samples in 62..67 (clean black pedestal 64, no garbage bands). So the receiver path (PHY, CMU muxes, CSIS, DMA, SysMMU bypass) is correct for the front camera. Patch 0050 puts bit 3 into the CSIS1 PHY's reset value (not yet built into an image; the live test wrote it by hand).
- But the FRONT image is black too: solid test pattern (0x0600 = 1, value 0x2c0) and colour bars (0x0600 = 2) change nothing, same as on the rear. All sensor registers read back as written (mode table, PLL 0x0306/0x030e, 0x0112 = 0x0a0a, 0x0114 = 3 (4 lanes), 0x0b0e, 0x30e2, 0x0104 = 0 no hold, frame counter runs). Rear: garbage in the whole frame plus 60 extra lines (244,064 B, a 3.5 % surplus) that the front does not have; the rear table (setfile B, PDAF) enables the tail (0x30E2 = 1, vendor macro S5K3P8_TAIL_DISABLE writes 0). Disabling 0x30e2/0x3058/0x0b0e live changed nothing on the rear. QoS/XIU defaults in the ISP sysreg (0x144F0500 = 0x4444, 0x600 = 0x44444444, XIU_IS1_TARGET 0x1054 = 0x60820) differ from the vendor BTS values (6 / 0xC / 0x2060); writing the vendor values changes nothing.
- Lineage's camera-open power sequence (camera-power-dmesg.txt): sen_rst low, avdd_en, core_en, af_en, VDDIO_1.8V_CAM, sen_rst high, then the MCLK pin function; ours enables the clock before the reset release.
Open: why the sensor output is black and ignores the test pattern on both sensors (power-up order/timing, analogue supply actually present?, a firmware step), and the rear's garbage.

## 168. m21c built (2026-11-29, NOT flashed yet)
`DECON=1 MILESTONE=m21c ./build-mainline.sh`, out/a5y17lte-mainline-m21c-boot.img, 17043472 B, sha256 20d3af8e7ea8ef01ba2786d86870dac1456e4f8951002a12a4c976943916b38a, copy in ~/a5-reflash. New over m21b: patch 0050 (CSIS1 PHY: bit 3 = select PHY_2 together with the reset bit, so the front camera works without the manual /dev/mem write) and patch 0051 + DT: the sensor driver follows the vendor power-up order (reset released first, then the MCLK pad switched from the idle pin state to function 2 via an optional "mclk" pinctrl state; the m21b order had the clock running before the reset release). Test: does the black output / ignored test pattern change on either sensor. m19f stays the daily fallback, m20b the intermediate one.

## 169. m21c on the phone: front camera works without hand pokes, sensors still output black (2026-11-29)
m21c flashed (BOOT only, verified) and booted. Both sensors/receivers probe. Front: streams without the manual PHY bit (patch 0050), frames exactly 2312 x 1732 x 2 B, 100 % black pedestal 62..67. The MCLK pad now idles in function 0 and switches to function 2 after the reset release (patch 0051; the pinmux file shows the idle state while the sensor is not streaming): no change. The front test pattern still has no effect, also when written during a stream stop/start (0x0100 = 0, pattern regs 0x0600 = 1, 0x0602-0x0608 = 0x2c0, 0x0100 = 0x100). Rear unchanged (81 % black, 3.5 % surplus bytes). Reading the firmware window (0x6028/0x602A then 0x6F12) returns junk (0xfc40, 0xe7ef), so it is no usable check of the firmware load.
Status: PHY, CMU muxes, CSIS receiver, DMA, SysMMU bypass and V4L2 nodes are done and verified on the front camera. What is missing is image content from the sensors: black frames regardless of light, gain, exposure or test pattern. Not tried: Lineage reference dump of the sensor registers while its camera app runs (needs the Lineage SYSTEM again), sensor mode 0 (4624x3466), the vendor's per-frame exposure/gain sequence, power rails measured with a meter.

## 170. m21c: more sensor-side checks, all negative (2026-11-29)
All on the front camera (clean frames) unless noted.
- Maximum exposure (0x0202 = 0xE00) and a high analogue gain (0x0204 = 0x800) leave the picture unchanged: still 100 % black pedestal with the same +-1.5 noise, which a real analogue readout at that gain could not give. So the output is a synthetic black frame, not pixel data.
- The firmware window is correct: indirect writes (0x6028/0x602A + 0x6F12) read back right through the read path 0x602C/0x602E + 0x6F12 (0x162C = 0x8080, 0x164C = 0x5555, 0x164E = 0x5500, 0x166C = 0x4040, 0x4A00 = 0x0088). (The earlier junk was reading with the write registers.) 0x6010 (ARM start) is write-only. Digital gains 0x020E-0x0214 and 0x3062-0x3068 read 0x0100 (1x), analogue 0x0204 = 0x20, 0x0104 = 0 (no hold).
- The sensor frame rate is exactly 30.000 fps (600 frames in 20.000 s), so MCLK 26 MHz and the PLL are right.
- Replaying the vendor stream-on sequence (0x6028 = 0x4000, then 0x0100) changes nothing.
- Full-resolution mode (vendor setA 4624x3466 table replayed live, receiver set to 4624x3466 with the hres/vres knobs): the front frames then show the same kind of garbage as the rear (about 16 % of the samples outside black, evenly spread, phase drifting), so the garbage is a receiver/data-rate effect (the packed RAW10 byte stream leaking through when the frame does not match), not a property of the rear sensor.
Remaining ideas: a Lineage reference dump of the sensor registers (needs the Lineage SYSTEM), other test pattern registers (0x0600 is writable but has no visible effect), vendor sensor bring-up details not in the cis file (the fimc-is power/pinctrl DT sequences, sensor "check_rev"/OTP steps).

## 171. Plan: sensor register reference from Lineage (2026-11-29, prepared, nothing flashed)
Everything on Nura that can be checked from the SoC and the sensor's own registers is verified (EVIDENCE 163-170) except what the vendor does that is not visible in its sources. The remaining lever is a known-good register image of a streaming S5K3P8: mainline/tools/lineage-sensor-dump.sh dumps the direct register space (read-only i2ctransfer, rear = i2c-2 @0x2d, front = i2c-4 @0x10 on Lineage) while the Lineage camera app runs; then diff against the same ranges on Nura (the same i2ctransfer loop works there with -f, bus 6 @0x2d / bus 8 @0x10). Needs: Lineage re-flashed by Jimmy (RECOVERY, BOOT, SYSTEM, as in EVIDENCE 151), i2c-tools on the Lineage image (to be checked), then the Nura restore (reflash-mainline.sh with m21c or m19f + r17; r17 SYSTEM image kept in ~/a5-reflash). Not started; waiting for Jimmy's decision.

## 172. Stage C prepared: sensor controls, Megapixels config, m21d built (2026-11-29, NOT flashed)
Patch 0052: S5K3P8 gets V4L2_CID_EXPOSURE (reg 0x0202, 1..3600 lines, default 512), V4L2_CID_ANALOGUE_GAIN (0x0204, 0x20..0x200, 0x20 = 1x) and V4L2_CID_DIGITAL_GAIN (0x020e..0x0214, 0x100..0x1000), written when streaming starts (__v4l2_ctrl_handler_setup under the state lock) and on change while powered. The CSIS capture node now offers only BG10 (16 bit, bytesperline = width * 2), no longer the mislabelled "pBAA", pack12 off by default, and sizeimage has a 1/8 margin (the DMA does not stop at the buffer size and the rear sensor sends 3 % more data than the image: with the old 8,015,872 B buffers a rear frame of 8,252,832 B would have overrun by 237 KB). Device package 3-r18: /usr/share/megapixels/config/samsung,a5y17lte.conf (pmos/device-samsung-a5y17lte/a5y17lte-megapixels.conf: SensorDriver s5k3p8, BridgeDriver exynos7880-csis, one mode 2312x1732@30 BGGR10, rear Rotate 90, front Rotate 270 + Mirror (orientation guessed); links are immutable so the pipeline only sets formats on the sensor and the receiver pads). The conf is NOT yet on the phone (SYSTEM write, needs Jimmy's OK; a rebuilt rootfs carries it).
Image: `DECON=1 MILESTONE=m21d ./build-mainline.sh`, out/a5y17lte-mainline-m21d-boot.img, 17043472 B, sha256 4443614bed10c63dd3d9fac3f2fb98eaecbb7a360ab29104013637a48c8e0e68, copy in ~/a5-reflash. Fallbacks unchanged: m19f daily, m20b intermediate (m21c = last camera test image).
Megapixels will show a black picture until the sensor gives real pixels (EVIDENCE 170); the point of this step is a working V4L2 graph with controls.

## 173. m21d on the phone (2026-11-29)
Flashed (BOOT only, verified) and booted. Both sensors/receivers probe. Capture node: only BG10, 2312x1732, bytesperline 4624, sizeimage 8,515,584 (margin works), plain `v4l2-ctl --stream-mmap` streams both /dev/video0 and /dev/video1 at 30.00 fps with the driver doing everything (SysMMU bypass, PHY_2 select). Sensor subdev controls present: exposure 1..3600 (512), analogue_gain 32..512 (32), digital_gain 256..4096 (256); values written to the live sensor (checked with i2ctransfer below in the same run).

## 174. Megapixels config on the phone, both cameras listed (2026-11-29, Jimmy: "install the Megapixels config on the running phone, you have my OK")
Installed /usr/share/megapixels/config/samsung,a5y17lte.conf on the running phone (one small SYSTEM file write). First version failed: both cameras resolved to the LAST csis (media1, subdev3), because both receivers have the same bridge driver name and both sensors the same entity name prefix "s5k3p8". Fix: SensorDriver and the pipeline entity use the full entity names "s5k3p8 6-002d" (rear) and "s5k3p8 8-0010" (front). `megapixels-findconfig` now lists Rear = media0 / subdev1 / video0 and Front = media1 / subdev3 / video1, mode 2312x1732@30 [BGGR10]. `megapixels-getframe -c 0/1` takes frames through libmegapixels (8,515,584 B each, black pictures). The entity names depend on the i2c bus numbers 6/8 of the DT. The repo copy (device package 3-r18) has the fixed config.

## 175. Lineage reference captured (2026-11-29, Jimmy: ready / wipe is fine / fresh EFS pull; later "dump all sensors including vibrate, always-on too")
Safety first: fresh read-only pulls from TWRP into ~/a5-backup-20261129 (EFS, CPEFS, PERSISTENT, PARAM, and the TWRP RECOVERY image; phone hashes = PC hashes, SHA256SUMS there); older backups verified on the OS partition (/media/jimmy/OS/backupa5: EFS, RADIO, PARAM; /media/jimmy/OS/a5-backup: older EFS, BOOT images, SYSTEM-p19 original). Lineage recovery.img (2b109a2a...) written to RECOVERY (read back OK), Lineage zip sideloaded (install status 0, vendor 245,600,256 B written), Jimmy booted it and enabled Rooted debugging. i2ctransfer exists on Lineage; buses i2c-2 (rear 0x2d) and i2c-4 (front 0x10) are exynos5-i2c.
Captured while the Lineage camera app streamed (read-only i2ctransfer): mainline/lineage-dump/sensor-rear-lineage.txt and sensor-front-lineage.txt (selected ranges, lineage-sensor-dump.sh; fixed for mksh arithmetic) and sensor-front-lineage-full.txt (0x0000-0x0FFF, 0x3000-0x3FFF, 0xF000-0xF7FF). First comparison of the rear dump with our table values: the Lineage camera runs the sensor in full resolution (0x034C = 0x1210, 0x0900 = 0x0011, 0x0382/0x0386 = 1, AE exposure 0x0202 = 0x1995, frame length 0x0340 = 0x199d), so those mode registers differ by design; 40 of our table registers match exactly, plus 0xF470 (table 0x0008, Lineage 0x0010) and 0xF496 (0x0048 vs 0x0045) differ (firmware-side registers).
Sensors (Jimmy's addition), mainline/lineage-dump/sensors/sensors-all-lineage.txt: read-only sysfs (name/vendor/raw/thresholds/poll delays only; skipped calibration, selftest, prox_probe, mcu_reset/update/test/dump, power_on/off, send_instruction) + dumpsys sensorservice + vibrator + doze settings. Hub MCU STM32F410TBY6TR rev ST0118011800; K6DS3TR accel + gyro, AK09916C magnetometer (status NG at the time, ASA 0), LPS25H barometer, TMD3725 light/proximity/CCT (prox thresholds detect high/low 250/130, trim 29; light coef -830,1100,-1180,1000,925,3521,2095). Android list: 16 hardware sensors, "always on"/wake-up ones: proximity (wakeUp), significant motion, tilt detector, pick-up gesture (all wakeUp, one-shot/special-trigger), plus SContext (sensorhubs), interrupt gyro, step detector/counter (non-wakeUp), light CCT. Active clients at capture: accelerometer 66.7 ms. Vibrator: /sys/class/timed_output/vibrator/enable (0), Android vibrator manager id 0 without amplitude control or frequency profile; doze/AOD settings are unset (null).

## 176. Lineage reference, static part (2026-11-29, Jimmy: "grab reference dumps for OTHER subsystems too so we never have to reinstall Lineage")
Read-only collection (mainline/tools/collect-static.sh, run as root over adb on Lineage; files in mainline/lineage-dump/{ect,gpu,display,thermal,charger,mfc,system}/). Lineage's kernel has no /dev/mem, no clk debugfs and no /sys/firmware/fdt, so "register dumps" are limited to what vendor debugfs/sysfs exposes; but it has **debugfs ect/**: Samsung's ECT tables (dvfs_table, asv_table, ap_thermal, pll_list, mif_timing_parameter, minlock_table, general_parameter, all_dump; EVIDENCE has only highlights).
- ECT dvfs: CPUCL0/CPUCL1 max 1872 MHz, min 449 MHz; ap_thermal: per-cluster max-frequency steps by temperature: 20-75 C 1872 MHz, 76-85 C 1794, 86-90 C 1586, 91-100 C 1242, 101-105 C 757, 106-114 C 449 MHz. Thermal zones 0-2 (CPUCL0, CPUCL1, G3D) are step_wise with trip points at 20/76/86/91/96/101/106 C and 115 C (zone 2 (G3D): 76/81/86/91/96/101/115), cooling devices thermal-cpufreq-0/1 (14 states), thermal-gpufreq-0 (4 states), battery.
- GPU (Mali-T830 MP3, core mask 0x7, governor "Interactive", dvfs on): GPU OPPs (MHz / uV): 962 / 918750 (needs mif 1539000, cpu 1482000), 845 / 856250, 756 / 812500, 676 / 775000, 548 / 718750, 449 / 675000, 343 / 612500 (the last one is the S-Boot clock we run at). Utilisation thresholds in the asv_table (min/max load), down_staycount 1 for all.
- devfreq: mif (17000010), int (17000020), disp (17000030), cam (17000040) governors/OPPs in system/devfreq-idle.txt.
- Display: decon debug files, backlight "panel" (brightness/max), psr_info; display/decon-disp_dump is empty at idle.
Not available on Lineage: /dev/mem, regmap of the PMU (crashes, not touched), MFC registers (no debugfs; only video nodes and the firmware path).
Dynamic captures (GPU load, MFC video, charger plugged in a wall charger, flash LED) follow with Jimmy's help.

## 177. Lineage reference, GPU under load (2026-11-29, Jimmy ran a game; three captures)
mainline/lineage-dump/gpu/mali-sample-load{,2,3}.txt (mainline/tools/lineage-sample.sh, 0.5 s samples of GPU clock/utilisation/voltage, CPU0/CPU4 clocks, the three TMU zones, mif/int/disp/cam devfreq, then time_in_state, gpu_status, DVFS locks, cooling states, mali dmesg). Load 2 (60 s, heavy): GPU 756 MHz in 82 of 120 samples, 962 MHz in 19, 845 in 7, 676 in 10, utilisation up to 100 %, CPU0 1872 MHz, hottest zone 68 C, mif devfreq 1539 MHz, no GPU reset; load 3: mostly 343 MHz with 962 MHz in 17 samples; load 1 (40 s): up to 676 MHz at 86 %. GPU time_in_state (load 2): 343 MHz 96105, 449 2378, 548 1646, 676 1956, 756 8443, 845 1010, 962 2192 (units of the vendor counter). So Lineage's Interactive governor goes to 962 MHz at 918.75 mV only with mif 1539 MHz and CPU 1482+ MHz as in the asv_table (EVIDENCE 176).

## 178. Lineage reference: MFC hardware video decode of YouTube 1080p VP9 (2026-11-29)
Reference data point (Jimmy, Lineage, YouTube Stats for nerds in the Jelly browser/WebView, video hLQl3WQQoQ0, vp09.00.51.08.01.01.01.01.00, 1920x1080@25): 9 dropped of 2243 frames (0.4 %), buffer health 99.11 s, connection 24122 Kbps. Compare EVIDENCE 157 (Nura, Firefox ESR with software GL and software decode, 360p/240p VP9): 67-72 % dropped. Caveat for the comparison: different browser, GL stack and resolution, so the gap is bigger than the decoder alone, but the order of magnitude is the point.
Capture (mainline/tools/lineage-mfc-capture.sh; files in mainline/lineage-dump/mfc/ and gpu/mali-sample-video-playback.txt), 20 s of playback:
- The decoder is the MFC in hardware: /proc/interrupts: IRQ 386 `12c30000.mfc0` ticked 553 times in 20 s = 27.6 per second, one interrupt per decoded frame at 25 fps; runtime_status of 12c30000.mfc0 active (the pd-mfcmscl domain reports "unsupported"). dmesg: `s5p_mfc_open: MFC open completed [0:1] version = 160106`, `vidioc_s_fmt_vid_out_mplane: Dec input codec(18): VP9 Encoded Stream`, `s5p_mfc_init_memctrl: [1] Base Address : 10000000`, per instance `mfc_qos_operate: QoS request` / `QoS remove` with `int: 267000, mif: 546000, cpu: 0, kfc: 0` (the vendor driver raises the INT and MIF devfreq clocks while decoding), `dec stop_streaming ... DPB flush` on seeks. So the MFC firmware/hardware version is 0x160106 (v10-class), it decodes VP9.
- Process: media.codec (android.hardware.media.omx@1.0-service, pid 3624, user mediacodec) holds /dev/video6 open (plus /dev/ion); libExynosOMX_Core.so / libExynosOMX_Resourcemanager.so in /vendor/lib; the nodes are video6 = s5p-mfc-dec0, video7 = s5p-mfc-enc0, video8 = s5p-mfc-dec-secure0, video9 = s5p-mfc-enc-secure0 (V4L2 mem2mem multiplanar). Firmware blob: /system/vendor/firmware/mfc_fw.bin (778,268 B, sha256 8eb7c1525f1b6313...; copied to ~/a5-reflash/lineage-firmware, NOT in git). The boot-time load line is gone from the dmesg ring buffer, so the path comes from the file and the vendor driver source (hadk).
- CPU during playback: 47.5 % busy over 20 s on 8 cores, but that includes the browser's own renderer (about 119 % + 71 % of one core in top), a CPU meter app (109 %), surfaceflinger 19 %; media.codec itself only 6.4 %: the video decode is not on the CPU.
- GPU during playback (the browser composes through the Mali): clock samples 548 MHz x28, 449 x4, 756 x5, 676 x2, 845 x1, so playback needs the GPU between 449 and 756 MHz, not the 343 MHz idle clock (see gpu/mali-sample-video-playback.txt).
- No MFC debugfs/sysfs register interface exists on Lineage (ls /sys/kernel/debug: no mfc entry), no /dev/mem: register state of the MFC could not be dumped. Next step for the MFC driver work: the vendor MFC driver source in ~/hadk (drivers/media/platform/exynos/mfc, read-only, allowed) plus mainline s5p-mfc (v10/v6 register layout, mfc_fw.bin version 160106).

## 179. Roadmap: parity with Lineage (2026-11-29, Jimmy)
Measurable finish line for the eventual complete Nura stack = the Lineage numbers captured today (EVIDENCE 176-178): YouTube 1080p VP9 at 0.4-0.7 % dropped frames, GPU reaching 962 MHz at 100 % load, CPU at 1872 MHz, hottest zone 68 C with zero GPU resets. Goal buckets (Jimmy's notes; the technical routes in brackets are his and not yet checked by me):
- GPU: Panfrost at real clocks up to 962 MHz (needs a real clock driver for CMU_MIF, the 962 MHz step needs mif 1539 MHz and cpu 1482 MHz in Lineage's asv_table, [forward-port of Kaustabh Chakraborty's exynos7870 series]) plus thermal management (TMU driver). Realistic target: 50-70 % of the Lineage Mali-blob performance (Panfrost is generally slower than ARM's closed driver on Midgard).
- Video: MFC hardware decoder driver so YouTube 1080p VP9 plays with under 2 % drops instead of today's 67 % with software decode. Standalone project (weeks).
- CPU: raise the cap from 1482 MHz towards Lineage's 1872 MHz once the TMU driver lands (Lineage's ECT ap_thermal steps: 1872 MHz up to 75 C, 1794 to 85 C, 1586 to 90 C, 1242 to 100 C, 757 to 105 C, 449 above; EVIDENCE 176).
For now the focus stays on the camera: finish the Lineage dumps and return to Nura for the rear sensor register diff.

## 180. Lineage reference: charger negotiation, PC versus wall charger (2026-11-29)
Logger (mainline/tools/lineage-charger-log.sh, 2 s samples into the phone's storage, pulled afterwards; mainline/lineage-dump/charger/charger-log.txt; adb has no link on a wall charger, so Jimmy moved the cable PC -> wall -> PC during the run). Battery was 100 % (4.36 V), so the charge current is small (about 0.2-0.4 A); what matters are the negotiated states:
- PC USB (t=0): MUIC /sys/devices/virtual/sec/switch attached_dev = USB, usb_state USB_STATE_CONFIGURED, vbus_value 5V, battery batt_charging_source = 4 (USB), power_supply usb online, current_max 500000 (500 mA).
- Cable out (t=20-24): attached_dev = No, source 1 (none), ac/usb current_max fall back to 450000, battery current negative (-0.4/-0.57 A discharge).
- Wall charger (t=24): attached_dev = TA (travel adapter, plain 5 V, vbus_value 5V; no AFC fast charge: afc_disable 0, still 5 V), source 3 (AC), power_supply ac online, current_max starts at 500000, **1200000 six seconds later (t=30), 1800000 at t=66** (about 42 s after plugging): the vendor battery code ramps the input current limit in steps (500 -> 1200 -> 1800 mA, with batt_tune_input_charge_current 1800, batt_tune_fast_charge_current 2100, batt_tune_float_voltage 4350, batt_tune_chg_limit_cur 1100 from the battery's tuning attributes).
- Back to the PC (t=104-114): adc 0x1f (no cable) for a moment, then attached_dev USB, source 4, current limit 450 then 500 mA.
Take-away for our s2mu004-charger driver: the cable type comes from the MUIC (S2MU004 device type register, bit "TA" versus "USB"), not from the ADC value (adc reads 0 for both USB and TA); a wall charger is a dedicated-charger (DCP/TA) attach and then the limit goes 500 -> 1200 -> 1800 mA after a delay; the PC stays at 500 mA. So the open item of EVIDENCE 57 (no cable detection, input fixed at 500 mA) needs the MUIC attach interrupt/registers plus a step ramp. The vendor driver sources (hadk, drivers/battery_v2 and drivers/mfd/s2mu004 / muic) are the next reference for the register map and the limits table.

## 181. Lineage crash while taking the flash baseline (2026-11-29)
Jimmy: "phone crashed". Lineage rebooted (uptime 0 min, reset_reason KPON, bootreason "reboot"). Recovered the pstore record (/sys/fs/pstore/dmesg-ramoops-0.enc.z = "====<time>-C" header + zlib stream at offset 24; decoded to mainline/lineage-dump/crash/ramoops-dmesg.txt, 207 lines, "Panic#2 Part1"): the panic notifier's fimc-is camera dump ("fimc_is_resource_dump", SFR dumps of the ISP blocks, camera library log with GH_FLASH_TORCH_OFF and AF events from the camera app) printed in the context of a `grep` process, pid 18982, at kernel uptime 3996 s. That `grep` is mine: the baseline command ran `grep ... /sys/kernel/debug/pinctrl/*/pinconf-pins` with the rear camera open; its output stopped right after the match for pin 128 (gpd3-2) and the phone went down while grep kept reading the remaining pins. The panic message itself is in a part that was not preserved, so the exact fault is not known, but the trigger is clear enough: do NOT read pinctrl `pinconf-pins` (a full read over all pins) while the camera is open; the earlier pinconf dump (EVIDENCE 152) was taken with the camera closed. The same rule as for the PMU regmap: vendor debugfs files that touch registers of every pin/power domain can bring this kernel down.
No eMMC state was at risk (read-only commands); Lineage came back by itself.

## 182. Lineage reference: camera flash LED (2026-11-29, Jimmy: torch on, rear camera open)
Captured with safe reads only (flash sysfs, dmesg, logcat, regulator sysfs; no pin/regmap debugfs after EVIDENCE 181): mainline/lineage-dump/flash/flash-torch-on.txt.
- The flash is a KTD2692 LED driver on ONE control line, DT `leds_ktd2692 { flash_control = <&gpd3 2 1>; flash_current = <1200>; movie_current = <175>; torch_current = <75>; torch_table = <1 2 2 3 3 4 4 4 5 5>; }` (Imax 1.36 A, vendor DT in hadk), pad gpd3-2 (flash pin states "default/host/is" in the vendor pinctrl; on Lineage the pad config is PUD 0x1, DRV 0x0 read at idle). Driver: vendor drivers/leds/leds-ktd2692.c (user space path) and fimc-is flash/fimc-is-flash-ktd2692.c (camera path), which bit-bang the KTD2692 "ExpressWire" protocol (start-of-data, low/high bit times T_L_LB/T_H_LB/T_L_HB/T_H_HB, EOD times, register address in the top bits of each byte: ADDR_MOVIE_FLASHMODE_CONTROL, LVP_SETTING, FLASH_TIMEOUT_SETTING, MOVIE_CURRENT_SETTING); the constants are in that source.
- What happens on "torch on" from the camera app: logcat `ExynosCameraActivityFlash setFlashReq flashReq=5` -> kernel `fimc_is_sensor_peri_pre_flash_fire: pre-flash mode(3), pow(255), time(0)` -> `ktd2692_led_mode_ctrl: KTD2692-TORCH ON E(3)` ... `X(3)` (3 ms later). So the torch is "movie" mode at the torch step current; the CameraService reports the legacy HAL torch as NOT_AVAILABLE while the camera device is open.
- sysfs /sys/class/camera/flash/rear_flash and rear_torch_flash (write-only control nodes in practice) read 0. The camera power rails during the capture are the same as in EVIDENCE 152 (VDDIO_1.8V_CAM enabled, nothing else moves).
- Mainline route for later: a gpio-bit-banged leds driver for the KTD2692 exists upstream (`leds-ktd2692.c`, "kinetic,ktd2692", ExpressWire on a flash-gpios line, flash-max-microamp/led-max-microamp DT properties); the A5's single line gpd3-2 fits it. Not needed until the camera shows an image.

## 183. Nura restored; the sensor register diff Lineage vs Nura (2026-11-29)
Restore (Jimmy: "restore Nura now, skip display"): from the Lineage recovery the saved TWRP image was written back to RECOVERY (hash verified), TWRP 3.7.0 booted, then reflash-mainline.sh: BOOT = m21d (verified), SYSTEM = rootfs r17 (verified by whole-image read-back, 4aa45f2e...). The first SYSTEM attempt died after two of three pieces (the phone vanished from USB mid-write, it rebooted into the m21d kernel by itself); Jimmy re-entered TWRP and the write was redone from the start. USERDATA was wiped by the Lineage first boot (approved). ext4-grow to 1241088 blocks (4.5G). SSH host key changed with the new rootfs (ssh-keygen -R). The r17 image has no v4l-utils, no Megapixels config and no wallpaper/Wi-Fi settings (the config is in the repo, device package 3-r18).
Diff, direct register space 0x0000-0x0FFF, 0x3000-0x3FFF, 0xF000-0xF7FF read with i2ctransfer while streaming (mainline/lineage-dump/sensor-{rear,front}-lineage-full.txt vs sensor-rear-nura-fullres.txt / sensor-front-nura-default.txt; diffs in sensor-{rear,front}-diff-lineage-vs-nura.txt):
- Rear: Lineage ran the 4624x3466/4624x2602 PDAF modes, so on Nura I replayed the vendor setB 4624x3466 table live. Result: only 28 of 10,240 bytes differ: frame counter (0x0004), 0x0046 (varies), exposure/gain (0x0202: AE 0x0887, gain 0x21 vs 0x0200/0x20), frame length 0x0340 (0x0e37 vs 0x0e3b), the Y window 0x0346/0x034a/0x034e (Lineage used the 4624x2602 crop), and a few firmware status words at 0xF002-0xF011/0xF188/0xF272 (mode/runtime dependent, f00e-f011 read 0 on Nura).
- Front: 906 bytes differ, 851 of them a junk-read pattern in unmapped space (0x0020...0x01ff, "91 c2" against "b1 c2": one bit of bus residue); the rest are mode (Lineage full-res vs our binned 2312x1732: 0x0900, 0x034c-0x0351, 0x0382/0x0386, 0x317a, the f1xx values), AE exposure/gain and the frame counter, plus 0xF40E-0xF413 (Lineage 0,0,0,0,0,0 versus Nura 00 01 00 01 00 01).
So the sensor's direct registers are the same: the black frames are NOT caused by a missing or wrong direct register. What was not captured on Lineage (my miss) is the indirect/firmware memory behind 0x6028/0x602A/0x6F12 (read path 0x602C/0x602E).
Rails: Lineage runs PMIC LDO10 (0.8 V, ctrl register 0x35 = 0xd0 when on) with the camera open and Nura has it off (0x10). Enabled live over the PMIC bus (i2ctransfer -f -y 1 w2@0x66 0x35 0xd0; state "enabled"): the front camera stays 100 % black, also with the test pattern. Not the cause either.
Remaining candidates: the sensor firmware memory, the receiver side (CSIS not readable on Lineage: no /dev/mem), or analogue conditions on the board that neither dump shows. Dump of the sensor's indirect memory on Nura exists as an option only; Lineage has to be reinstalled to compare it, which is not worth it unless nothing else is left.

## 184. Camera parked (2026-11-29, Jimmy: "park camera at current state, EVIDENCE 183 is the final word for tonight")
Last tests on Nura before parking, all negative: (1) battery current (fuel gauge current_now, 20 samples) idle versus rear/front streaming on USB power: +-10 mA noise, no usable signal (it would need battery power with the phone on Wi-Fi). (2) MCLK pad switched to input mid-stream (GPE0 CON at 0x139b01a0: 0x202 streaming, 0x200 idle): the sensor stops answering I2C at once and answers again when the pad returns, so the MCLK reaches the sensor and is used. (3) Re-running the firmware start (0xFCFC = 0x4000, 0x6010 = 1, also 0 then 1) with a stream stop/start: front still 100 % black. State: both cameras probe, stream at 30.00 fps through the CSIS driver with exact geometry and V4L2 controls, Megapixels lists both; frames are black pedestal; direct sensor registers equal Lineage's. Open ideas for a later session: the sensor's indirect/firmware memory compared with Lineage, battery-powered current measurement, the receiver side.
Phone state: m21d + r17 (grown, v4l-utils and the Megapixels config installed by hand).

## 185. GPU/CPU tuning toward the Lineage numbers: plan and test images m22a/m22b (2026-11-29, NOT flashed)
Jimmy: camera parked, tonight GPU/CPU max tuning, BOOT-only, stop criteria battery temperature >= 60 C or any GPU fault/reset, runs under 60 s.
Findings that change the plan (from the Lineage ECT tables, EVIDENCE 176):
- This chip's ASV group is 5/6 and the CPU table version is 1-3: S-Boot runs the CPUs at 1014 MHz / 793.75 mV, which is exactly the group-5/6 value of tables 1-3 (table 0 would give 806 mV), and the GPU voltages Lineage reads from sysfs (612.5 mV at 343 MHz ... 918.75 mV at 962 MHz) are the G3D group-5/6 column. Vendor CPU voltages for this chip: 1872 MHz 1075 mV, 1794 1050, 1690 1006, 1586 969, 1482 937.5, 1352 894, 1242 856, 1144 831, 1014 794, 962 775 ... So the DT's 1.1 V at 1482 and the "1.2 V at 1872" guess were far above the vendor's figures, and our old 900 mV at 1352 MHz was a few mV BELOW the vendor value for this chip (stable only because the clusters were usually elsewhere or the silicon is good).
- CPU PLL M/P/S for 1586/1690/1794/1872 MHz are in the ECT (P=3, M=183/195/207/216, S=0): patch 0054. G3D PLL (type 14180, same M/P/S fields): 962 = 148/4/0, 845 = 130/4/0, 756 = 378/13/0, 676 = 104/4/0, 548 = 548/13/1, 449 = 449/13/1, 343 = 343/13/1, 1033.5 = 159/4/0: patch 0053 (rate table + the G3D mux passes rate changes to the PLL path).
- Panfrost already runs through devfreq (11400000.gpu): with several OPPs the frequency/voltage sequencing is done by the OPP core, but a PLL relock while the GPU is busy is NOT safe (the vendor switches the mux to the 399.75 MHz switch clock first), so the test harness pins min_freq/max_freq from user space while the GPU is idle.
Images (BOOT only, kept next to m19f/m20b/m21d as fallbacks): m22a = patch 0053 + GPU OPPs 343/449/548/676/756/845/962 MHz at 750/775/825/850/890/925/1000 mV (vendor + 75 mV or more); sha256 2b0443591dc55af9047ad34f52c2624a79ee1a38a88bc5c220458d0238bf6ee9. m22b = m22a + patch 0054 + CPU OPPs 1586/1690/1794/1872 at 1050/1075/1125/1150 mV as turbo-mode (cpufreq ignores them until /sys/devices/system/cpu/cpufreq/boost = 1, so the default cap stays 1482 MHz), 1482 lowered to 1000 mV, 1352 to 950, 1241.5 to 925, 1144 to 900, vdd_cpu window now 700..1200 mV; sha256 178878164f04136fe3497e681e210dd00fce1624cbeb41988f5ddde90a441528 (m22b contains everything of m22a; flash m22b only). Tools: mainline/tools/tune.sh + tune-gpu-phone.sh (devfreq pin per OPP, glmark2-es2-drm subset, temperature and error checks, back to 343 MHz) + tune-cpu-phone.sh (boost on, performance governor with min = max, 8 sha256 burners, temperature/error checks, restores ondemand/1482/boost off). The GPU benchmark needs glmark2 on the phone (an apk install, waiting for Jimmy's OK); the CPU test needs nothing.

## 186. m22b on the phone: CPU to 1872 MHz stable, GPU already ran at 962 MHz under devfreq; m22c built (2026-11-29)
m22b flashed (BOOT only, verified) and booted: GPU OPPs registered except 756 MHz ("OPP minuV 890000 ... not supported by regulator": BUCK3 steps are 6.25 mV, 890 mV is not a step; fixed to 893.75 mV in m22c), CPU boost off by default (cap 1482 MHz, turbo steps hidden), vdd_cpu 1000 mV at 1482 MHz idle.
CPU (mainline/tools/tune.sh cpu: boost on, performance governor, 8 sha256 burners for 40 s per step, battery temperature from the fuel gauge, kernel error grep; restores ondemand/1482/boost off):
| freq (MHz) | rail (mV) | temp start/end (C) | sha256 count (8 procs, 40 s) | errors |
| 1586 | 1050 | 30.4 / 31.0 | 25,186,182 | 0 |
| 1690 | 1075 | 31.1 / 31.9 | 26,800,079 | 0 |
| 1794 | 1125 | 31.9 / 32.8 | 28,217,092 | 0 |
| 1872 | 1150 | 32.8 / 33.8 | 29,467,791 | 0 |
| 1482 | 1000 (was 1100) | 34.0 / 34.2 | 23,413,610 | 0 |
| 1352 | 950 (was 900) | 34.2 / 34.2 | 21,377,675 | 0 |
| 1241.5 | 925 (was 900) | 34.2 / 34.1 | 19,676,033 | 0 |
| 1144 | 900 | 34.1 / 34.0 | 18,055,432 | 0 |
Both clusters read the requested frequency (scaling_cur_freq) in every step. 1872 vs 1482 MHz: +25.9 % throughput for +1.0 C in 40 s (the battery sensor lags the SoC, so this is not a thermal proof). Stop criteria (60 C / errors) never hit.
GPU: the first glmark2 runs (343/676 "pinned" steps) did NOT pin anything: min_freq/max_freq are dead with CONFIG_PM=n (dev_pm_qos stubs: writes to max_freq return EINVAL, min_freq EAGAIN). But devfreq simple_ondemand ran freely during the 2 x 43 s of glmark2 load: trans_stat shows 128 transitions 343 <-> 962 MHz (only the two ends), 86.6 s spent at 962 MHz, with PLL relocks under load, 0 faults/timeouts/resets in dmesg and the battery temperature unchanged (30.6 C). glmark2 score 157 (at whatever the governor chose, so it is not the 343 MHz baseline). So the G3D PLL rate table, mux propagation and OPP voltages (1000 mV at 962 MHz) work; the vendor's mux-switch dance was not needed in this test.
m22c = m22b + CONFIG_DEVFREQ_GOV_USERSPACE/PERFORMANCE/POWERSAVE (so tune-gpu-phone.sh can pin an OPP with governor userspace + userspace/set_freq) + 756 MHz OPP at 893.75 mV: out/a5y17lte-mainline-m22c-boot.img, sha256 1f3192763b7a19e1cb1e9121a9eab58b54b4aa70eeb8733d71fc29cc9b6d74ed (copy in ~/a5-reflash), not flashed. Fallbacks m19f/m20b/m21d unchanged; m22b is the current BOOT.

## 187. m22c: pinned GPU steps did not change the real clock; m22d fixes the divider (2026-11-29)
m22c flashed (BOOT only, verified), all 7 GPU OPPs registered (756 MHz now accepted), governors userspace/powersave/performance/simple_ondemand present. Pinned run (tune-gpu-phone.sh: governor userspace + userspace/set_freq): devfreq cur_freq followed the request (343/676/756 MHz) but `fout_g3d_pll` in clk_summary stayed at 343000000 in every step, and glmark2 scored 154 / 157 / 157 (no scaling), 0 faults, battery 31.5 -> 31.6 C. So the earlier "962 MHz" observation in EVIDENCE 186 was devfreq's bookkeeping only: the real GPU clock never changed (correction of that entry). Cause: dout_g3d_bus (DIV) had no CLK_SET_RATE_PARENT, so clk_set_rate on the Mali clock stopped at the divider, which kept ratio 1 and silently "succeeded" at the 343 MHz parent rate.
Vendor dividers (ECT dvfs_table, dvfs_g3d): DIV_CLK_G3D_BUS = 0 (ratio 1) and DIV_CLK_G3D_APB = 3 (ratio 4) at EVERY frequency from 343 to 1200 MHz; only the PLL changes (APB = 240 MHz at 962 MHz in the vendor too).
Patch 0055: dout_g3d_bus gets CLK_SET_RATE_PARENT. m22d = m22c + 0055: out/a5y17lte-mainline-m22d-boot.img, sha256 750768dc681a59b85eb3fe65c68f6c446f35f7b2c50ce6587c391a3f218a0afe (copy in ~/a5-reflash), not flashed. tune-gpu-phone.sh now stops when the PLL rate does not equal the requested one. First real clock changes happen with the GPU idle (pinned, between benchmark runs); the default simple_ondemand would relock the PLL under load (untested: the vendor first switches the mux to the 399.75 MHz switch clock), so keep the governor pinned for tests.

## 188. m22d on the phone: the GPU clock really scales, 343 -> 962 MHz = 2.5x glmark2 (2026-11-29)
m22d flashed (BOOT only, verified) and booted; `fout_g3d_pll` follows the pinned request in every step. glmark2-es2-drm --off-screen (build/texture/shading/bump/effect2d/function/loop, 5 s each), governor userspace + set_freq, battery temperature in C (fuel gauge), panfrost errors from dmesg:
| GPU MHz | rail (mV) | score | vs 343 | temp start/end |
| 343 | 750 | 156 | 1.00 | 31.0 / 30.9 |
| 449 | 775 | 200 | 1.28 | 30.9 / 31.1 |
| 548 | 825 | 239 | 1.53 | 31.1 / 31.2 |
| 676 | 850 | 289 | 1.85 | 31.2 / 31.3 |
| 756 | 893.75 | 318 | 2.04 | 31.3 / 31.4 |
| 845 | 925 | 349 | 2.24 | 31.4 / 31.6 |
| 962 | 1000 | 387 | 2.48 | 31.6 / 31.7 |
0 faults/timeouts/resets everywhere. Default devfreq (simple_ondemand, the PLL relocks while the GPU is busy, which the vendor avoids with its switch-clock mux): 5 x 8 s glmark2 run = score 397, 111 transitions across all OPPs (343 <-> 962 mostly), 0 errors, 31.8 -> 32.0 C. So dynamic scaling is safe in this test.
Worst case together (CPU 1872 MHz with 8 burner processes AND GPU pinned at 962 MHz, 40 s): GPU score 368, CPU 28,904,747 hashes (-2 % vs alone), battery temperature 32.0 -> 32.9 C (33.5 C a few seconds later), no GPU or kernel errors. dmesg shows the touchscreen driver's "Zinitix-TS 3-0020: Failed to read in touchpoint struct" during the load (bit-banged I2C under heavy CPU load; seen before on idle too, EVIDENCE earlier today at 68 s uptime), not a regression to chase tonight.
Against the Lineage reference (EVIDENCE 176-178): GPU max clock and voltage points now match (962 MHz); CPU 1872 MHz reached; MIF is still at S-Boot's rate (the real CMU_MIF driver is still missing, Lineage pairs 962 MHz with mif 1539 MHz: nothing in these runs showed a bandwidth problem, but the benchmark is not memory heavy). No thermal driver yet: all limits above are the battery sensor and short runs.
Defaults today (m22d): GPU devfreq simple_ondemand over 343-962 MHz (active), CPU ondemand capped at 1482 MHz (turbo OPPs 1586-1872 need /sys/devices/system/cpu/cpufreq/boost = 1).

## 189. m22e built: CPU default cap 1690 MHz (2026-11-29, Jimmy: "push it, then 1690 MHz default")
Pushed origin/main up to ee9263b. m22e = m22d with the 1586 and 1690 MHz OPPs (1050 / 1075 mV) as normal steps (turbo-mode only on 1794 and 1872 MHz, still needing /sys/devices/system/cpu/cpufreq/boost = 1): ondemand now scales to 1690 MHz by default, 11 + 2 = 13 steps, GPU devfreq unchanged (343-962 MHz). DT change only (mainline/dts/exynos7880.dtsi), no new kernel patch. out/a5y17lte-mainline-m22e-boot.img, sha256 dc6414c0a9fe7bc78027c82dcde269a25ef24517c27d7e3a904cc0186c630aa1 (copy in ~/a5-reflash), not flashed. Evidence for the choice: 1690 MHz stable for 40 s on 8 cores, +14.5 % hash throughput over 1482 MHz, +1 C (EVIDENCE 186); there is still no thermal driver, so no sustained-load guarantee. Fallbacks: m19f, m20b, m21d, m22d (current BOOT).

## 190. m22e on the phone: default 1690 MHz works with default governors (2026-11-29)
m22e flashed (BOOT only, verified) and booted. Defaults: cpu governor ondemand, scaling_max_freq 1690000 on both clusters (13 steps 448.5-1690 MHz), boost off (1794/1872 hidden), GPU devfreq simple_ondemand 343-962 MHz. Sanity run (mainline/tools/tune-sanity-phone.sh, default governors): 8 sha256 burner processes for 30 s plus glmark2 (3 x 8 s) at the same time: both clusters reached 1690 MHz under load, glmark2 score 372 (GPU devfreq made 111 transitions up to 962 MHz, 36 s of the run at 962), battery temperature 30.6 -> 31.0 -> 31.2 C, no GPU/CPU/regulator errors in dmesg. State now: m22e is the BOOT on the phone (r17 SYSTEM); fallbacks m19f (daily), m20b, m21d, m22d. Still open for the Lineage parity roadmap (EVIDENCE 179): real CMU_MIF clock driver (mif 1539 MHz), TMU thermal driver (then the 1794/1872 MHz steps can become defaults), MFC video decoder.

## 191. Thermal safety net: the SoC temperature from the TMU, a software governor in the device package (2026-11-29, Jimmy: "do the thermal safety net")
TMU facts (read-only /dev/mem of 0x10130000, vendor driver in hadk drivers/thermal/samsung, sensor type TEM1455X, "exynos7880-tmu"): the block is already running (CONTROL 0x20 = 0x8903, STATUS 0x28 = 0x11b0), TRIMINFO (0x00) = 0x0004013d -> trim25 = 317 (bits 8:0), ptat bits 20:18 = 1 (no 12.5 % correction), CURRENT_TEMP (0x40, 9 bit) = 0x152 at idle; one-point conversion as in the vendor code: temp = code - trim25 + 25 C. The 16 half-words at 0x70-0x8c read the same value (history of the one sensor, no separate CPU/GPU probes seen); the RISE/FALL threshold registers hold S-Boot leftovers. Measured: idle 46 C, 8 sha256 burners at 1690 MHz for 36 s: 368 -> 76 C (the battery sensor moved +0.6 C), 8 s after the load 52 C.
Consequence: the "battery temperature" stop criterion used in EVIDENCE 185-190 was far too lax. A 75 s CPU (8 burners at 1690 MHz) + GPU (glmark2, devfreq free) load reached 76 C after 10 s and 86 C after 30 s while the battery showed 31.6 C. So the earlier 1872 MHz + GPU 962 MHz combined test most likely ran above 85 C (not measured then); the vendor's own table throttles from 76 C.
mainline/pmos/device-samsung-a5y17lte/a5y17lte-thermal (python, root, /dev/mem read-only, one reading per second): applies the vendor's ECT ap_thermal steps (CPU: <= 75 C 1872 MHz, <= 85 1794, <= 90 1586, <= 100 1242, <= 105 757, above 449; GPU: <= 75 C 962 MHz, <= 90 845, <= 95 756, <= 100 548, above 343), the CPU cap being the lower of that and CPU_BASE_KHZ (1690000), hysteresis 4 C below a step's lower bound; above 75 C the GPU devfreq governor is switched to userspace at the cap and back to simple_ondemand when cool; >= 112 C everything at the minimum, >= 115 C `poweroff -f`. Logs to syslog and /run/a5y17lte-thermal/state. Config /etc/a5y17lte/thermal.conf, OpenRC service a5y17lte-thermal (default runlevel via the post-install), device package 3-r19 (build-pmos.sh runlevel check updated). The user-space cap uses scaling_max_freq, so tune-cpu-phone.sh runs and the daemon fight each other: stop the service (rc-service a5y17lte-thermal stop) for such tests.
Tests (daemon run from /tmp, NOT installed): (1) simulated temperatures through FAKE_TEMP_FILE 40/80/88/93/103/108/111/97/94/90/87/80/72/40 C: caps follow the table, e.g. 88 C -> CPU 1586, 93 C -> CPU 1242 + GPU 756, 103 C -> CPU 757 + GPU 343, 108 C -> CPU 449, cooling with the hysteresis (held 1242 MHz at 90 and 87 C, released at 80 C), GPU back to simple_ondemand at 40 C. (2) Real TMU with the 75 s load: GPU cap 845 MHz at 76 C, CPU cap 1586 at 86 C, CPU back to 1690 at 81 C, GPU back to ondemand at 71 C; no errors. Slip: my test script waited on the daemon's own PID and hung; the daemon and burners were killed by hand and the defaults restored (CPU max 1690000, GPU simple_ondemand).
Not yet: installed on the phone (a SYSTEM write: /usr/bin, /etc/init.d, rc-update; waiting for Jimmy's OK) or in a rootfs; a kernel TMU driver (the TEM1455X is not the mainline exynos7 TMU; a driver port would need the register map above, the TRIMINFO calibration, DT thermal zones and cpufreq/devfreq cooling) is the proper long-term answer.

## 192. Thermal service installed on the running phone (2026-11-29, Jimmy: "yes install the thermal service ... SYSTEM write OK")
Installed live (m22e + r17): /usr/bin/a5y17lte-thermal, /etc/a5y17lte/thermal.conf (CPU_BASE_KHZ=1690000), /etc/init.d/a5y17lte-thermal, `rc-update add a5y17lte-thermal default`, started. rc-status: `a5y17lte-thermal [ started ]` (supervise-daemon), /run/a5y17lte-thermal/state updates every second (idle: temp=45 cpu_cap_khz=1690000 gpu_cap_hz=962000000). Real-load check with the service running (8 sha256 burners + glmark2, 45 s): SoC 71 C at 5 s, GPU switched to userspace at 845 MHz at 76 C, SoC peaked at 85 C (30 s), CPU cap never dropped (the CPU step starts above 85 C), after the load the SoC fell to 51 C within 12 s and the GPU went back to simple_ondemand/962 MHz; glmark2 score 344 (vs 387 for 962 MHz pinned without a thermal limit). No syslog file on the image (the state file and `rc-service ... status` are the interface). The change survives reboots (runlevel entry) but is not in a rootfs image until the next build-pmos.sh (device package 3-r19 has it).
Tuning scripts: tune-cpu-phone.sh and tune-gpu-phone.sh now stop the service for the run and restart it at exit (trap), and use the SoC temperature from the TMU (mainline/tools/soc-temp.py, pushed by tune.sh) with a stop at 85 C instead of the battery sensor; the CPU script restores max 1690000 (was 1482000). Without that the daemon would overwrite scaling_max_freq / the GPU governor and "my manual cap does not take effect" would be a mystery.

## 193. MIF clock work: S-Boot already leaves the memory system at the vendor's top level (2026-11-29, Jimmy: "do the MIF clock work")
Read-only /dev/mem on the running phone (m22e), vendor register map from hadk (pwrcal S5E7880: CMU_MIF0 0x10450000, CMU_MIF1 0x10550000, CMU_CCORE 0x10680000, PLL_CON0 at +0x100, DREX0 0x10400000, DREX1 0x10500000):
- MIF0_PLL_CON0 = MIF1_PLL_CON0 = 0xa1280500: enabled, locked, M=296 P=5 S=0 -> 26 MHz x 296 / 5 = 1539.2 MHz. In the ECT tables (dvfs_mif level 1539000 kHz, MIF_PLL row "3078400000" = DDR data rate = 2 x PLL, P5 M296 S0) that is the highest NORMAL vendor level (1716/1794 MHz levels are disabled in the ECT). BUS_PLL 1599 MHz (M246 P4), MEDIA_PLL 1332.5 MHz (M205 P4), both locked.
- CCORE bus settings equal the vendor table row of the 1539 level exactly: DIV_CLK_CCORE_BUSD = 1, APB = 2, CCI = 2, BUSP = 1, HSI2C = 9, MUX_CLK_CCORE_BUSD = 0, MUX_CLK_CCORE_CCI = 2 (table "3078400 ... 2 2 0 2 3 3 1 2 2 1 9").
So the DRAM and the CCORE buses already run at the level Lineage uses for GPU 962 MHz (EVIDENCE 176: asv_table pairs 962 MHz with mif 1539000); that is why the 962 MHz GPU runs (EVIDENCE 188) showed no memory problem. Correction of the roadmap (EVIDENCE 179): a CMU_MIF driver is NOT needed for the GPU/CPU parity numbers. What it would give is DVFS DOWN (vendor idle: mif 450 MHz, 1352 MHz at light load; the INT devfreq 134-534 MHz), i.e. battery life, and that needs the DREX timing sets (ECT mif_timing_parameter) written with the PLL/divider change, DLL/PHY retraining and a safe sequence: a risky project (a wrong step hangs DRAM, no console), only worth it when power consumption is the goal. The Linux tree has no CMU_MIF node at all (the "gout_mif_cmu_*_switch" clocks are fixed clocks in the DT, 799.5 / 399.75 MHz measured); INT (MFC/MSCL/FSYS/PERI bus clocks, vendor 534/400/... MHz) was not checked.
Not done: anything on the phone (reads only). Open on the parity list: TMU kernel driver, MFC, MIF/INT DVFS for power, camera.

## 194. MFC decoder research (2026-11-29, Jimmy: "push it, then MFC decoder research"; pushed origin/main to 6fc24c2 first)
Full write-up in mainline/mfc-research.md (hardware table, mainline status, compatibility analysis, stage plan, open questions); no code written, nothing flashed.
Key results: (1) mainline already has a stateful V4L2 `s5p-mfc` driver with an `samsung,mfc-v10` variant (binding comment "Exynos7880", firmware `s5p-mfc-v10.fw`) that decodes H.264, HEVC, VP8 and VP9 and uses CMA without an IOMMU; (2) the vendor v10 register map equals mainline's v8+/v10 table for 184 registers including the entire command interface, but 32 offsets in the decoder result/metadata block (+0x100: decoded frame size/crop/profile, chroma format, H.264/MPEG-4 info, picture tag, aspect ratio, metadata pairs, frame-pack) and 4 encoder source addresses differ, and 39 vendor-only decoder registers exist (per-plane min DPB sizes, 10-bit plane regs, dynamic DPB flags, CRC, video signal type): the firmware version 0x160106 (2016) may or may not match mainline's v10 firmware ABI, only a test shows; (3) on Nura the hardware is already prepared by S-Boot: MFCMSCL power domain on (PMU 0x106b4064 = 0x3000f), MFC aclk path enabled (CCORE MUX 0x202000/DIV 2/gate 1, CMU_MFCMSCL MFC_USER 0x201000 selected, EN_MFC 0x7), only the MFC SysMMU (0x12c90000) is blocked (CTRL 3, STATUS 1: needs the same bypass as the camera's ISP SysMMU); no CMU_MFCMSCL clock driver is needed (fixed-clock stand-in as for the camera MCLK); (4) memory: 1080p VP9 needs far more than today's 64 MB CMA (plan: 256 MB); (5) userspace is the second half of the problem: a GStreamer/ffmpeg player can use V4L2 stateful decoders (Epiphany/WebKitGTK, mpv v4l2m2m-copy); Firefox ESR support is unverified. Stage plan: kernel config + CMA, DT node + fixed clock + SysMMU bypass, firmware file, bring-up (version read, header parse), decode tests with IRQ-count/CPU-load proof, then player integration. Needs from Jimmy before building: OK to copy `mfc_fw.bin` to /lib/firmware on the phone (a SYSTEM write of a Samsung blob that stays out of git) and the usual "flash" for each test image.

## 195. MFC bring-up step 1: firmware on the phone, m23a built (2026-11-29, Jimmy: "push it, then yes copy the firmware and start the MFC bring-up")
Pushed origin/main to 40b46e0. On the running phone (SYSTEM write approved by Jimmy): /lib/firmware/s5p-mfc-v10.fw = the Lineage mfc_fw.bin (778,268 B, sha256 8eb7c1525f1b631315f16e9e554c003f995bb64e5c86f9028a1ef2b45b6a9e7c, verified on the phone; a Samsung blob, not in git; below the driver's MAX_FW_SIZE_V10 of 1 MiB).
m23a (BOOT only, not flashed): `DECON=1 MILESTONE=m23a ./build-mainline.sh`, out/a5y17lte-mainline-m23a-boot.img, 17,119,248 B, sha256 f19fa895da427280b095b60b413e512f73d6eb5b5530359f2ae03dd2cad19dc4 (copy in ~/a5-reflash). Changes over m22e: CONFIG_V4L_MEM2MEM_DRIVERS=y + CONFIG_VIDEO_SAMSUNG_S5P_MFC=y (built in: no module dependencies, and the probe does not touch the hardware, only the first open does), CONFIG_CMA_SIZE_MBYTES 64 -> 256, DT node `mfc: codec@12c30000` (compatible "samsung,mfc-v10", SPI 354, clock stand-in `clk_mfc` fixed 400 MHz named "mfc"; the v10 variant declares no clocks of its own, so the driver does not use it). Facts from the driver source: the v10 variant has one port (MFC_NUM_PORTS_V10 = 1), firmware name s5p-mfc-v10.fw, CPB 3 MiB, loaded and booted (SYS_INIT) at the FIRST OPEN of a video node, not at probe.
Bring-up script mainline/tools/mfc-bringup-phone.sh (run as root after boot): SysMMU bypass (0x12c90000 CTRL = 0, as for the camera), find the s5p-mfc nodes, set the driver debug level, open the decoder once (`v4l2-ctl --info`, formats) and print the dmesg of the firmware boot. Expected outcomes: probe messages and a decoder node with the VP9/H.264/HEVC OUTPUT formats; at the first open either "MFC F/W version" + a clean SYS_INIT, or a timeout/error naming what is wrong (register table, SysMMU, CMA/firmware placement). A failure at open cannot hang the boot (hardware is not touched earlier); a bus hang from a wrong register access would need the usual force restart.

## 196. MFC bring-up step 1 PASSED: the firmware boots on mainline (2026-11-29, m23a on the phone)
m23a flashed (BOOT only, verified) and booted. `mfc-bringup-phone.sh` on the phone: SysMMU 0x12c90000 CTRL 3 -> 0 (STATUS 1 before); nodes /dev/video2 `s5p-mfc-dec` (Video Memory-to-Memory Multiplanar) and /dev/video3 `s5p-mfc-enc`; decoder OUTPUT formats H264, M264 (MVC), H263, MPG1, MPG2, MPG4, XVID, VC1G, VC1L, VP80, HEVC and **VP90 (VP9)**; CAPTURE formats NM12 and NM21 (two-plane 4:2:0, non-contiguous planes). The first open (debug level 5) ran the whole init: `s5p_mfc_reset`, `init_memctrl: Base Address 0x5d100000` (firmware buffer in CMA), firmware transfer interrupt (reason 12, err 0), device context buffer 30 KiB, SYS_INIT command 1 answered (reason 1, err 0) and `MFC F/W version : 19yy, 02mm, 08dd` (the driver prints the build date hex fields: firmware of 2019-02-08, the vendor dmesg's "version = 160106" is the hardware version register); no timeouts, no hang, clean release. Harmless messages: "Can not get compose information" (g_selection before a stream is set), "Power off failed" (CONFIG_PM=n: pm_runtime stubs).
So with the stock mainline v10 variant the firmware ABI matches at the init level and the DMA path works with the SysMMU bypassed; what is still unknown is the decode itself (header parse, DPB sizes, the 32 differing result registers of EVIDENCE 194). Next: decode tests. Test streams made on the PC (testsrc2, not in git): ~/a5-reflash/mfc-test/h264-720p.mp4 (6 s, High profile), vp9-1080p.webm (6 s, 4 Mbit/s), vp9-360p.webm (4 s). Needs ffmpeg on the phone (apk add, waiting for Jimmy's OK; ffmpeg's h264_v4l2m2m / vp9_v4l2m2m decoders drive the stateful V4L2 node).

## 197. MFC decode: H.264 and HEVC bit-exact on m23a; VP8/MPEG-4/VP9 fail because buffers can sit below the firmware base; m23b (2026-11-29)
ffmpeg 9.1 installed on the phone (Jimmy's OK; its *_v4l2m2m wrappers drive /dev/video2). Decode comparison with per-frame md5 against the software decoder (ffmpeg framemd5, yuv420p, MFC output NM21, test streams from testsrc2 made on the PC, kept in ~/a5-reflash/mfc-test, not in git):
- H.264 High 1280x720, 150 frames: 150 hw frames, 0 md5 differences vs libavcodec, 163 MFC interrupts (the hardware did it), 14.7x real time; HEVC 1280x720, 75 frames: 74 hw frames (the last one reported "capture: driver decode error", probably the flush), 0 differences, 87 interrupts.
- VP8, MPEG-4, VP9 (360p and 1080p, several libvpx settings): `Interrupt Error: 00000037` (decimal 55, in no vendor table) answering the DEC_SEQ_HEADER command (command 3), then `reqbufs_capture ... State seems invalid` and no frames. Same error for all three codecs, so not VP9 specific. With driver debug 5 the pattern is clean: the working streams had their bitstream (CPB) buffer at 0x5d900000, the failing ones at 0x5c8c0000, while the firmware base (RISC base, the start of the 8 MiB common block allocated at probe) is 0x5d100000: the MFC addresses buffers relative to that base and cannot reach below it.
- Cause in the driver: for a single-port variant without an IOMMU (`s5p_mfc_configure_common_memory`) the firmware+context block is taken from the default CMA at probe, the vb2 buffers come from the same CMA later and can fill holes below it (our default CMA is the 64 MiB DT region at 0x5c000000, CONFIG_CMA_SIZE_MBYTES = 256 is overridden by the DT node, iomem shows 5c000000-5fffffff). Mainline assumes everything lands above the block.
Fix: kernel patch 0056 (`media: s5p-mfc: use a memory-region pool for single-port variants without an IOMMU`): with a `memory-region` property and no IOMMU the driver calls of_reserved_mem_device_init() before the common block allocation, so the block is the first (lowest) allocation of a dedicated pool and every buffer of the device comes from the same pool; released in unconfigure/error paths. DT: `mfc_pool: mfc@53000000` shared-dma-pool, reusable, 144 MiB (0x53000000-0x5c000000, between the TIMA region and the default CMA) and `memory-region = <&mfc_pool>` in the mfc node. m23b = m23a + 0056 + that DT: out/a5y17lte-mainline-m23b-boot.img, 17,119,248 B, sha256 e60af2294e04a87cac53a5d8eab41022662560a4a394f7f5f5543e50d29856c0 (copy in ~/a5-reflash), NOT flashed. Regression tools: mainline/tools/mfc-test.sh (PC, pushes the streams) + mfc-decode-test-phone.sh (SysMMU bypass, every stream hw vs sw, md5 differences, interrupts, timing, error grep). The 144 MiB pool is a first guess for 1080p (16 OUTPUT buffers x 3 MiB + 20 CAPTURE x 3.1 MiB + context): to be checked with the 1080p VP9 file, the upper RAM bank is the fallback if the MFC can reach it.

## 198. m23b on the phone: the pool fixes the base-address error; VP8/VP9 intra frames decode bit-exact, inter frames still fail with error 0x22 (2026-11-29)
m23b flashed (BOOT only, verified) and booted: `Reserved memory: created CMA memory pool at 0x53000000, size 144 MiB` (node mfc@53000000), the MFC probes, buffers now come from 0x53xxxxxx-0x54xxxxxx all above the firmware base. mfc-test.sh results (hw = <codec>_v4l2m2m, md5 of every frame against libavcodec/libvpx):
- H.264 720p 150 frames: 150/150, 0 md5 differences, 163 interrupts. HEVC 720p: 74/75, 0 differences (the stream's LAST frame is never returned by the driver in every codec: the decoder flush at end of stream, to be checked, e.g. `hevc_v4l2m2m: capture: driver decode error` and 49/50 for the intra-only streams).
- The old error 0x37 (55, "buffer below the firmware base") is gone for VP8/VP9/MPEG-4 (the SEQ header now parses: `SEQ Done: Movie dimensions 640x360, buffer dimensions 640x368`, INIT_BUFFERS answered).
- NEW: all-keyframe streams decode bit-exact: VP9 640x360 (ffmpeg -g 1): 49 of 50 hw frames, 0 differences; VP8 the same (49/50, 0 differences).
- Streams with inter frames: error `Interrupt Error: 00000022` (decimal 34, in no vendor table) on the SECOND frame (the first inter frame): truncated copies of the same stream with 1 frame give no error, 2 or 3 frames give 0x22 (hw 0 frames, sw 2/3). Same on a 128x128 VP9 and on VP8. The first frame header is identical in the working and failing streams (ffmpeg trace_headers: profile 0, 8 bit 4:2:0, 2 tile columns, refresh_frame_context 1, frame_parallel 1, base_q 46, same packet size 14275), so the failure is reference/inter related, not the stream layout. H.264 and HEVC inter frames work (MV buffers allocated; VP8/VP9 use none, "MV size:0").
- MPEG-4 (mp4 container): `Interrupt Error 0x66` (102 = HEADER_NOT_FOUND): the MPEG-4 VOL header lives in the container's extradata, not in the first packet; ffmpeg's wrapper does not prepend it (test stream artefact, not a driver problem).
What the mainline v10 flow and the vendor flow share for VP9 (checked in the sources): static buffer register 0xF570/0xF574 with 20 KiB, DPB plane registers (identical offsets F160/F260/F360), scratch size from 0xF108, codec numbers, the open/seq/init/decode command sequence. Not yet compared or different: the vendor sets D_DEC_OPTIONS bit "SPECIAL_PARSING" and conceal control (D_FORCE_PIXEL_VAL), writes D_AVAILABLE_DPB_FLAG_UPPER = 0 (its register is at 0xf5b8 against 0xf4b8 in mainline's table), sets `is_packedpb` for VP9 (handling of decode-only/hidden frames) and has the new USED_DPB_FLAG registers. Hypotheses for the inter-frame error (VP8 and VP9 share it): (1) the firmware needs the earlier frame kept as a reference and the driver hands that DPB buffer back / marks it available (dpb_status handling for codecs whose "display/decode status" semantics differ), (2) a decode option/flag the vendor sets and mainline does not, (3) the differing result-register offsets (D_DISPLAY_STATUS-related). Next step: a test image with switchable quirks (module parameters for the vendor's decode options and for DPB flag handling) so each hypothesis is one reboot, plus register dumps around the failing command.
Throughput numbers are not meaningful yet (testsrc2 content is trivial for the CPU: libavcodec decodes 720p H.264 150 frames in about 1 s on 8 cores).

## 199. Provenance of the VP9 hypotheses, correct status, and m23c with quirk switches (2026-11-30, Jimmy: "push first ... then the quirks image + module params + register dumps")
Pushed origin/main to bfe520b first (m23b, EVIDENCE 197/198).
Provenance (Jimmy's question): the hypotheses of EVIDENCE 198 come from reading the vendor MFC driver in ~/hadk (read-only, drivers/media/platform/exynos/mfc: s5p_mfc_opr_v6.c, s5p_mfc_buf.c, s5p_mfc.c, regs-mfc-v10.h, s5p_mfc_common.h) and the mainline s5p-mfc source in upstream/linux; no public trees (upstream patch archives, Sony or other GitHub Exynos trees) were consulted. Indicated by the vendor driver (no code copied, only register facts and sequence): D_DEC_OPTIONS (0xF0B4) bit 15 = special parsing ("parsing all including PPS"), bits 9:8 = conceal control (value 3 << 8) with D_FORCE_PIXEL_VAL (0xF0C8) = MFC_CONCEAL_COLOR (0x8020000) when the firmware has conceal control (IS_MFCv10X); D_AVAILABLE_DPB_FLAG_LOWER/UPPER written before every frame command (UPPER at 0xF5B8, zero); the firmware's USED_DPB_FLAG registers (0xF720/0xF724) read after a frame (only used with dynamic DPB); `is_packedpb = 1` for VP9 after INIT_BUFFERS (decode-only frames); VP9 static buffer 20 KiB at 0xF570/0xF574 and scratch buffer set at INIT_BUFFERS (same as mainline).
Status wording (correction of the "three codecs" summary): fully working = H.264 and HEVC (inter frames, md5-exact). VP8 and VP9 work for keyframe-only streams (md5-exact, 49/50 frames), normal streams fail at the first inter frame with error 0x22; MPEG-4 is untested (my mp4 test file hides the VOL header); the last frame of every stream is not returned.
m23c (BOOT only, not flashed): patch 0057 (debug): module parameters in /sys/module/s5p_mfc/parameters/: quirk_dec_opts (OR-ed into D_DEC_OPTIONS at the sequence header, e.g. 0x8000 special parsing, 0x300 conceal), quirk_force_pixel (D_FORCE_PIXEL_VAL), quirk_avail_mode (1: all DPB flags available, 2: also write 0 to the vendor's UPPER register), quirk_dump (bit 0: dump registers 0xF000-0xF7FC + 0x1100/0x1104/0x7120/0x7124 before every frame command, bit 1: dump when the firmware reports an error); writable at run time (the driver is built in), so every hypothesis is a parameter write, not a reboot. out/a5y17lte-mainline-m23c-boot.img, 17,119,248 B, sha256 ae15494703501a6afbf3ad0e6c7c5cd2f09a099fd13f5bbd1aacd583e35cbbf8 (copy in ~/a5-reflash). Test script mainline/tools/mfc-quirk-matrix-phone.sh: saves register dumps of the H.264 run, the failing VP9 run and the working all-keyframe VP9 run (/tmp/mfc-dump-*.txt on the phone), then runs the failing stream under 8 quirk combinations and prints frames returned, md5 differences and firmware errors.

## 200. m23c results and the real cause of the VP8/VP9 failures: the first buffer was dropped after the header (2026-11-30)
m23c flashed (BOOT only, verified), booted; the quirk parameters appear in /sys/module/s5p_mfc/parameters/. mfc-quirk-matrix-phone.sh: none of the vendor-derived options changes anything: baseline, special parsing (0x8000), conceal control (0x300), conceal + force pixel, all vendor options, avail flags all set, avail all + UPPER 0, everything together: all give hw 0 frames and `Interrupt Error: 00000022`. The hypotheses 1-3 of EVIDENCE 198 are refuted.
Register dumps (quirk_dump = 3), compared run by run: at the FIRST frame command D_STREAM_DATA_SIZE (0xF5D0) holds the size of the SECOND packet (vp9-360p.webm: 0x18d0 = 6352, an inter frame; the all-keyframe stream: 0x37fb = 14331 = its second packet; the first packets are 14275 = 0x37c3 bytes), while H.264's first frame command carries its first access unit (0x622e = 25134). D_DECODED_NAL_SIZE (0xF664) of the next dump equals that size (consumed bytes of the previous frame) and was 9 after the header stage (VP9: the firmware consumes only the 9-byte header of a 14275-byte keyframe packet). In the failing run the dump list is [before frame command, firmware error]: the error is on the FIRST frame command, a stand-alone inter frame without any decoded reference, hence 0x22. The earlier "second frame" reading was wrong.
Cause in the driver (s5p_mfc_handle_seq_done / s5p_mfc_handle_init_buffers): only H.264 compares the bytes consumed by the header stage with the buffer size to decide `head_processed`; for every other codec `head_processed = 1` and the first source buffer is dropped after INIT_BUFFERS as "header only". For VP8, VP9 and HEVC the first packet is a complete frame: it was thrown away. That also explains the "last frame missing" observations: it was the FIRST frame that was lost (hw frames = sw frames 2..N): HEVC 74/75, VP8/VP9 intra 49/50, the 1-frame stream 0/1.
Fix: patch 0058 (`media: s5p-mfc: keep the first buffer if the firmware did not consume all of it (MFC v10)`): the consumed-bytes check also runs for IS_MFCV10_PLUS. m23d = m23c + 0058: out/a5y17lte-mainline-m23d-boot.img, 17,119,248 B, sha256 8194a81166079d375ca344e8b60d2d69479a93248f74e8003fadaa0b457def85 (copy in ~/a5-reflash), not flashed; expected: VP8/VP9 inter streams decode, HEVC 75/75, the keyframe-only streams 50/50.

## 201. m23d PASSED: VP8/VP9/HEVC/H.264 decode bit-exact on the MFC, 1080p VP9 at 147 fps for 0.4 s of CPU (2026-11-30)
m23d (m23c + patch 0058) flashed (BOOT only, verified) and booted. mfc-test.sh, hw = *_v4l2m2m against libavcodec/libvpx, md5 of every frame:
- h264-720p 150/150, hevc-720p 75/75 (was 74), vp8-360p 75/75, vp9-360p 100/100, vp9-1080p 150/150: all 0 md5 differences, one interrupt per frame (+ a few), no firmware error. The first-buffer fix (EVIDENCE 200) is confirmed: all frames are returned, including the first.
- mpeg4-240p: still fails (firmware error 0x66 HEADER_NOT_FOUND, then REQBUFS failed): the VOL header is in the mp4 extradata (test stream artefact), needs a raw .m4v/Annex-B-like stream or extradata prepended; not investigated.
Benchmark (ffmpeg -benchmark on the phone, 1080p 25 fps testsrc2 + noise, 8 Mbit/s, 20 s = 500 frames, output discarded; the ffmpeg v4l2m2m path includes the buffer copy):
| stream | decoder | wall | CPU time (user+sys) | speed |
|---|---|---|---|---|
| VP9 1080p | MFC (vp9_v4l2m2m) | 3.4 s | 0.42 s | ~147 fps, 514 interrupts |
| VP9 1080p | libvpx on the CPU | 8.4 s | 26.4 s (about 3 cores busy) | ~59 fps |
| H.264 1080p | MFC | 2.6 s | 0.56 s | ~190 fps, 513 interrupts |
| H.264 1080p | libavcodec on the CPU | 4.0 s | 20.7 s | ~125 fps |
So the hardware decoder is 5.9x real time for 1080p VP9 at 1.6 % of the CPU work of the software path. For playback at 25-30 fps the decode side has a large margin; the YouTube drop rate will now depend on the player pipeline (frame copy/colour conversion, software-rendered Phosh/GPU import, A/V sync), not the decoder. Not measured here: power draw, clock/QoS needs (INT/MIF already run at the top level), 4:2:0 10-bit VP9 profile 2, odd sizes.
Open: (1) userspace integration (GStreamer v4l2 decoders / mpv --hwdec=v4l2m2m-copy / Epiphany; Firefox ESR has no stateful V4L2 decode path, unverified), (2) real YouTube drop-rate test, (3) MPEG-4 with proper extradata, (4) quirk switches (patch 0057) can be dropped or kept as debug; the MFC pool/patches 0056-0058 belong in the package (APKBUILD already lists them) with the firmware file s5p-mfc-v10.fw (Samsung blob, not in git, must be supplied locally), (5) encoder untested, (6) MFC SysMMU bypass is still a userspace /dev/mem write (mfc-bringup-phone.sh), to be moved into the driver/DT like the ISP SysMMU.

## 202. mpv 0.42 on the phone: v4l2m2m-copy hwdec works; headless playback shows 0 drops with and without the MFC (2026-11-30)
Jimmy approved the apk install; `apk add mpv` (mpv 0.42.0, ffmpeg with *_v4l2m2m decoders: `--hwdec=v4l2m2m-copy` lists h264/hevc/vp8/vp9/mpeg1/2/4/h263/vc1). (My first apk command also pulled in gst-plugins-good-qt by mistake; it was removed again right after, nothing else changed.) Origin/main pushed to e5fd483 first.
Test: `mpv --vo=null --ao=null --no-audio --hwdec=<v4l2m2m-copy|no>`, paced in real time, 20 s grainy 1080p streams (testsrc2+noise): VP9 1080p25 8 Mbit/s, H.264 1080p25 8 Mbit/s, VP9 1080p60 12 Mbit/s: decoder drops 0 and VO drops 0 in all six runs, wall time 20-21 s each, "Using hardware decoding (v4l2m2m-copy)" confirmed for the MFC runs. So with no display output the CPU path (libvpx, about 59 fps) also keeps up with 1080p60 of this stream: this test does NOT separate hardware from software; the YouTube drops of Lineage's comparison (EVIDENCE 178: 67 % in software) come with real rendering in a browser (copy to the screen, scaling, compositing in software-rendered Phosh, 1080p60 streams of higher complexity, audio). CPU load samples were not captured (busybox top output unusable).
Next for a meaningful test: play on the real screen (Phosh, `--vo=gpu`/`--vo=drm`/wayland) with hwdec vs sw while sampling CPU use and temperature, a YouTube-like VP9 stream (yt-dlp download of the Lineage reference clip needs network, Wi-Fi/PC NAT), and the browser path (Epiphany via GStreamer v4l2 decoders / Firefox ESR).

## 203. mpv on the real screen (Phosh, wayland, --vo=gpu): hardware decode uses less CPU but drops MORE frames at the output (2026-11-30)
mpv --vo=gpu --gpu-context=wayland --fs, 40 s cap (the 20 s clips end earlier), run as `user` in the Phosh session (WAYLAND_DISPLAY=wayland-0), CPU share sampled over 10 s from /proc/stat while playing (8 cores). Decoder drops = 0 in all runs; VO drops (frames not shown in time):
| clip | hwdec | VO drops | CPU |
|---|---|---|---|
| VP9 1080p60 12 Mbit/s, 1200 frames | MFC (v4l2m2m-copy) | 885 | 9 % |
| VP9 1080p60 | software | 673 | 41 % |
| VP9 1080p25 8 Mbit/s, 500 frames | MFC | 134 | 10 % |
| VP9 1080p25 | software | 1 | 22 % |
So the decode is not the limit (EVIDENCE 201) and the MFC saves 2-4x CPU, but the way frames reach the screen is: with hwdec the output stage drops more than with software decode, at 25 fps as well. No cause measured yet. Candidate causes to test one at a time: (1) v4l2m2m-copy reads the decoded frame out of the uncached/write-combined CMA buffer with the CPU (slow reads) and converts NM12 (tiled NV12MT) with swscale; (2) mpv's gpu upload + software GL (llvmpipe/Panfrost state of Phosh, Panfrost is used in the session?), the same cost with both decoders but only the hw path pays the extra copy; (3) CPU frequency/governor behaviour with low load (ondemand stays low while the frame copy is latency-bound); (4) compositing the fullscreen surface in the software-rendered Phosh. Next measurements: `--vo=null` with hwdec-copy and the copy forced (`--vf=format=nv12` timing), perf of mpv threads, governor pinned to max during playback, `--vo=dmabuf-wayland`/`--vo=wlshm`, and the YouTube-clip test.

## 204. Why hardware decode drops more at the output: the output path is the bottleneck, and NV21 is slow in software (2026-11-30)
origin/main pushed to c48dfe7 first. Tests on the phone (m23d, mpv 0.42, ffmpeg), 1080p60 VP9 12 Mbit/s clip unless noted:
- Governor pinned to `performance` (all 8 cores, restored to ondemand afterwards): no change (MFC 849 / sw 665 VO drops on 1200 frames; 1080p25: 114 / 1): the CPU clock is not the cause.
- Copy cost: ffmpeg decode to system memory, output discarded: MFC 6.9 s wall, 0.7 s CPU for 1200 frames (173 fps), software 12.6 s wall, 51.7 s CPU. The frame copy out of the CMA buffer is cheap; hypothesis (1) of EVIDENCE 203 (slow uncached reads) is refuted.
- The MFC delivers NV21 (V4L2 NM21, 2-plane, V/U order) at 1920x1080 (mpv log: `Decoder format ... nv21`). Converting that in swscale is very slow: `-pix_fmt nv12` 72 s wall / 410 s CPU for 1200 frames (17 fps), `-pix_fmt yuv420p` 11 s wall / 53 s CPU; the software decoder delivers yuv420p natively.
- mpv untimed throughput (fps, 1200 frames): vo=null hw 150, sw 86 (decode+copy is fast); vo=gpu (wayland) hw 17.9, sw 26.1; vo=gpu --profile=fast hw 20.3, sw 44.4. So with the real GL output both are far below 60 fps and the hardware path is slower than software: the render stage is the limit (mpv's `{vo}` thread; whole system 89 % idle while it drops frames, i.e. one thread saturated, no CPU load shown by the 8-core average), and NV21 input costs more there than planar yuv420p.
- vo=wlshm (CPU conversion to RGB with swscale, then shm): hw 150 drops of 500 at 25 fps against 2 for software: the slow NV21 swscale path.
Conclusion: the MFC decoder is fine (EVIDENCE 201); the playback problem is the display side: the GL renderer in mpv (software GL or Panfrost, not yet checked which one is in use) and the NV21 format. Next: check mpv's GL renderer (`--msg-level=vo=v`, `glxinfo`/EGL string; Panfrost is a module that Phosh does not use), try dmabuf paths (`--vo=dmabuf-wayland` / `--hwdec=v4l2request`-style zero copy is not available for stateful decoders; gst v4l2 + glimagesink), make the MFC/ mpv output planar or NV12 (patch the driver capture format order: NM12 exists, NM21 is what the firmware reports first; `v4l2-ctl --set-fmt-video-capture` pixelformat NM12 and check ffmpeg picks it), and a GPU renderer for the session.

## 205. GL renderer check (answer: already Panfrost) and the NV21 fix, m23e built (2026-11-30)
Renderer check on the phone: mpv --vo=gpu reports `GL_RENDERER='Mali-T830 MC3 (Panfrost)'`, Mesa 26.3.1, GL 3.1 (EGL 1.5); /etc/a5y17lte/session.conf has RENDERER=gles2, so phoc and mpv both use the GPU; panfrost + gpu_sched modules loaded, /dev/dri/renderD128 present. The "software GL" candidate of EVIDENCE 204 is refuted: the slow `{vo}` thread is on the Panfrost path (18-26 fps untimed at 1080p). The remaining GPU-side suspects belong to the GPU session (Panfrost 1080p video shader/upload cost on the T830, rgba16f FBO format mpv picked by default, planar vs semi-planar upload, memory bandwidth/devfreq under this load).
Format check: the MFC node enumerates CAPTURE NM12 (index 0) and NM21 (index 1); ffmpeg's v4l2m2m wrapper chose NM21 (mpv log `capture=NM21`), which swscale converts very slowly (EVIDENCE 204). Patch 0059: module parameter s5p_mfc.hide_nv21 (default 1, writable) hides NV21M in VIDIOC_ENUM_FMT on the capture queue, so players get NM12 (NV12M). m23e = m23d + 0059: out/a5y17lte-mainline-m23e-boot.img, 17,119,248 B, sha256 1c30e7762b761c94e18b601166344037459550d87ba963c469167b2d0bc0abb2 (copy in ~/a5-reflash), not flashed (needs Jimmy's "flash m23e"). To check after flashing: `v4l2-ctl -d /dev/video2 --list-formats` shows NM12 only; ffmpeg stream format nv12; mpv untimed fps and VO drops (EVIDENCE 203/204 tables) with --vo=gpu and --vo=wlshm; also try `mpv --vo=gpu --profile=fast --fbo-format=rgba8` for the GL side.

## 206. m23e result: hiding NV21 BREAKS ffmpeg/mpv hardware decode (silent software fallback); real hardware numbers (2026-11-30)
m23e flashed (BOOT only, verified) and booted. After a reboot /tmp and the MFC SysMMU bypass are gone: both must be redone (mfc-bringup-phone.sh or a python /dev/mem write of 0 to 0x12c90000, run as a file, NOT with a here-document on the same `sudo -S` stdin as the password, which first made sudo fail and left the bypass undone).
With hide_nv21=1 (the m23e default) the node lists only NM12, and ffmpeg's v4l2m2m wrapper cannot use it: `vp9_v4l2m2m: Could not find a valid device / can't configure decoder`. mpv then FALLS BACK TO SOFTWARE DECODING SILENTLY (decoder drops 0, "hw vo=null" 63-86 fps is the libvpx speed, and the apparent GL improvement `--profile=fast --fbo-format=rgba8`: 20 VO drops on 1080p60 was the software path). ffmpeg only maps NV21M of the two MFC formats, which is why it always picked NM21: the "NV12 first" idea of patch 0059 is wrong for ffmpeg. Lesson: always verify hwdec with `--msg-level=vd=v` ("Using hardware decoding") or the MFC interrupt count; a fallback hides itself.
Runtime fix: `echo 0 > /sys/module/s5p_mfc/parameters/hide_nv21` (writable) restores NM12 + NM21 and ffmpeg works again (nv21 stream, 100/100 frames md5-exact on vp9-360p, 0 differences). Real hardware numbers with hide_nv21=0 (1080p60 grain clip, 1200 frames; mpv untimed fps / VO drops real time):
- vo=null 133 fps (decode + copy fine), vo=gpu 21 fps, vo=gpu --profile=fast --fbo-format=rgba8 29 fps (software decode in the same GL mode: 57 fps).
- Real time: 1080p60: 810 drops (default gpu), 631 (fast+rgba8), 890 (wlshm); 1080p25: 64 (default), 5 (fast+rgba8), 128 (wlshm).
So with the hardware decoder the NV21 frames are 2x slower through the Panfrost output path than planar yuv420p from the software decoder: the bottleneck is the NV21 upload/conversion in the GL output (GPU-session work), not decode. 1080p25 with `--profile=fast --fbo-format=rgba8` already plays with only 5 drops of 500 on the MFC.
Open for the next session: either make the driver deliver NM12 in a way ffmpeg accepts (ffmpeg has no NV12M mapping: try single-plane NV12 contiguous format on the capture queue, or a GStreamer pipeline, which supports NM12) or fix the NV21 path in the renderer; patch 0059 default should become 0 (or the patch dropped): the m23e image keeps default 1, so use m23d, or write 0 to hide_nv21 after every boot.

## 207. YouTube with hardware video decode in Epiphany works; the "Panfrost ceiling" was mpv's path; glmark2 257 (2026-11-30)
Setup (phone on Wi-Fi 192.168.2.56, m23e boot, battery 9-11 % charging at the 500 mA USB default, SYSTEM = rootfs r17): apk add epiphany (50.6), gst-plugins-good, gst-libav, gstreamer-tools, glmark2 (plus grim, useless: phoc offers no screencopy). `hide_nv21=0` set at runtime (not tested with the m23e default of 1 in Epiphany).
- ORDER MATTERS: the GStreamer registry registers the v4l2 codec elements by probing /dev/video* when the plugin first loads. Before the MFC SysMMU bypass (mainline/tools/mfc-bringup-phone.sh) every open of the MFC nodes timed out (s5p_mfc_init_hw: Failed to load firmware) after 2.5 s per node, so the registry got only v4l2src/sink/radio. After the bypass and `rm -rf ~/.cache/gstreamer-1.0`: v4l2h264dec, v4l2h265dec, v4l2vp8dec, v4l2vp9dec, v4l2mpeg2/4dec, v4l2vc1dec, all rank primary+1 (257), above avdec_* and vp9dec (256), so decodebin takes the MFC with no flags. Alpine has no separate v4l2 codec package: the elements are in libgstvideo4linux2.so of gst-plugins-good.
- PROOF OF HARDWARE DECODE: GST_DEBUG shows v4l2vp9dec0/1/2 and never avdec_vp9/vp9dec; the WebKitWebProcess holds /dev/video2; the MFC interrupt (12c30000.codec) runs at 17/s (360p30) and ~70-75/s (1080p60).
- YouTube (VP9, vp09.00.51.08...): 360p30 0 drops / 502 (Jimmy). 1080p60: Jimmy read 0/292 and 0/236 (counter reset by an underrun); the network was ~1.8-2 Mbps, so YouTube rebuffered every few seconds; my 1 Hz logger (/tmp/yt-log.sh) shows MFC irq/s 73-78 while frames flow and three 5-8 s gaps with 0-3 irq/s (15 of 70 s). Whole CPU 25 % busy while active. Jimmy's final dropped/total counter at the end of the YouTube runs was NOT recorded.
- NETWORK-FREE TEST: ~/a5-reflash/mfc-test/vp9-1080p60-hard.webm (20 s, 1920x1080@60, 33 MB, sha256 82612bd6...) served from the phone (/tmp/vt, small Range-capable python server on 127.0.0.1:8099) to a page that logs video.getVideoPlaybackQuality() once per second. Epiphany: run A 1 dropped / 1064 total at 18.1 s, run B 1 dropped / 1174 total at 20.0 s (Jimmy's reading of the on-screen counter: 1 / 1113); the single drop is in the first second (start-up) in both. MFC ~70 irq/s, whole CPU 5-9 % busy, WebKit web process 1-2 %, GPU devfreq at 343 MHz (the lowest step) the whole time. Limits: one 20 s file; the page's logger stopped at the end of the file (loop was not exercised); idle-delay was set to 0 for run B (it was 300 s).
- SAME FILE IN mpv (`--vo=gpu --hwdec=v4l2m2m-copy`, Wayland, 28 s): about 810 frames dropped of ~1200, MFC interrupt delta 1209 (decode itself fine), GPU pinned at 962 MHz in 28 of 30 samples. So the output-path bottleneck of EVIDENCE 203-206 belongs to mpv's copy + GL upload path; the WebKit/GStreamer chain does not have it. WHY mpv's path is slower (CPU copy of the NV12/NV21 frame, texture upload, or its shaders) was not isolated.
- YouTube earlier looked GPU-heavy (devfreq 950 MHz) in one run and 610 MHz in the next with the same video: frequency alone is not utilisation, do not read a bottleneck from it. No utilisation counters were read (debugfs is root-only; devfreq has no load node here; /sys/class/thermal does not exist in this kernel).
- GPU health, glmark2-es2-wayland subset (surface was the full 1080x1826, --size ignored): GL_RENDERER Mali-T830 MC3 (Panfrost), OpenGL ES 3.1 Mesa 26.3.1. build(vbo) 477 fps, texture(linear) 478, shading(phong) 311, bump(high-poly) 267, effect2d(3x3) 186, pulsar 405, desktop 59, jellyfish 105, refract 36; score 257. The GPU clock sat at 962 MHz in 290 of 365 samples, 845 MHz in 66. No errors.
- MFC driver finding: GStreamer logs "Driver bug detected" from gst_v4l2_object_get_interlace_mode(): vidioc_try_fmt() never sets pix_mp->field and vidioc_g_fmt() sets it only after the header is parsed. Patch 0060 (mainline/patches, `Assisted-by` only, checkpatch clean except the missing Signed-off-by) sets V4L2_FIELD_NONE in try_fmt/s_fmt. BUILT as m24a (`DECON=1 MILESTONE=m24a ./build-mainline.sh`, out/a5y17lte-mainline-m24a-boot.img, sha256 123cb288...1854e08), NOT flashed and not tested on the phone.
- My mistake worth keeping: I first started the build without DECON=1 MILESTONE=..., which overwrote the git-tracked out/a5y17lte-mainline-m5e-boot.img. Restored with `git checkout`, then built m24a correctly. Always pass MILESTONE.
- Open: (1) the SysMMU bypass still runs by hand after every boot (and the GStreamer registry must be built after it): to be put into the device package as an OpenRC service before Phosh/WebKit starts; (2) Epiphany/WebKit with hide_nv21=1; (3) YouTube may serve AV1 on other devices/networks: the MFC cannot decode AV1, the check is the `av01` codec in Stats for nerds; (4) H.264 and VP8 in the browser untested; (5) the whole-battery limit: 9 % at 500 mA means long tests are risky.

## 208. Lineage second session: ECT re-dump identical, AOD transitions captured (2026-11-30)
Jimmy installed Lineage 22.2 again from TWRP-less recovery flow (Lineage recovery.img written to RECOVERY after reading the old TWRP back, sha256 a86c3e2c... = ~/a5-backup-20261129/RECOVERY-twrp.img; lineage zip sideloaded; then universal7880-enable-fbe-v2.zip: its status messages fail in recovery's shell (`>&28 : illegal file descriptor name`) but the vendor fstab /data line does carry fileencryption=aes-256-xts:aes-256-cts:v2). USERDATA was not written by me. Phone: Lineage 22.2, kernel 3.18.140, adb root.
- ECT: all nine /sys/kernel/debug/ect/* files (all_dump 75926 B, ap_thermal, asv_table, dvfs_table, general_parameter, header, mif_timing_parameter, minlock_table, pll_list; the file is `all_dump`, there is no `full_dump`) are byte-identical to mainline/lineage-dump/ect/ of 2026-11-29. Nothing new; the voltage comparison with the DT (EVIDENCE 154-157/186) stands: our CPU OPPs are 6-81 mV above the vendor values for this chip.
- Charger: Lineage on this cable reports `usb` online, current_max 500000, battery current_now 453 mA, i.e. the same 500 mA as mainline; no Mains type seen (the cable in use is a USB port or an undetected charger). S2MU004 devices on Lineage: i2c-7 0x3d s2mu004mfd, i2c-10 0x3b fuelgauge and 0x3c "usbpd-s2mu004". Wall-charger capture NOT done.
- AOD (mainline/lineage-dump/aod/, read-only sysfs + dmesg; I set secure doze_always_on=1 for the capture and deleted it afterwards, it was unset before): panel sysfs /sys/class/lcd/panel/alpm reads "1, 1" while mWakefulness=Dozing and "0, 1" when awake; backlight brightness 127 / actual 183 awake, 0 / 2 in AOD (max 365). Kernel sequence to enter AOD (decon stays enabled, the panel is NOT power-cycled): decon_notifier EARLY_EVENT_DOZE -> decon_doze_enable -> dsim_doze_enable -> dsim_panel_enteralpm -> s6e3fa3_enteralpm -> s6e3fa3_setalpm: ALPM_ON_02 -> s6e3fa3_displayon -> decon_notifier EVENT_DOZE (about 40 ms in total). Exit: decon_enable doze_state 1 -> dsim_panel_exitalpm -> s6e3fa3_exitalpm: HLPM_OFF -> dsim_panel_displayon (about 35 ms). Full off is a different path (dsim_panel_suspend, then displayon at the next wake). The log shows only function names, not the DSI payload bytes (the byte values must come from the vendor s6e3fa3 driver, read-only allowed earlier, or from a dynamic-debug trace).
- decon debugfs `disp_dump` returns 4294967295 when read (it is a trigger, nothing useful); `debug` holds the LCD/FTO debug text.

## 209. Wall charger capture on Lineage: the S2MU004 registers that set the charge current (2026-11-30)
Tools: mainline/tools/lineage-charger-log.sh (sysfs, as in EVIDENCE 180) and the new mainline/tools/lineage-charger-regs.sh (single read-only i2cget of 0x0a-0x2f, 0x60 and 0xca on i2c-7 0x3d every ~2 s; it skips the interrupt registers 0x00-0x03 and does not poll the MUIC type registers, see below). Files: mainline/lineage-dump/charger/charger-regs-wall.txt and charger-log-wall.txt. Jimmy moved the cable PC -> wall charger (15:32:07) -> PC (15:35:14); battery 26-29 %, so the charge current is not tapered.
Timeline, Lineage vendor driver (sysfs and registers):
- PC USB: attached_dev USB, power_supply usb online, current_max 500000, **0x12 = 0x12, 0x19 = 0x1f, 0xca = 0x24**, battery current 0.27-0.5 A.
- Wall charger plugged (15:32:07): attached_dev TA, same sample: **0x19 = 0x53 and 0xca = 0x00**; 4 s later (15:32:11) **0x12 = 0x46 (0x0e mirrors 0x12)**; the sysfs limit says 1800000 only at 15:32:18; the 1200 mA step of EVIDENCE 180 fell between two samples this time. Battery current 1.7-2.0 A (cur_now 1717-1990 mA) at the 1800 mA input limit.
- Back to the PC (15:35:14): all four return to 0x12 / 0x1f / 0x24 / 0x12.
Reading (hypotheses, not yet tested on mainline, but both fit the numbers): **0x12 = input current limit, (reg + 2) x 25 mA**: 0x12 -> 500 mA (the USB figure), 0x46 -> 1800 mA (the vendor input limit); **0x19 = fast-charge current, (reg + 1) x 25 mA**: 0x53 -> 2100 mA (= the vendor's batt_tune_fast_charge_current 2100), 0x1f -> 800 mA for USB. **0xca (MUIC SW_CTRL)** is 0x24 for a USB cable and 0x00 for the wall charger (D+/D- not switched to the PC). 0x0d flips between 0x47 and 0x4b (a status bit) and does not follow the cable. All other registers in 0x0a-0x2f, 0x60 are constant in this run. The bit layout of 0x12/0x19 (which bits are reserved) is NOT known from this capture.
MUIC type registers: my first single reads after the reconnect gave DEVICE_TYPE1 (0x62) = 0x04 and CHG_TYPE (0x68) = 0x04 with the USB cable; every read after that gave 0x00 (3 repeats, and in the logger's first samples). That looks like clear-on-read (the value is latched at the cable event and the vendor driver reads it once from its interrupt handler), which would also explain why mainline always read 0 (EVIDENCE 18c/18d, 57). One observation only: the register logger was therefore changed to leave 0x61-0x69 alone so that Lineage's own detection stays intact, and the wall charger capture shows the vendor driver detected TA correctly. To confirm on mainline: read DEVICE_TYPE1 and CHG_TYPE once from the S2MU004 interrupt handler right after the cable event.
What this means for mainline's s2mu004-charger driver: once the cable type is known (TA versus USB), write 0x12 and 0x19 to the values above (the vendor software ramp 500 -> 1200 -> 1800 mA in steps is the safe pattern, the first jump to 0x46 came 4 s after the event). NOT done: nothing written on any phone; a charger test on mainline needs Jimmy's go and a battery that is not low.

## 210. Charger patch 0061 (written, built into m24b, NOT tested on the phone) (2026-11-30)
mainline/patches/0061-power-supply-s2mu004-charger-make-the-input-and-fas.patch (Assisted-by only, checkpatch clean apart from the missing Signed-off-by, compiles with W=1): drivers/power/supply/s2mu004-charger.c gets writable INPUT_CURRENT_LIMIT (reg 0x12 = (uA / 25000) - 2, range 100-1800 mA) and CONSTANT_CHARGE_CURRENT (reg 0x19 = (uA / 25000) - 1, range 100-2100 mA), both through regmap_update_bits on bits 6:0 (bit 7 untouched, its meaning is unknown), read back with the inverse formulas; when the polled input goes offline the input limit is written back to 500 mA. The formulas come only from EVIDENCE 209 (USB 0x12/0x1f, wall charger 0x46/0x53), so they are a fit of two data points per register, not a documented layout. The driver does NOT detect the cable type: the MUIC type registers were consumed on Lineage and by S-Boot on mainline, so the USB-versus-wall-charger decision stays in user space (no policy written yet).
Open design point for that policy (not implemented): raise the limit only when the input is online and the USB gadget is not configured by a host after a few seconds (/sys/class/udc/*/state), because 1800 mA from a PC port breaks the USB limit. Needs a test with a wall charger and a PC port, a battery above about 30 %, and Jimmy's go.
m24b = m24a + patch 0061 (`DECON=1 MILESTONE=m24b ./build-mainline.sh`, out/a5y17lte-mainline-m24b-boot.img, sha256 6ed8cc7e...fc87e8), built, not flashed; supersedes m24a. After flashing, check: `cat /sys/class/power_supply/s2mu004-charger/input_current_limit` (expect 500000 on USB if S-Boot left 0x12 = 0x12; the real value is unknown), write 1800000 only with the wall charger plugged in.

## 211. m24b + r17 on the phone; fast charging works on mainline with a wall charger (2026-11-30)
Restore (Jimmy's go, battery 31-41 %): Lineage recovery wrote the TWRP image back to RECOVERY (read back sha256 a86c3e2c...), TWRP 3.7.0_9-0 booted; `reflash-mainline.sh check|boot|system` with BOOT = m24b (6ed8cc7e...fc87e8, patches 0060 + 0061) and SYSTEM = rootfs r17 (build/pmos image of EVIDENCE 155, 2316304384 B, sha256 4aa45f2e...): BOOT verified on phone and PC, SYSTEM whole-image read-back = 4aa45f2e... exactly (no TWRP-mount drift this time). There was no SYSTEM backup of the pmOS install that Lineage overwrote, so the hand-installed packages of the day (Epiphany, mpv, glmark2, the a5y17lte-mfc init script) are gone from the phone; the 3-r20/3-r21 rootfs (needs `sudo -v`) is not built yet; ext4-grow not done on this r17. Mainline booted (7.2.0-a5y17lte), USB link and Wi-Fi up (Wi-Fi password was entered by Jimmy in Phosh), new SSH host key (fresh rootfs).
Charger on the phone: input_current_limit 500000 and constant_charge_current 450000 (S-Boot's default, below the 800 mA Lineage uses on USB), writes of the same values work.
**The first policy (UDC state "configured" = host) FAILED:** the UDC state stays `configured` after the cable is pulled (two online=0 gaps of ~6 s in /tmp/chg-trace.log), so a wall charger looked like a host and nothing was raised. The MUIC cable-type registers (0x61-0x64, 0x68, 0x69) read the SAME for a wall charger and a PC on mainline (adc 00, t1 00, t2 00, t3 01, chg 00, apple 04/06), so they cannot tell the cables apart either (the clear-on-read guess of EVIDENCE 209 does not help here).
What does tell them apart (event logger /tmp/chgevent.sh, plug-in snapshots at 0/1/3/8 s): on a PC `usb0` rx_packets rises within 1 s (307 -> 320 -> 331 -> 340) and the UDC state goes `default` -> `configured`; on a wall charger rx stays constant for 8 s and the UDC state does not change; the PC also answers a ping on 172.16.42.2.
Policy v2 (pmos/device-samsung-a5y17lte/a5y17lte-charge, run by hand on the phone): after the input comes online, a host is "seen" if usb0 rx changes, the UDC state changes or the PC answers a ping; if none happens for CHARGE_WAIT (6 s) and a gadget is bound, raise input to 1800000 and fast charge to 2100000 uA; if a host shows up later, drop back to 500000 and the saved fast-charge value; CHARGE_MODE=usb never raises, =wall always. Live result: **wall charger: raised to 1800000/2100000 about 20 s after the plug-in (the loop was slowed by one ping per tick, since fixed), battery current +1.66 A** (against about +0.3 A on the PC port, where the screen and Wi-Fi even made it negative at times); **back on the PC: "USB host seen (usb0 rx 355 -> 362, udc default -> configured)", input back at 500000 and fast charge 450000** (the kernel driver resets the input limit when the input goes offline; the fast-charge register was back at 450000 as well after the unplug without us restoring it). Fake-sysfs tests of the fixed (time-based, one early ping) version: wall, PC with traffic, quiet PC that answers a ping, CHARGE_MODE usb and wall all behave as designed; the time-based version has NOT run on the phone yet.
Risks kept: a USB host that sends no traffic, never changes state and does not answer a ping (a PC port without any network driver after a service restart) is taken for a wall charger and gets 1800 mA; `charge_mode=usb` in /etc/conf.d/a5y17lte-charge is the override. Device package 3-r21 carries the service (initd + confd, enabled in post-install/post-upgrade); the rootfs with it is not built.

## 212. Rootfs r21 built (device package 3-r21, kernel package 7.2-r18), NOT on the phone yet (2026-11-30)
`./build-pmos.sh` (sudo cached by Jimmy in his terminal; `! sudo -v` from this session fails: no tty). First attempt stopped at its check "not in linux-postmarketos-exynos7880/APKBUILD": patches 0060/0061 were not in the kernel package's source list; fixed (both added, pkgrel 17 -> 18), second run exit 0. Image build/pmos/samsung-a5y17lte-root.img, 2317352960 B, sha256 c4d0888e1b5d03c957aec582ebef791810fc70ac5d00d8984e567b2b5059fe86, copy ~/a5-reflash/samsung-a5y17lte-root-r21.img (hash appended to its SHA256SUMS); e2fsck -fn clean (26820 files, 491701/565760 blocks). Checked in the image: /lib/firmware/s5p-mfc-v10.fw = the Lineage mfc_fw.bin (8eb7c152...), default runlevel has a5y17lte-mfc, a5y17lte-charge, a5y17lte-thermal, cpufreq, keyled, usbnet, btfw, elogind, greetd; /usr/bin/a5y17lte-charge byte-identical to the repo script; /etc/init.d and /etc/conf.d files of the mfc and charge services present; build-pmos.sh added polkit and apk-polkit-server to the runlevel itself (the known ordering trap). pmbootstrap warned that it installs postmarketos-base 80-r0, musl 1.2.6-r7 and postmarketos-base-ui 68-r0 while the pinned local pmaports have 79/r6/67 (the binary repo is newer than our pin; harmless here, but this rootfs is not byte-reproducible from the pin alone).
NOT in this image: Epiphany, gst-plugins-good, gst-libav, mpv, glmark2, gstreamer-tools (the hand-installs of EVIDENCE 207 are still not in the device package depends), and the charge script's time-based fix has not run on the phone. Not flashed; the phone still runs r17 with m24b. The boot image m24b matches the kernel package's patch set (0001-0061).

## 213. Rootfs r22 built (device package 3-r22: Epiphany + GStreamer + test tools in depends) (2026-11-30)
Device package 3-r22 adds epiphany, gst-plugins-good, gst-libav, gstreamer-tools, mpv and glmark2 to depends (the hand-installs of EVIDENCE 207 and the test tools). First try failed with "dependency not found: #": a comment line inside the `depends="..."` block of the APKBUILD is read as a dependency; the comment now sits above the block. Image build/pmos/samsung-a5y17lte-root.img, 2394947584 B, sha256 e9d5d614a83eee5064e0d8c2e6c2cd1c3412605381ef2664fec2eb2c1cd74b18, copy ~/a5-reflash/samsung-a5y17lte-root-r22.img (hash in SHA256SUMS); e2fsck -fn clean (27406 files, 508101/584704 blocks); in the image: MFC firmware 8eb7c152..., a5y17lte-mfc and a5y17lte-charge in the default runlevel, /usr/bin/a5y17lte-charge identical to the repo (time-based v2), epiphany, mpv, glmark2-es2-wayland, gst-inspect-1.0, libgstlibav.so, libgstvideo4linux2.so present. Supersedes r21 (EVIDENCE 212). Not flashed.

## 214. Rootfs r22 + m24b on the phone: services work from a cold boot (2026-11-30)
Flash (Jimmy's go, TWRP 3.7.0, battery 44-55 %): `reflash-mainline.sh system` with SYS_IMG = ~/a5-reflash/samsung-a5y17lte-root-r22.img (sha256 e9d5d614...4b18): the whole-image read-back = e9d5d614... exactly. BOOT stayed m24b (already on the phone). Rebooted into mainline: kernel 7.2.0-a5y17lte, USB link up, `ext4-grow / 1241088` over SSH: 548274 -> 1241088 blocks, df: 4.5G, 2.5G free.
Checked from the cold boot with no manual step: a5y17lte-mfc, a5y17lte-charge, thermal, cpufreq, keyled, usbnet, btfw, greetd all `started`; MFC SysMMU CTRL = 0x0 (bypassed by the service); hide_nv21 = 0 (the service set it); on a fresh login with NO ~/.cache/gstreamer-1.0, `gst-inspect-1.0` registers v4l2vp9dec, v4l2h264dec, v4l2vp8dec and v4l2h265dec, all rank primary+1 (257): the ordering bug of EVIDENCE 207 is fixed by the service (it starts before greetd). a5y17lte-charge log (/var/log/a5y17lte-charge.log, root-readable only): "input online, watching for a USB host (6 s)" then "USB host seen (usb0 rx 26 -> 29, ...)", input 500000, fast charge 450000 on the PC port. epiphany, mpv, glmark2-es2-wayland are installed. Wi-Fi: down (no saved network; Jimmy enters it in Phosh); new SSH host key.
Open observation (NOT explained): `gst-launch-1.0 filesrc ! matroskademux ! vp9parse ! v4l2vp9dec ! fakesink sync=false` on the 20 s 1080p60 file (vp9-1080p60-hard.webm) decodes all 1213 frames (1213 MFC interrupts, no errors) but takes 38.9 s wall at 100 % of one core (about 31 fps), while the software `avdec_vp9` pipeline takes 13.9 s at 396 % CPU (86 fps). That contradicts the clean real-time playback in Epiphany (EVIDENCE 207: 1 drop in 1174 frames at about 7 % CPU) and the 147 fps of EVIDENCE 195-201, so the slow part is something in this gst-launch pipeline (a copy of the frames into system memory for fakesink is my guess, not measured), not the decoder. Do not use this number as the MFC speed; a dmabuf-capable sink or `GST_DEBUG` on the pool negotiation would show it.
Not yet done on this rootfs: wall-charger test of the time-based charge service (the version in the image has never seen a wall charger), wallpaper, store catalogue, Wi-Fi password.

## 215. Wall-charger test of the time-based charge service on rootfs r22 (2026-11-30)
Phone on m24b + r22, Wi-Fi up (its address not found from the PC, so no live view); Jimmy swapped the cable PC -> wall charger (~30 s) -> PC (~30 s). `/var/log/a5y17lte-charge.log` afterwards:
- boot, PC cable: "USB host seen (usb0 rx 26 -> 29)": limits stay 500 mA input / 450 mA fast charge.
- wall charger: "no USB host after 6 s: input 1800000 uA, fast charge 2100000 uA (raised=1)".
- back on the PC: "USB host seen (usb0 rx 23607 -> 23621)": restored to 500 mA / 450 mA (sysfs read-back ilim 500000, fcc 450000).
The time-based policy v2 behaves as designed in the image. Not captured this time: the battery current while on the wall charger (the raise to 1.66 A itself was measured in EVIDENCE 211 with the hand-run script). Still open: a USB host with no traffic and no ping reply would be taken for a wall charger (`charge_mode=usb` overrides).

## 216. gst-launch MFC slowness explained: fakesink forces a CPU copy of every frame (2026-11-30)
Question from EVIDENCE 214: `... ! v4l2vp9dec ! fakesink sync=false` took ~40 s (1213 frames, ~30 fps, 100 % of one core) against 13.9 s for software avdec_vp9, although Epiphany plays the same file at ~7 % CPU.
- Timings (1080p60 file, 1213 frames): default 42 s, capture-io-mode=dmabuf 52 s, =mmap 39 s; output-io-mode=dmabuf-import fails ("Failed to allocate required memory"). Demux+parse alone: instant.
- `top -H` / /proc task stat: the thread `v4l2vp9dec0:src` has ~774 of 800 ticks in USER time (5 in kernel), so the time is not the MFC or the kernel.
- GST_DEBUG=v4l2bufferpool:5,GST_PERFORMANCE:5: every captured frame logs `gst_v4l2_buffer_pool_copy_buffer <pool0:src> copy video frame` followed by `gst_video_frame_copy_plane` (plane 0 and 1, 1920 x 1080/540). fakesink offers no buffer pool or dmabuf, so the decoder copies each NM12 frame out of the MFC's mmap'd (CMA, uncached) buffer into system memory with the CPU; ~3 MB per frame read from uncached memory is the 30 fps ceiling.
- Same file into `fpsdisplaysink video-sink=waylandsink sync=false` (dmabuf to phoc): ZERO "copy video frame" lines, 1213 frames in 6.6 s (~183 fps decode rate, the sink drops frames because sync=false), no errors.
Conclusion: not an MFC, driver or kernel problem. fakesink is a bad benchmark sink for v4l2 decoders here; use a dmabuf-capable sink (waylandsink) or count MFC interrupts. Consistent with ffmpeg's 147 fps (EVIDENCE 198-201) and Epiphany's clean playback. The memory is uncached for userspace, so any consumer that maps frames with the CPU will be slow (e.g. mpv's `--hwdec=v4l2m2m-copy`, EVIDENCE 207).

## 217. YouTube on r22 + Phosh glitches traced to GNOME Software's GL renderer (2026-11-30)
YouTube in Epiphany on r22 (Jimmy's Stats for nerds readings): two music videos, 1080p24 VP9 + opus, 0 dropped in every sample (2021 / 905 / 209 / 747 frames). The MFC interrupt counter went 8773 -> 15512 over the first session (+6739) and ran at 26-28 irq/s (about 1 per frame) in the second one, rx ~255 kB/s (~2 Mbps), CPU ~32 %, GPU stays at 962 MHz (the local-file test of EVIDENCE 207 was ~7 % CPU, GPU 343 MHz: YouTube's page/player adds the load). My first logger (130 s) ended before Jimmy started the video: the zero interrupts there were a timing mismatch, not DNS. Not measured: a real 1080p60 stream (the videos played were 24-30 fps). The plain-DNS tampering of the home network (EVIDENCE 116) shows only in manual lookups; Epiphany loaded YouTube fine.
Glitch A (swipe-up content not drawn) and B (app store scroll tearing/missing content), Jimmy's report: kernel log `panfrost ... js fault, status=INSTR_INVALID_ENC` (117 before the test, in bursts; the job head addresses repeat inside a burst = the same shader). /tmp/gfx.sh logged once a second: new faults + processes holding /dev/dri/renderD128. Before opening Software: only `phoc` (compositing on the GPU, WLR_RENDERER=gles2) and 0 faults. At 20:20:46 `gnome-software` opens the render node: 8 faults in 6 s; scrolling the app store at 20:21:00-20:21:24: ~260 faults, 40-70 per second. Same fault class as Firefox's own GL (EVIDENCE 123/125).
Fix tested on the phone (no flash): kill gnome-software and start it with `GSK_RENDERER=cairo` (it no longer opens the render node, phoc stays the only GPU client): 0 faults and Jimmy: "IT WORKS" (scrolling clean). Not found yet: why that shader is invalid (Mesa 26.3.1 Midgard compiler or GL state); a Mesa bug report needs the failing shader (`PAN_MESA_DEBUG=trace,sync`).
Packaging (committed, NOT built, NOT flashed): device package 3-r23 installs /usr/share/a5y17lte/xdg/applications/org.gnome.Software.desktop (Exec=env GSK_RENDERER=cairo gnome-software, DBusActivatable=false, so the env is not bypassed) and /usr/share/a5y17lte/xdg/dbus-1/services/org.gnome.Software.service (the D-Bus-started background service runs with the same env; relies on a5-phosh-session putting that dir first in XDG_DATA_DIRS, which D-Bus activation also uses). Untested: that the session bus really reads the override dir. To verify after the flash with `ls -l /proc/<pid>/fd | grep renderD128` for gnome-software (empty = cairo). Glitch A (swipe-up) was not separately traced: only gnome-software appeared as a GPU client in the log, so whether it was the same cause is unconfirmed.

### 217 addendum: the cause is every GTK4 GL client; fix moved into the session (2026-11-30)
- Settings (gnome-control-center) faults the Mali exactly like Software: 23 `INSTR_INVALID_ENC` in its first minute, and Jimmy saw the About page glitch (Glitch A). So it is the GskGLRenderer of GTK4 clients, not one app.
- Test pitfalls (cost five rounds): `gnome-control-center --gapplication-service` exits when idle, and Phosh opens Settings through D-Bus activation, which starts a NEW process without my env; a window started by hand was a second process while the visible window belonged to the D-Bus-started primary instance (3 render-node fds, faults). Over ssh `XDG_CURRENT_DESKTOP=Phosh:GNOME` is needed or Settings exits ("only supported under GNOME"). Kill by PID, never `pkill -f`.
- What worked: `dbus-update-activation-environment GSK_RENDERER=cairo` on the session bus (bus address from /proc/<phosh>/environ), then Settings opened from the app grid: owner process had GSK_RENDERER=cairo, 0 render-node fds, 0 faults in 22 s, and Jimmy: "ITS FIXED".
- Packaging, replaces the per-app Software files (removed again): a5-phosh-session (device package 3-r23) sets `GSK_RENDERER=cairo` in the gles2 branch (session.conf can override, `ngl` to retry GL); phoc stays on the GPU. Not built/flashed. Open: effect on Epiphany (WebKitGTK composites with GL; its YouTube path must be re-measured with the cairo session; if it suffers, give Epiphany its own launcher without the variable).

## 218. Epiphany under the cairo session, and the Mali INSTR_INVALID_ENC faults as their own open item (2026-11-30)
- Epiphany, no GSK_RENDERER (as in the earlier clean readings): 53 s of playback, 26.5 MFC irq/s, CPU 43 % busy, ~195 kB/s; in that run the kernel logged bursts of 47-50 `INSTR_INVALID_ENC` faults per second (20:32:53, 20:33:35-20:33:54) with only epiphany/WebKitWebProcess/phoc holding the render node. So Epiphany's own GL also faults the Mali, and the earlier "clean" YouTube readings had these faults running in the background (decode itself is on the MFC and unaffected). A second plain run (20:40, 41 s active, 26 irq/s, CPU 31 %) logged 0 faults; so the faults are intermittent in Epiphany (page/UI dependent), not tied to the video.
- Epiphany started by hand with `GSK_RENDERER=cairo`: Jimmy: the YouTube player is unresponsive (taps on play/controls do nothing). Caveat: one run, and WebKit also keeps the render node (3 fds), so this is a regression report, not an isolated proof. A plain relaunch afterwards plays normally (the 20:40 run above).
- Why Epiphany did not inherit cairo in the first run: the shell-started Epiphany only had the session environment; the `dbus-update-activation-environment` of EVIDENCE 217 reaches only D-Bus-activated apps (Settings, Software).
- Decision (Jimmy): two-track fix in device package 3-r23 (not built): a5-phosh-session exports GSK_RENDERER=cairo (all GTK4 clients: Settings, Software), plus a launcher override /usr/share/a5y17lte/xdg/applications/org.gnome.Epiphany.desktop with `Exec=env -u GSK_RENDERER epiphany ...` (also for the new-window and incognito actions; the file has no DBusActivatable key, so Exec is honoured).
- OPEN, to investigate properly later (do not lose): the faults themselves. Facts so far: status always INSTR_INVALID_ENC, js=0; `head=tail` addresses repeat inside a burst (same shader); Mesa 26.3.1 Panfrost on a Mali-T830 (Midgard); sources: GTK4 GskGLRenderer clients, Firefox's GL, Epiphany/WebKit; phoc and gnome-calculator never fault. Plan: (1) capture the failing shader (`PAN_MESA_DEBUG=trace,sync` or `MESA_SHADER_CACHE_DISABLE=1` to rule out a corrupt on-disk shader cache; ~/.cache/mesa_shader_cache), (2) test other Mesa versions/feature flags, (3) look for upstream Panfrost/Midgard reports of INSTR_INVALID_ENC, (4) check whether the shader binary memory is coherent (cache maintenance on the CPU-written code BO).

## 219. Camera: fresh frame check on m24b + r22 (2026-11-30)
Phone: m24b + rootfs r22 (the Megapixels config samsung,a5y17lte.conf is in the image; v4l-utils is not). mainline/tools/csis-capture-test.py (3 buffers, pushed to /tmp, root): /dev/video0 (rear, 2312x1732 BG10): frame 1/2 touched 9,003,008 B, black-level fraction 0.81, top value 64 (1.6 M), 65, 60, 63, 67: unchanged from EVIDENCE 167/170. /dev/video1 (front): fraction 1.00, 64/65/63 only: unchanged. Both cameras still deliver black pedestal frames; the camera state of EVIDENCE 184 is intact on the new kernel and rootfs. Step 3 (re-read the vendor sensor code) needs the vendor tree, which lives under ~/hadk (standing rule: never touch it): waiting for Jimmy's OK or a Timeshift path.

## 220. Rootfs r23 (device package 3-r23) built, flashed, verified (2026-11-30)
Build: `./build-pmos.sh` (sudo cached), image build/pmos/samsung-a5y17lte-root.img, 2394947584 B, sha256 99434ba2ccaf62a9cd2e794176c3b2c6ee2e2d82a1550d1015bc34ca34c0fdbc (copy ~/a5-reflash/samsung-a5y17lte-root-r23.img, in SHA256SUMS; supersedes r22 e9d5d614...). Checked in the image with debugfs before the flash: a5-phosh-session has `GSK_RENDERER=cairo` (gles2 branch), org.gnome.Epiphany.desktop override has `Exec=env -u GSK_RENDERER epiphany` (also the new-window and incognito actions), the MFC firmware, a5y17lte-charge in the default runlevel.
Flash (Jimmy: "build r23 and flash", then "twrp up"): reflash-mainline.sh check (TWRP, partition sizes, hashes) then system, with BOOT_IMG = m24b (6ed8cc7e...fc87e8, not rewritten) and SYS_IMG = r23; three pieces, whole-image read-back = 99434ba2...c0fdbc, exit 0. Battery 56 % before. Reboot from TWRP into the system, then `ext4-grow / 1241088` (548274 -> 1241088 blocks, 4.5G, 2.5G free; the binary is not in the image, pushed from build/ext4-grow-aarch64 over ssh to /tmp).
Cold boot (kernel 7.2.0-a5y17lte, 1 min uptime): a5y17lte-mfc, -charge, -thermal, -cpufreq, -keyled, -usbnet, -btfw and greetd all started; hide_nv21 = 0; charger input limit 500000 on the PC port; phoc and phosh have GSK_RENDERER=cairo; XDG_DATA_DIRS starts with /usr/share/a5y17lte/xdg; 0 js faults at that point.
Epiphany from the app grid on r23: epiphany and all WebKit processes have NO GSK_RENDERER (the launcher override works). YouTube 1080p24 VP9: Jimmy's Stats for nerds 0 dropped of 1800 frames; during the sample MFC 24 irq/s, CPU 31 % busy, 0 new faults in the 20 s window (the counter was at 37 since boot: they come from page/UI activity earlier in the session, still the open item of EVIDENCE 218).
Settings from the app grid: the D-Bus-started gnome-control-center has GSK_RENDERER=cairo, 0 render-node fds, no new faults; Settings -> About scrolls and swipes cleanly (Jimmy: "About is clean"). Glitch A and Glitch B (GNOME Software scroll, EVIDENCE 217) are fixed on the packaged image. The first reading of Glitch B after r23 was not repeated separately; it rests on the cairo test of EVIDENCE 217 and the same session setting.
Not done on this rootfs: Wi-Fi password, wallpaper, store catalogue; the fault investigation (218); the camera (219).

## 221. RAM survey and the 372 MiB framebuffer carve-out, READ-ONLY (2026-11-30, Jimmy: "look into it, read-only first")
RAM: the kernel sees all 3072 MiB (`Memory: 2372816K/3145728K available`, MemTotal 2593272 kB = 2533 MiB). The rest: nomap carve-outs ~462 MiB (framebuffer@67000000 372 MiB = 0x67000000-0x7e3fffff, video-scaler@80000000 60 MiB, secure-dram@7e400000 28 MiB, tima 2 MiB, sboot-reset 128 KiB, extra-info 4 KiB) and CMA 208 MiB (64 MiB linux,cma + 144 MiB mfc pool, reusable by normal pages). Running r23 + Epiphany: used 517 MB, buff/cache 661 MB, free 1355 MB, available 1600 MB, CMA free 175 MB, swap 3.8 GB (2 MB used).
Map of the 372 MiB with mainline/tools/fbscan.py (read-only /dev/mem, per MiB: pages not all zero), as root on the phone:
- 0x67000000-0x67800000 (8 MiB): our/S-Boot framebuffer (ARGB, alpha 0xff in 100 % of the words).
- 0x67800000-0x68000000: zero/partial; a page near 0x67c00000 holds terminfo strings (stale data, see below). The vendor DT comment (our DT line 293) puts S-Boot's `dram_init` marker at 0x67FFF000: keep the first 16 MiB.
- 0x68000000-0x6f000000 (112 MiB) all ZERO = the vendor `modem_if` region (Shannon CP; no modem driver, the CP is never loaded).
- 0x6f000000-0x6fd00000 (13 MiB): a few non-zero pages; 0x6fd00000-0x78000000 (131 MiB) all ZERO (vendor gnss_if at 0x70000000 and neighbours).
- 0x78000000-0x7e000000 (96 MiB): mostly non-zero. The content is NOT hardware state: strings found there are Alpine/GTK/terminfo/printer-dialog text and `appstream.alpinelinux.org` URLs, i.e. file data of a previous OS run. /proc/iomem shows 67000000-83bfffff as `reserved`, so this Linux never touches it. Most likely stale page cache of the TWRP session before this boot (TWRP's 3.18 kernel used that range as normal RAM during the 11-minute read-back of SYSTEM); DRAM is not cleared on a warm reboot. If so, the Samsung TWRP kernel runs fine with these 372 MiB as plain RAM.
- 0x7e000000-0x7e400000 zero; 0x7e400000+ is secure DRAM (never read).
In the sources: DECON driver (patch 0011) reads the scan-out address from IDMA_BASE_ADDR (S-Boot's 0x67000000), ioremap_wc()s one panel-sized buffer (1080 x 1920 x 4 = 8,294,400 B = 7.9 MiB) and never touches anything else of the range; only DT `reserved-memory` claims the range (`framebuffer@67000000` 0x17400000, no-map; vendor comment: boot framebuffer, dram_init 0x67FFF000, modem_if 0x68000000, gnss_if 0x70000000, /memreserve/ 0x70400000, gpu_crc/gpu_buffer/crypto/video_* up to 0x7C800000).
NOT answerable by reading: whether S-Boot's reset path uses part of the range (the EVIDENCE 29 hang came from DRAM writes at 0x48000000-0x48016000, found only by experiment). That needs a reboot test.
Constraint found: a RAM-only test of a changed DT is not possible on this chain (S-Boot loads the boot image from flash, no RAM boot path); the realistic test is a BOOT-only image next to m24b (TWRP and m24b stay as the fallback, SYSTEM untouched).
Proposed plan (NOT done, nothing built): m25a = m24b + `framebuffer@67000000` shrunk to 16 MiB (0x67000000-0x68000000), then in two stages: A) release 0x68000000-0x70000000 (modem_if, 128 MiB, observed zero, ~+128 MiB), test display, 10 `sudo reboot` cycles, a cold boot; B) release 0x70000000-0x7e400000 (~228 MiB) and repeat. Stop at the first display hang or reboot hang and go back to m24b. Gain at most ~356 MiB (2533 -> ~2890 MiB MemTotal). The secure-dram and video-scaler regions stay reserved.

## 222. Camera: vendor sensor driver re-read, matched; m25a stage A built, NOT flashed; v4l-utils into the package (2026-11-30)
Vendor re-read (Jimmy OK'd: "read-only vendor access ... nothing copied"; Lineage kernel tree universal7880, files fimc-is-cis-3p8.c/.h, -setA.h/-setB.h, fimc-is-cis.c and exynos7880-a5y17lte_common.dtsi; vendor driver indicates the following, all matched by our driver (patches 0044/0049/0051/0052) and DT:
- Order: power (reset low, 2.8 V AVDD, core 1.0 V rear / 1.2 V front, 1.8 V VDDIO, reset high, MCLK pad to function) -> `sensor_cis_check_rev` (one read of 0x0002; NO OTP step in the sensor driver, the OTP/EEPROM cal data is read by the fimc-is ROM code and used by the ISP) -> `cis_init` (no register writes) -> `set_global_setting` (0xFCFC=0x4000, 0x6010=1 ARM start, 3 ms, then the global table: our s5k3p8_{a,b}_global) -> `mode_change` (setfile table, then for the PDAF rear sensor: 0x3059 = 0, 0x6028/0x602A/0x6F12 = 0x2000/0x19E0/0x0001 "tail mode disable", 0x30E2 = 0, 0x0B0E = 0 "BPC disable") -> `stream_on` (hold off 0x0104 = 0, reads of the PLL registers, 0x6028 = 0x4000, 0x0100 = 0x0100).
- DT (rear 3p8_pdaf@0x5A: gpio_reset gpd3-5, core_en gpd5-4 "CAM_1P0_EN", avdd_en gpd4-0 "CAM_2P8_A_EN", af_en gpd4-4; front 3p8@0x20: reset gpd4-6, core_en gpd5-0 "VTCAM_1P2_EN", avdd_en gpd3-7; mclk gpe0-0/1, pinctrl pin0 idle / pin1 mclk input / pin2 mclk function) equals our DT (reset GPIOs, rails 1.0 V rear / 1.2 V front, 2.8 V, ldo7 = VDDIO_1.8V_CAM; the DTB of m25a was checked with dtc).
- The vendor sensor code has no test-pattern, OTP-load or sensor-side calibration step that we skip, and no test-pattern register at all (our 0x0600 writes are a guess from the register map, so "test pattern ignored" is weaker evidence than "gain/exposure ignored").
Conclusion: nothing in the vendor sensor driver or DT is missing from ours. Next experiment as agreed: Lineage firmware-memory dump (indirect memory behind 0x6028/0x602A/0x6F12, read path 0x602C/0x602E) compared with ours; needs another Lineage round trip (not tonight). Fresh frames on m24b + r22 (EVIDENCE 219) are the baseline: flat black pedestal 64 +- 1.5.
m25a stage A (framebuffer carve-out experiment of EVIDENCE 221): built from branch `m25a-fb-shrink` (commit on top of main 20738ec): DT `framebuffer@67000000` = 0x67000000 + 16 MiB, new `vendor-carveouts@70000000` = 228 MiB (0x70000000-0x7e400000, no-map, the stage-B range), so only 0x68000000-0x70000000 (128 MiB, the vendor modem_if) returns to Linux. `DECON=1 MILESTONE=m25a ./build-mainline.sh`: out/a5y17lte-mainline-m25a-boot.img, sha256 2a8081b7e1282cc248fb4dec74d008b1a0df4c838d7e38296092110e94387990 (17119248 B), copy ~/a5-reflash (in SHA256SUMS). NOT flashed, not tested: Jimmy wants a fresh-head session for it. Test plan: BOOT only (reflash-mainline.sh boot with BOOT_IMG/BOOT_SHA), expect MemTotal ~ +128 MiB, display OK, 10x `sudo reboot`, one cold boot; any hang -> TWRP, flash m24b (6ed8cc7e...fc87e8) back; only then stage B. The branch is not merged into main (main still has the 372 MiB carve-out).
Device package 3-r24 (APKBUILD pkgrel 24, NOT built): v4l-utils added to depends (the Megapixels config samsung,a5y17lte.conf was already in the package since 3-r18 and is in r22/r23).

### 222 addendum: what the existing Lineage camera dumps already contain (searched 2026-11-30, Jimmy: "check the repo before another Lineage trip")
Searched mainline/lineage-dump/ (camera-power-dmesg.txt, regulators-idle/-camera-open.txt, pinconf-139b0000.txt, front/{buses,eeprom-heads,power-sequence-dmesg,regulators-front-open}.txt, flash/, sensors/, sensor-{rear,front}-lineage.txt, sensor-{rear,front}-lineage-full.txt, diffs against Nura) for 0x6028/0x602A/0x602C/0x602E/0x6F12 and any "firmware/indirect memory" dump: NO indirect-memory (firmware/SRAM window) dump exists. What exists:
- sensor-*-lineage-full.txt: direct registers 0x0000-0x0FFF, 0x3000-0x3FFF, 0xF000-0xF7FF (640 lines x 16 B) while streaming on Lineage (EVIDENCE 183 diffed them against Nura: 28 bytes differ on the rear, mode/AE only).
- sensor-*-lineage.txt (83 lines): the low block plus the window registers 0x6000-0x603F; on the rear Lineage reads 0x6028 = 0x4000 and 0x602A = 0x162E (the window pointers the vendor firmware/driver left behind; the Nura side of 0x6000-0x603F was not captured, so this is not compared).
- Power-up/regulator/pin-config captures (camera-power-dmesg, regulators-*, pinconf, front/power-sequence), the two EEPROM heads (front/eeprom-heads.txt), flash LED baseline/torch.
- Not capturable on Lineage: the CSIS/ISP receiver registers (no /dev/mem).
So the firmware-memory comparison has not been done, and it is not in the repo. But note: Lineage writes exactly the vendor tables we copied into our driver (s5k3p8_{a,b}_global = sensor_3p8_{pdaf_}global, same mode tables), so the sensor SRAM on Lineage should contain what our driver writes. A cheaper check that needs NO Lineage trip: on Nura, read back every word the global table wrote (0x6028/0x602A + 0x6F12 reads, path 0x602C/0x602E) and compare with the table; if all match the firmware memory is what the vendor loads. Only if that is clean AND the output stays black is a Lineage-side dump (its extra, firmware-generated state) worth the round trip. Also uncompared: Nura's 0x6000-0x603F window registers.

## 223. S5K3P8 firmware memory read back on Nura: it equals the vendor table (2026-11-30, read-only)
Tools: mainline/tools/s5k3p8-fwverify-genruns.py (parses s5k3p8_{a,b}_global out of patch 0044 into write runs; the model: 0x6028 = page, 0x602A = start address, each 0x6F12 write one word, address +2) and mainline/tools/s5k3p8-fwverify.py (pushed to /tmp with the runs file, run as root on the phone: starts the CSIS capture stream so the driver powers and programs the sensor, then reads every word back through the read path 0x602C = page, 0x602E = address, 0x6F12 (one i2ctransfer with repeated start per word), compares, reads the table's direct registers and the window registers 0x6000-0x603F; stops the stream). Nothing is written to the sensor or the eMMC.
Result on m24b + r23:
- Rear (/dev/video0, i2c-6 0x2d, table b = PDAF): indirect words 160/160 match, 0 mismatches, 0 unreadable. Front (/dev/video1, i2c-8 0x10, table a): 161/161 match.
- Direct registers of the same tables (30 per sensor): 27 (rear) / 26 (front) equal what was written; the 3 that differ are firmware-updated, and Lineage reads the SAME final values in sensor-*-lineage-full.txt: 0xF496 wrote 0x48, reads 0x45 (Lineage 0x45); 0xF470 wrote 0x08, reads 0x10 (Lineage 0x10); 0x6218 wrote 0x7150, reads 0x0100 (control register, not in the Lineage dump).
- Window registers 0x6000-0x603F on Nura: 0x6028 = 0x2000 (last window page the driver wrote; Lineage has 0x4000 after the vendor stream-on), 0x602A = 0x162E (same as Lineage), 0x602C/0x602E = my read pointers; the first 0x10 bytes (00 85 ... 04 19 40) equal Lineage's.
Conclusion: the sensor's firmware memory holds exactly the vendor global table, the firmware-updated registers equal Lineage's, and the direct registers equal Lineage's (EVIDENCE 183): the sensor side is the same as under Lineage in every readable way. The black frames are therefore not a sensor firmware/register/power-sequence difference. No Lineage trip is needed for this question. Left (all on the receive/ISP side or analog): the CSIS/ISP receiver programming that Lineage's fimc-is firmware does (not readable on Lineage without /dev/mem; the vendor source hadk/.../fimc-is2 is the reference), the one unexplained direct-register difference (front 0xF40E-0xF413: Lineage 0 x6, Nura 00 01 00 01 00 01, EVIDENCE 183), the vendor's BNS (`is_bns = <1>`, `use_ssvc1_internal` in the sensor DT nodes) and virtual-channel set-up (rear internal_vc VC_TAIL_MODE_PDAF), and a physical/analogue cause. Next candidate: read the vendor fimc-is2 CSIS driver and ISP-side set-up (BNS, DMA/VC config) against our CSIS driver.

## 224. Vendor CSIS/ISP receiver set-up read against ours: matched; nothing found (2026-11-30, read-only, Jimmy OK, nothing copied)
Source: Lineage kernel universal7880, drivers/media/platform/exynos/fimc-is2/{sensor/csi2/fimc-is-hw-csi-v4_0.c (built for CONFIG_CSIS_V4_0 and V4_1, the A5's ischain selects V4_1), fimc-is-device-csi.c/_csi_v2.c, sensor/module_framework/modules/fimc-is-device-module-3p8.c}. Vendor driver indicates:
- Lane/PHY: 4 data lanes, HS settle 32 for every 3P8 mode (FIMC_IS_SENSOR_CFG(..., settle 32, ..., CSI_DATA_LANES_4)); deskew + slave byte clock only above 1.5 Gbps; B/S D-PHY ctrl registers not set for this speed. Ours: CSIS_DEF_HS_SETTLE = 32, DAT_EN 0xf (patch 0047). Equal. (The S4S byte clock bit 21 and the PHY_2 select we added are needed on our side for the front CSIS and are in the vendor fimc-is-hw-chain, EVIDENCE 167.)
- Format: SBGGR10, bit width 10; DMA 2-D with the PACK12 bit for SBGGR10/12 (csi_hw_s_config_dma); VCs: VC0 RAW10 image, VC1 RAW10, VC2 user data (PDAF tail on the rear), module->mode = CSI_MODE_VC_DT (interleave by VC + data type), ISP_CONFIG per channel (virtual channel, dataformat, DOUBLE_CMPNT), ISP_RESOL per channel. Ours: single channel 0, pack12 selectable, resolution knobs; interleave and the VC1/VC2 channels are not configured (the front sensor sends one VC; the rear's second VC is the PDAF tail we do not read).
- PHY tuning: `csi_hw_phy_otp_config()` applies chip OTP tune bits to the CSIS PHY registers, only with CONFIG_EXYNOS_OTP; that option is NOT in the halium/droidian/hybris a5y17lte defconfigs (the Lineage defconfig itself is not in this tree), so it is probably not applied on this phone either.
- No receiver-side step exists that would turn real sensor pixels into a constant 64 pedestal: with the right frame size and no CSIS errors on the front, the receiver gets a full-size RAW10 stream whose content is black.
Taken with EVIDENCE 183/223 (direct registers, firmware memory and power sequence equal Lineage's) every digital and sequencing item that can be compared is now matched, on both sensors. What is NOT excluded: (a) the one unexplained front register difference (0xF40E-0xF413: Lineage 0 x6, Nura 00 01 00 01 00 01), (b) the actual rail voltages at the sensor (PMIC LDO10, the 1.0/1.2 V and 2.8 V enables are GPIO-switched fixed regulators; nothing measures them), (c) a hardware fault of the unit's sensors/flex (not likely for two sensors), (d) the vendor ISP firmware doing something per frame (it controls exposure/gain/frame length every frame through the group-param-hold registers; ours never changes them after the first setting).
Next experiments, cheapest first: write 0xF40E-0xF413 to Lineage's values on Nura and look at the frame; replay the vendor per-frame sequence (0x0104 hold, exposure/gain/frame length, release) around a stream start; compare PMIC LDO registers (all 35) between the Lineage camera-open dump and Nura during streaming; a Lineage-side capture only if all of that fails.

## 225. Experiment 1: front 0xF40E-0xF413 set to Lineage's values: no change (2026-11-30)
The only unexplained direct-register difference of EVIDENCE 183/224 (front sensor, 0xF40E-0xF413: Lineage 00 00 00 00 00 00, Nura 00 01 00 01 00 01). On m24b + r23, front (/dev/video1, i2c-8 0x10), while streaming: read before = 00 01 00 01 00 01; wrote 0xF40E = 0xF410 = 0xF412 = 0x0000 through csis-capture-test.py (I2CBUS/I2CW, 3 writes all acknowledged) and through mainline/tools/s5k3p8-f40e-test.py (read back right after and 1 s later: 00 00 00 00 00 00, so the values stick and are not rewritten by the firmware). Frames (4 buffers): still 100 % black pedestal, values 64/65/63/66 (top 64 = 2.1 M, 65 = 1.0 M, 63 = 0.6 M), same size and noise as before. NEGATIVE: that register block is not the cause. Remaining from EVIDENCE 224: vendor per-frame sequence (hold, exposure/gain/frame length, release) around stream start; PMIC LDO registers compared with Lineage's camera-open state; rail voltages; a Lineage-side capture last.

## 226. CAMERA: the "black frames" were a test artefact; the front camera delivers a real image (2026-11-30)
Experiment 2 (per-frame sequence, Jimmy: "try the per-frame sequence"), m24b + r23, front sensor (/dev/video1, i2c-8 0x10), tools mainline/tools/s5k3p8-{capture-hold,exposure-sweep,testpattern-test}.py (the fwverify stream harness + DQBUF statistics) and raw10-to-png.py.
- Writing, once per frame and in the vendor order, 0x0104 = 1 (hold), coarse integration 0x0202 and 0x021E, frame length 0x0340 = 0x0e3b, analogue gain 0x0204, digital gain 0x020E, 0x0104 = 0 made the mean pixel level change. Exposure/gain sweep (digital gain 1x, mean of 4 frames): analogue 0x20 (1x): coarse 0x010 64.0, 0x200 64.3, 0x800 65.2, 0xe00 65.7; analogue 0x200 (16x): 64.4, 68.2, 79.6, 91.9: monotonic with exposure and gain.
- The new value appears 3-4 frames AFTER the write (steps of 4 frames in every series). All earlier captures (EVIDENCE 165/167/170: nbuf = 3, writes after STREAMON, then stop) ended before the first change reached the output and at the default exposure; that is why gain, exposure and test pattern looked ignored and the data looked "independent of the sensor".
- Test pattern: 0x0602-0x0608 = 0x02c0 and 0x0600 = 1 (hold toggled): 3 frames at 64.2 then solid 704.0 (= 0x2c0) from frame 4; 0x0600 = 2: 512.0; 0x0600 = 0: back to 64.2. So 0x0600 IS the test pattern register, and the whole path (sensor, MIPI, D-PHY, CSIS, DMA, SysMMU bypass, V4L2) carries real values bit-exactly.
- Real image: coarse 0xe00, analogue 0x200 (16x), digital 1x, 14 frames, 14th frame saved: min 40, max 861, mean 90.3; converted with raw10-to-png.py (4x4 block average, contrast stretch): mainline/camera/front-first-image-2026-11-30.png shows a ceiling with a bright lamp on the left, a dark light fitting at the bottom right and a dark mark: a real, sharp, focused picture of the room. The default frames only looked black because 1x gain with coarse 0x200 in that light is close to the 64 pedestal.
- Rear (/dev/video0, i2c-6 0x2d, same settings): mean 153, wide value range (0..1023) but the picture is noise in horizontal bands (mainline/camera/rear-banded-2026-11-30.png): the known rear geometry problem (setfile B, 4624-wide PDAF stream with the tail virtual channel versus a 2312x1732 receiver, 60 surplus lines per frame, EVIDENCE 165/167). Not fixed; it is a mode/geometry issue now, not a dead sensor.
Consequences: EVIDENCE 183/223/224 (sensor and receiver match Lineage) stay valid; the sensor was never broken. Open: (1) the V4L2 exposure/gain controls of the driver (patch 0052) write the registers, but a capture app must account for the 4-frame delay and the default exposure/gain are far too low (set e.g. exposure 0x0e00 and gain 0x200 in a dim room); (2) auto exposure/white balance/demosaic for a usable preview (Megapixels does this in software); (3) the rear: use a 2312x1732 binned mode (setfile A table) or configure the receiver for 4624x3466 plus the PDAF VC; (4) the hold register: the driver's stream start never toggles 0x0104 (the writes may latch only on the hold release, to be checked); (5) the "sensors output black" statements of EVIDENCE 167/169/170/184 are superseded by this entry.

## 227. Megapixels on the phone: libmegapixels works, the app aborts on the buffer payload; patch 0062 and m24c built, NOT flashed (2026-11-30)
Jimmy: "push ca3f825 and try the Megapixels capture". Phone m24b + r23 (v4l-utils hand-installed with `apk add`, same as device package 3-r24).
- libmegapixels with our config (samsung,a5y17lte.conf, 2312x1732 BG10, entities s5k3p8 6-002d/8-0010 and 14420000/14460000.csis) loads: `megapixels-findconfig` finds 2 cameras; `megapixels-sensorprofile` reads the driver's controls: exposure 1..3600 (default 512), analogue gain 32..512 (default 32); v4l2-ctl on /dev/v4l-subdev3 (front sensor): exposure, analogue_gain, digital_gain 256..4096, link_frequency 364 MHz, pixel_rate 291.2 MHz.
- `megapixels-getframe -c 1 -n 14 -o /tmp/mp-front.raw` after `v4l2-ctl -d /dev/v4l-subdev3 --set-ctrl exposure=3600,analogue_gain=512` stored the 14th frame (2312x1732 BG10, stride 4624): mean 90.5, min 42, max 823; converted: the same real ceiling/lamp scene as EVIDENCE 226 (controls persist across stream sessions, the libmegapixels media pipeline and the driver's V4L2 controls work).
- The Megapixels APP exits at start-up: `Assertion failed: bytesused == (libmegapixels_mode_width_to_bytes(format, width) + libmegapixels_mode_width_to_padding(format, width)) * height (src/camera.c: mp_camera_capture_buffer: 400)`. Cause in our CSIS driver (patch 0047): every completed buffer gets payload = sizeimage (8,515,584 B incl. the 1/16 + 4 KiB DMA margin for the rear PDAF surplus) instead of the frame size 4624 x 1732 = 8,008,768 B. Fix = patch 0062 (upstream/linux branch a5y17lte commit efa545ff8, mainline/patches/0062-media-exynos7880-csis-report-the-real-frame-size-as-.patch): payload = bytesperline * height in buf_prepare and at frame end; allocation size and DMA margin unchanged; checkpatch clean except the Signed-off-by (Jimmy's to add); `Assisted-by` trailer. Kernel package APKBUILD: patch added, pkgrel 19.
- Separate, not yet investigated: launched with the session's GSK_RENDERER=cairo the app also logged `No EGL configuration available` (GtkGLArea of the preview); launched without GSK_RENDERER that line did not appear. The preview GL path may also hit the Mali INSTR_INVALID_ENC faults (EVIDENCE 218); Megapixels needs a launcher decision like Epiphany's once it runs.
- m24c = m24b + 0062: `DECON=1 MILESTONE=m24c ./build-mainline.sh`, out/a5y17lte-mainline-m24c-boot.img, sha256 8b37198b2246b4b4e2f9370958284307740357e846dbb1b3945e384e78d4d506 (17119248 B), copy ~/a5-reflash (SHA256SUMS). NOT flashed (a BOOT write needs Jimmy's OK), untested. After the flash the check is: Megapixels starts, shows a preview, takes a photo; then exposure/gain handling for the 4-frame delay (Megapixels adjusts exposure itself in software).

## 228. m24c on the phone: Megapixels needs an exact buffer length; the rear banding is the PDAF tail; m24d built, NOT flashed (2026-11-30)
- m24c flashed (Jimmy: "push 674d9da and flash m24c"; TWRP, battery 65 %, reflash-mainline.sh check + boot, read-back 8b37198b...4d506), booted: kernel 7.2.0-a5y17lte, a5y17lte-mfc/charge/greetd started, hide_nv21 = 0, /dev/video0-3 and v4l-subdev0-3 present, both sensors and CSIS bound (the ISP SysMMU bypass is done by the CSIS driver itself; the MFC SysMMU by the a5y17lte-mfc service).
- Megapixels launcher: me.gapixels.Megapixels.desktop (`Exec=megapixels`). Override in device package 3-r24 (/usr/share/a5y17lte/xdg/applications/me.gapixels.Megapixels.desktop, `Exec=env -u GSK_RENDERER megapixels`) and hand-installed on the phone in ~/.local/share/applications; started that way the "No EGL configuration available" line did not appear.
- With 0062 (payload = frame size) the app passed its first assertion and stopped at the next one: `bytesused == camera->buffers[buf.index].length (camera.c:403)`: libmegapixels needs payload, mapped buffer length and bytesperline * height all equal, so the DMA margin in sizeimage cannot stay.
- Why the margin existed: the rear stream was longer than the image. Test on m24c, rear (/dev/video0, i2c-6 0x2d), stream running, then the vendor "PDAF/TAIL/BPC disable" sequence (0xFCFC = 0x4000, 0x3059 = 0 (8 bit), 0x6028/0x602A/0x6F12 = 0x2000/0x19E0/0x0001, 0x30E2 = 0, 0x0B0E = 0 (8 bit)) written after frame 6: frames 1-9 noise (mean ~118, banded), from frame 10 (the 3-4 frame delay) a clean pedestal (mean 64.0, values 64/63 only). So the rear "banded garbage" of EVIDENCE 165/167/226 is the PDAF tail data in the picture and the vendor sequence removes it; our sensor driver skipped that step (it is applied by the vendor mode_change() for use_pdaf sensors, EVIDENCE 222).
- The DMA extent measure (0xAA pre-filled buffers) is unreliable here: even the front stream, which is exactly one frame, shows non-pattern bytes up to the end of 9 MB / 14 MB buffers (a few stray words, cap.py counted only ~8,011,762 non-pattern bytes in a 9 MB buffer = frame + ~3 KB). So the claim "the trailer after the frame fits in the page slack" rests on that count (slack of the page-aligned 8,008,768-byte buffer = 3008 B) and is NOT proven; check after the flash that getframe/Megapixels frames are clean on both cameras and that the neighbouring memory is not corrupted (dmesg, no crashes over many captures).
- Kernel patches (upstream/linux a5y17lte, no Signed-off-by, `Assisted-by`; 0062 of the previous entry replaced): 0062 media: exynos7880-csis: size the capture buffers exactly to one frame (sizeimage = bytesperline * height, payload = sizeimage); 0063 media: i2c: s5k3p8: switch the PDAF tail and the BPC off on the rear sensor (the sequence above after the mode table when `samsung,pdaf`). Kernel package APKBUILD lists both (pkgrel 19).
- m24d = m24c's tree with the new 0062 + 0063: `DECON=1 MILESTONE=m24d ./build-mainline.sh`, out/a5y17lte-mainline-m24d-boot.img, sha256 5a80e3aba3bf62211c5165aca8ce589f89be3e526a3a0455fa78ccafd3ba2f34, copy ~/a5-reflash. NOT flashed. Phone now: m24c (the old 0062 only, Megapixels still aborts).

## 229. m24d on the phone: exact-size buffers pass, the rear camera works, FIRST COLOUR PHOTOS, Megapixels preview runs (2026-11-30)
m24d flashed (Jimmy: "push 1b291bf and flash m24d"; TWRP, battery 66 %, read-back 5a80e3ab...a2f34), booted ("usb up"): v4l2-ctl `Size Image: 8008768` (= 4624 x 1732, exact); hide_nv21 = 0; both sensors bound.
- `megapixels-getframe -c 0/-c 1 -n 14` (exposure 3600, analogue gain 512 on /dev/v4l-subdev1 and 3): both write 8,008,768-byte files (no surplus any more): rear mean 65.0 (min 30, max 123: dark, the rear was facing something dim), front mean 89.3 (the ceiling scene). The vendor PDAF tail disable (patch 0063) removed the rear banding: the rear frame is a normal picture.
- Stress: 25 x 2 getframe runs (6th frame each), 0 failures, no oops/BUG/slab/corruption lines in dmesg (the only "bug" grep hit is the ath10k "kconfig debug 0" line). The page-slack assumption of 0062 therefore held for 50 captures; not proven for all cases. Seen but not analysed: `s5p_mfc_release:1014: Power off failed` 56 times (first at 26 s uptime, repeated during the capture loop; probably libmegapixels/v4l2-ctl opening the MFC nodes).
- Colour photos (grab 14th frame at max exposure/gain, 2x2 BGGR bin to 1156 x 866, black 64, grey-world white balance, gamma 2.2: mainline/tools/raw10-bggr-to-ppm.py, JPEG via ImageMagick): rear = a mesh of bright dots (a string of lights on a chain structure) on a dark background; front = a person's head in front of a string of green and magenta lights. Real colours, sharp, noisy (16x gain). Both are the first sensor-captured pictures of this port. The original JPEGs are in ~/a5-camera on the PC (the front one shows a face and is NOT in git); mainline/camera/rear-first-colour-photo-2026-11-30.jpg is the rear one (800 px wide). The 180-degree rotation in the conversion was a guess; the front photo then still comes out sideways, i.e. the front frame needs 270 degrees clockwise (the config has Rotate 270 + Mirror for the front: consistent).
- Megapixels app (launcher without GSK_RENDERER): starts, logs `Initialized OpenGL ES 3.1`, shows a live preview of a scene (Jimmy: "preview shows a scene"), auto exposure runs (`Expose + 218`, `AE: way too dark`, `D/Gain - 512`). Problems: (1) the preview is upside-down on the rear camera (config Rotate 90: use 270 for the rear; front plausibly right), (2) the preview is heavily glitched and the kernel logs Mali `INSTR_INVALID_ENC` faults (58 in seconds, 1208 after the session), (3) the photo button did not produce a file: nothing under ~/Pictures (created by hand; it did not exist) and no capture/save line in the app log, no file > 100 kB written anywhere in 25 min, so the shutter press (made while the preview was glitching) did not reach a save; not diagnosed (video-mode postprocessor line `Found postprocessor script at .../movie.sh` in the log, possibly the app was in video mode, or the tap missed).
- Lead on the Mali faults: at start-up Megapixels logs `ERROR: Failed to choose spill node` before `Initialized OpenGL ES 3.1` (while compiling its debayer shader). That string is the Midgard compiler's register allocator in Mesa (Panfrost); a failed allocation followed by use of the broken binary would give exactly `INSTR_INVALID_ENC`. Seen for Megapixels only; Settings with GSK_RENDERER=ngl did not print it in 12 s (that run's fault count was lost to a shell redirect typo of mine: an unquoted `->` created ~/1208, removed). Next for EVIDENCE 218's investigation: capture the stderr of an app while it faults (Epiphany/WebKit, Software) and grep for the spill message; try the Mesa env switches that change the compiler path (e.g. MIDGARD/PAN_MESA_DEBUG options, shader cache off).
Status: CAMERA UNPARKED. Front and rear deliver real frames through V4L2 on mainline with the packaged config; the missing pieces are the app side (photo save, orientation, a preview that does not fault the GPU) and exposure/AE quality.

### 229 addendum: rear rotation fixed (2026-11-30)
The rear preview was upside-down with `Rotate: 90`; device package config a5y17lte-megapixels.conf now has `Rotate: 270` for the rear (hand-installed in /usr/share/megapixels/config/samsung,a5y17lte.conf on the phone, megapixels-configlint clean); Jimmy: "rear preview is upright now". The front keeps `Rotate: 270` + `Mirror: true` (the front frame needs 270 degrees clockwise, EVIDENCE 229); the front preview has not been checked by Jimmy yet.

## 230. Megapixels takes photos on the phone: burst, DNG, JPEG (2026-11-30)
Rear camera, photo mode, preview upright (7d4883b config), Jimmy pressed the shutter twice. The earlier "nothing saved" was my own doing in part: the post-processing is slow on this CPU (the capture is a burst of 11 DNGs, `postprocess.sh` runs `dcraw_emu +M -H 4 -o 1 -q 3 -T -fbdd 1 1.dng`, then exiftool; ~10-15 s per photo) and I had killed Megapixels (and with it the postprocess) minutes after the first press; the app log shows no capture line at all (it does not print them). Results in /home/user/Pictures: IMG20261130222015.dng (5,053,372 B, 10-bit packed 2312x1732) and .jpg (6,293,417 B, 1732 x 2312 portrait, upright), and a second pair IMG20261130222024 (jpg 6,346,057 B). Pulled with `ssh ... cat` to ~/a5-camera/megapixels/ on the PC (not in git: 6 MB each and the scene may contain people). The camera pipeline works end to end: preview, burst capture, DNG writer, dcraw demosaic, EXIF, JPEG.
Quality of that first JPEG: very noisy, strong red cast, fine horizontal line pattern (alternate-row structure), a few bright blobs on a dark pink background; the scene was dim (the app logged `AE: way too dark`, `D/Gain - 512`: analogue gain 16x) and the app limits exposure to 519 lines (`Exposure limit: 519`, we allow 3600), so it runs at max gain with a short exposure. Our own getframe + debayer of the same sensor at exposure 3600 / gain 512 was cleaner (grain only, correct colours with grey-world white balance), so the line pattern and the cast need a look: no white balance/colour calibration file (`Found calibration file at .config` points to a missing ~/.config/megapixels), the sensor's row-wise noise at 16x gain, and whether the DNG's black level (64) and Bayer pattern (BGGR) are written right. Not analysed yet.
Also seen: `MPCamera: VIDIOC_QBUF error 22, Invalid argument` repeating in the app log after the burst (the capture queue is re-queued after streaming stopped, probably harmless, to check) and the Mali `INSTR_INVALID_ENC` faults keep coming while the preview runs.
Next: retake in good light (the sensor needs light: at 1/30 s in a dim room the image is mostly gain), look at the line pattern with a bright scene, add a colour calibration (megapixels-sensorprofile writes one) and decide the exposure limit (the controls allow 3600 lines = 1/8 s).

## 231. Megapixels: crash cause, software GL, the raw format problem; patch 0064, CMA 128 MiB, patched Megapixels package; m24e built, NOT flashed (2026-11-30)
Jimmy's new goal for the night: the whole camera system (rear, front, flash, usable Megapixels UI, packaging), nothing else.
- 6 captures (3 "Christmas lights", 3 "white surface", rear, getframe at exposure/gain 300/32, 1000/64, 3000/128): the lights set is pure noise (median 65 over black 64, the camera saw nothing lit when it fired) and the "white" set shows the same perforated mesh with bright dots as the earlier rear shots (median 65-76, max 416 at 3000/128). Not usable for white balance; a flat, well-lit target is still needed. Files in ~/a5-camera/megapixels/ (raw + jpg, not in git).
- Exposure limit 519 lines is Megapixels' design: `exposure_limit = 0.01 / sec_per_line()` (10 ms at 30 fps over 1732 lines); beyond that its AE raises gain. The driver's 3600 lines is not the limit.
- Mali faults in Megapixels: `ERROR: Failed to choose spill node` at start-up (Midgard register allocation, debayer shader). Megapixels has `need_forced_swrender()` (sets LIBGL_ALWAYS_SOFTWARE=1 for a few device-tree compatibles: allwinner,sun50i-a64, purism,librem5, samsung,exynos4; ours is not in the list). Launcher override now `env -u GSK_RENDERER LIBGL_ALWAYS_SOFTWARE=1 MESA_LOADER_DRIVER_OVERRIDE=swrast megapixels` (hand-installed in ~/.local/share/applications and in the device package): Jimmy: "UI is visible, shutter button appeared, preview works (faint lines, no Mali glitches)"; no new js faults.
- Shutter crash with software GL: `Assertion failed: thumb (process_pipeline.c: process_image: 1410)`. process_image_for_preview() returns NULL (no thumbnail) when every preview output buffer is still referenced by the main thread, which happens when rendering is slow; process_image() then asserts. Fix = our patch pmos/megapixels/0001-process-pipeline-no-abort-when-the-thumbnail-is-missing.patch (grey 64x64 thumbnail instead of the abort), a local copy of Alpine's megapixels 2.1.0 APKBUILD with pkgrel 10 (wins over Alpine's -r0), built for aarch64 (`pmb build --arch aarch64 megapixels`; the first build without --arch made an x86_64 package) and wired into build-pmos.sh. Hand-installed on the phone (apk add --allow-untrusted): Jimmy pressed the shutter, Megapixels stayed up and saved IMG20261130223526.jpg / .dng (the burst + dcraw_emu + exiftool, ~10-15 s each).
- Image quality of those JPEGs: pink cast and horizontal row pattern. Cause: the DNG says BitsPerSample 10, StripByteCounts 5,005,480 (= 2312*1732*10/8, packed MIPI RAW10), but the frame we deliver is SBGGR10 16-bit words (8,008,768 B): libdng/Megapixels treat it as packed (libmegapixels' own comment: the 16 bit formats "seem broken"), the preview shader too (faint lines).
- Fix: deliver MIPI packed RAW10 (V4L2 SBGGR10P). Tested live on m24d with the debugfs knobs (`hres` = 2890, `isp_config_clr` = 0x4 = RAW8 data type) with the sensor solid test pattern 0x2c0: the packed frame (stride 2896 = ALIGN(2890, 16), 1732 rows) decodes to exactly 704 in every row sampled (the 16-bit words as packed would not). Patch 0064 (upstream/linux b78c0b28a-ish, mainline/patches/0064-media-exynos7880-csis-capture-MIPI-packed-RAW10-V4L2.patch): SBGGR10P is the default format (bytesperline ALIGN(w * 5 / 4, 16), RAW8 data type, HRESOL w * 5 / 4), SBGGR10 stays selectable; frames shrink from 8 MB to 5 MB. Megapixels config now `Format: "BGGR10P"` (device package).
- CMA: while Megapixels ran the kernel logged `cma: alloc failed ... exynos7880-csis: dma alloc of size 8011776 failed` (64 MiB default pool, 2434 of 16384 pages free after the app (re)started its pipeline repeatedly; fragmented). DT: linux,cma now 128 MiB (0x5c000000 + 0x8000000, still below the 0x67000000 framebuffer carve-out, inside RAM). CmaFree at idle was 176 of 208 MB.
- m24e = m24d + 0064 + the DT CMA size: `DECON=1 MILESTONE=m24e ./build-mainline.sh`, out/a5y17lte-mainline-m24e-boot.img, sha256 3e4accc5ca66c28d90bcef47d691c1342096fc7a4b3fbe44ce7c8b8b9e9c71a6, copy ~/a5-reflash; DTB checked (linux,cma 0x8000000). NOT flashed. Kernel package pkgrel 20.

## 232. m24f on the phone: packed RAW10 works, CMA 272 MB, flash LED lights after a pin fix; m24g built, NOT flashed (2026-11-30)
m24f flashed (Jimmy: "twrp up", battery 66 %, read-back e53dbb28...bfb966), booted: kernel 7.2.0-a5y17lte, CmaTotal 278,528 kB (was 212,992; free 253,656), `v4l2-ctl --get-fmt-video`: 'pBAA' (10-bit Bayer BGBG/GRGR Packed), 2896 bytes per line, Size Image 5,015,872; formats listed: pBAA and BG10. Megapixels config with `Format: "BGGR10P"` and `FlashPath` hand-installed (megapixels-configlint clean); `megapixels-getframe -c 0/-c 1` store 5,015,872-byte frames (Pixfmt pBAA); decoded with a packed-BGGR demosaic (raw10-bggr-to-ppm: ~/a5-camera tools): the front frame is a clean ceiling/lamp picture with low noise; the rear frame was nearly black (phone lying on the table). dmesg shows `RX clock selector 0x234/0x238/0x23c did not settle (0x0)` for CSIS0 (rear) at capture; frames arrive anyway.
Flash LED (mainline leds-ktd2692, `white:flash`: brightness 0-6 (max_brightness 6), flash_strobe, flash_timeout 1,000,000 us): the torch did not light (brightness 4 for 3 s, 6 for 6 s). Cause: /sys/kernel/debug/gpio showed `gpio-2 (ctrl) in lo` on gpd3: the pin is an INPUT; the mainline driver takes the GPIO as it is (GPIOD_ASIS) and never sets a direction, so the ExpressWire pulses never reach the chip. The vendor uses a "host" pinctrl state (gpd3-2 function 1 = output, no pull) and its own timing (bit 5/80 us, start 200 us, end 25/400 us versus mainline 4/12, 10, 10/350). Live test: driver unbound, `gpioset -c gpiochip10 2=0` (makes it an output), driver rebound: `ctrl out hi`; torch at level 6 for 6 s: Jimmy "it worked". The vendor timing was not needed. Flash strobe (flash_strobe = 1, timeout 1 s) fired at 22:47:59; reading flash_strobe back gives EINVAL (write-only in this driver).
DT fix: pinctrl state flash_ctrl_pins (gpd3-2, function 1, no pull) on the led-controller node. m24g = m24f + that: `DECON=1 MILESTONE=m24g ./build-mainline.sh`, sha256 22b85ec6c8f6320ca32b7cac6c4ba491b63fe16758540512afcf1d5cb55af2de (copy ~/a5-reflash), DTB checked (pinctrl-0 present). NOT flashed. The r24 rootfs (kernel pkg 7.2-r20, device pkg 3-r24 with the patched megapixels) was built before this DT fix; rebuild before the next rootfs flash (r25) so the kernel package carries the final DT.

## 233. Real photos from Megapixels; flash permission; DNG stride bug; the Bayer pattern is GBRG; m24h built, NOT flashed (2026-11-30)
- The Megapixels app crashed on the rear camera with m24f because libmegapixels opens `/sys/class/leds/white:flash/flash_strobe` (config `FlashPath`) and that file was root-only: `Could not open ...flash_strobe: Permission denied`, then `Assertion failed: camera->video_fd != 0 (pipeline.c: libmegapixels_select_mode: 249)`. Live fix: chgrp video + chmod g+w on flash_strobe/flash_timeout/brightness; packaged as device package udev rule a5y17lte-flash.rules (/usr/lib/udev/rules.d/60-a5y17lte-flash.rules, RUN+= chgrp/chmod on add). The torch works from the command line (EVIDENCE 232); Jimmy: "led worked".
- Megapixels exposure: AE log showed `Exposure limit: 519` and photos of a dark room were noise at ~1.25x gain. libmegapixels' sec_per_line() = width/(width*height*30) assumes a line time of 19 us, the sensor's real line time is about 9 us; patch 0002 (pmos/megapixels): exposure_limit = 0.9 x the driver's exposure maximum (3600) = 3240 lines (log: `Exposure limit: 3240`).
- DNG: with BGGR10P the raw payload inside the DNG (StripOffsets 47143, 5,005,480 B, decoded by hand) was streaky garbage that drifts 6 bytes per row. libdng 1.2.0's repack handles the padded source stride (so = 2896), but libdng_write() then walks the REPACKED, unpadded buffer with the same dng->stride when it writes the scanlines. Patch 0003 (pmos/megapixels): copy the frame into a tight 2890-byte-per-row buffer and call libdng_set_stride(tight). (A real DNG needs stride == packed row bytes; the DMA pads rows to 16 bytes, 2896.) Megapixels package 2.1.0-r12 (patches 0001-0003) hand-installed.
- Result (Jimmy took 2 rear photos and 1 front photo with r12): real, sharp-structure photographs: rear = a laptop screen above its keyboard (upright with rear `Rotate: 270`), dark, blurry (1/30 s handheld; the rear AF actuator AK7372 has no driver, so the lens rests at its default focus) and magenta; front = a person with a string of lights, UPSIDE-DOWN, "more natural", also magenta.
- Magenta cause: the Bayer pattern. Mean of the four phases after black level (front ceiling, packed capture): (row0,col0) 87.2, (0,1) 77.3, (1,0) 93.9, (1,1) 87.2; rear 16-bit capture: [[69.2, 40.6], [71.8, 72.0]]; the two equal phases are the diagonal (0,0)/(1,1) = green, (0,1) = blue (lowest on warm light), (1,0) = red: GBRG, not the vendor's BGGR. With BGGR, dcraw/Megapixels take the green pixels for red and blue.
- Fix: patch 0065 (upstream/linux c12e1f8e8): MEDIA_BUS_FMT_SGBRG10_1X10 on the sensor and CSIS, V4L2_PIX_FMT_SGBRG10P (default) / SGBRG10 on the capture node. Megapixels config `Format: "GBRG10P"` (libdng knows pGAA); front `Rotate: 90` (was 270: the front photo was upside-down; Mirror: true kept, not checked).
- m24h = m24f + the control-pin pinctrl state of m24g + 0065: `DECON=1 MILESTONE=m24h ./build-mainline.sh`, out/a5y17lte-mainline-m24h-boot.img, sha256 d25d8d3ea21cdd237deb5c95947f30c27a129fd877edd7c7d4db341e9ec2fb55 (copy ~/a5-reflash). NOT flashed. Kernel package 7.2-r21 (patches through 0065), device package 3-r24 (udev rule, config), megapixels r12.
Open: brightness (the rear is limited to 1/30 s and 16x analogue gain; digital gain and the dcraw tone curve are untried), rear focus (no AF driver), colour calibration with a neutral target, front mirror check, shutter on the volume key, a CLI trigger, the flash firing from the app (it was not confirmed, Jimmy said "not fired" before the permission/pin fixes were all in place).

## 234. m24h on the phone: colours right; Megapixels post-processing; rear focus motor found and swept; cooler LED; m24k built, NOT flashed (2026-11-30)
- m24h flashed (battery 66 %, read-back d25d8d3e...fb55): GBRG works: a photo of the Christmas lights (front) shows correct red/green/blue lights on a dark background. On the cold boot the flash control pin was STILL an input (`gpio-2 (ctrl) in lo`: the pinctrl state of the DT is undone by the GPIO request), so kernel patch 0066 (leds-ktd2692 requests ctrl and aux as GPIOD_OUT_LOW) replaces the by-hand gpioset; torch/flash from the command line worked after setting the pin by hand. (Also: my first config install over ssh used `sudo -S sh -c "cat > ..."`, which fed the password line to the file; the config must be written by the user to /tmp first, then copied.)
- Photos of m24h: rear/flash scene overexposed with a green cast, front photo of lights dark. Development step investigated on the DNGs on the phone (dcraw_emu variants): the shipped postprocess.sh crushes dark scenes (`-sigmoidal-contrast 6,50%`), and the DNG's AsShotNeutral starts at 1,1,1, so no white balance. `dcraw_emu -a` (grey-world) gave natural colours on the rear scene (cream wall, granite counter); fixed multipliers (-r 0.9 1 1.7 1) made everything cyan (rejected). Megapixels patch 0004: `-a` plus `-sharpen 0x1.0 -sigmoidal-contrast 2,25% -gamma 1.3`; package 2.1.0-r13 hand-installed. Jimmy's two photos at 20 cm: a laptop screen with text and a backlit keyboard, legible but blurry, colours plausible.
- Rear blur: the rear camera's lens motor is an AK7372 (vendor DT: i2c address 0x18 8 bit = 0x0c on the rear ROM bus = `i2c-7` on Nura, supply CAM_AF_2P8_EN gpd4-4, VIO = LDO7). Live probe (rear stream running for LDO7, gpioset gpiochip11 4=1): `i2cdetect -y -r 7` shows 0x0c and 0x50 (the EEPROM); reg 0x03 (product ID) = 0x0c (vendor: AK7372_PRODUCT_ID 0xC), reg 0x02 = 0x40 (standby). Register layout = mainline ak7375/ak7345: position word at reg 0 (10 bit, value << 6: the vendor writes pos >> 2 to reg 0 and (pos & 3) << 6 to reg 1), mode at reg 2 (0 = active, 0x40 = standby). mainline/tools: /tmp/afsweep2.py (stream the rear camera, set the position through i2ctransfer w3@0x0c 0x00 hi lo, wait, 6 frames, 2 frames measured: gradient energy / mean^2 of a 600 x 600 centre crop). Sweep with Jimmy holding the phone at about 20 cm from text: sharpness 0.27 at both ends, peak 0.66-0.71 at positions 672-768 (best 768). The first sweep (exposure 1800, gain 96) was saturated and useless. Rough model: position ~ 150 + 118 / distance in metres: 380 = about 50 cm, 270 = 1 m, 740 = 20 cm.
- Kernel: patch 0067 adds `asahi-kasei,ak7372` to ak7375.c (shift 6, max 1023, standby 0x40) and the binding; DT node `lens-motor@c` on i2c_cam_rear_rom with vdd = new regulator cam_af_rear (gpd4-4, 2.8 V), vio = ldo7, and `lens-focus` on the rear sensor; CONFIG_VIDEO_AK7375=y. Nothing opens the VCM sub-device while Megapixels runs (it has no focus support for a separate subdev), so the device package gets /usr/lib/a5y17lte/vcm-hold (sets V4L2 FOCUS_ABSOLUTE and holds the sub-device open) and /usr/bin/a5y17lte-megapixels (starts it with FOCUS=380 from /etc/a5y17lte/camera.conf and kills it when Megapixels exits); the launcher Exec runs the wrapper.
- LED heat (Jimmy: "not to give much voltage to the led, it warms fast"): the mainline driver fixes the flash current at 45 % of the chip's full scale (Rset: about 1.36 A, so ~600 mA), Megapixels leaves the strobe on for the whole timeout (1 s) and the vendor torch current was 175 mA. Patch 0068 adds the optional DT property `kinetic,flash-current-percent` (default 45); DT now: flash 20 % (~270 mA), flash-max-timeout-us 500000 (0.5 s), led-max-microamp 100000 (torch up to ~100 mA).
- m24k = m24j + 0068 + the cooler values: `DECON=1 MILESTONE=m24k ./build-mainline.sh`, out/a5y17lte-mainline-m24k-boot.img, sha256 0531c5162b34419d89ac7f71f4aeac7a2c2b7989ec30bf941b85b92820c9339b (copy ~/a5-reflash; DTB checked: lens-motor node, flash-current-percent 0x14, timeout 0x7a120). NOT flashed. Kernel patches through 0068 (package pkgrel 24); device package 3-r24 with the wrapper, the VCM holder, the flash udev rule, the launcher, GBRG10P config; megapixels 2.1.0-r13 (patches 0001-0004).
Open: test m24k (cold-boot pin, VCM driver probe, focus 380 via the wrapper, cooler flash), the flash from the app, volume-key shutter, CLI trigger, a rootfs r25 with all of it, colour calibration with a neutral target, AF for close subjects (a mode switch between 380 and 740 would be a cheap macro option).

## 235. m24k on the phone: cold-boot flash pin and udev rule OK; the rear camera vanished (lens driver not built, no PM); m24l built, NOT flashed (2026-11-30)
m24k flashed (battery 63 %, read-back 0531c516...c9339b), booted: kernel 7.2.0-a5y17lte; `gpio-2 (ctrl) out hi` right after the cold boot (patch 0066 works); the flash udev rule (hand-installed with udevadm trigger) makes flash_strobe `-rw-rw-r-- root video`; wrapper, vcm-hold, launcher and config hand-installed.
Problem: only v4l-subdev0 (14460000.csis) and v4l-subdev1 (s5k3p8 8-0010) exist; the rear sensor and CSIS0 PROBE ("bound sensor s5k3p8 6-002d") but the rear media device never completes: the DT gives the rear sensor `lens-focus = <&rear_vcm>`, so its async notifier waits for the lens sub-device, and no driver binds to 7-000c: `CONFIG_VIDEO_AK7375=y` was silently dropped because the lens drivers sit behind `CONFIG_VIDEO_CAMERA_LENS` (menu `if VIDEO_CAMERA_LENS`, like VIDEO_CAMERA_SENSOR). A second problem: this kernel has CONFIG_PM not set and ak7375.c powers the coil only from its runtime PM callbacks (`pm_runtime_resume_and_get` is a stub), so even a built driver would never enable the supplies.
Fix: config `CONFIG_VIDEO_CAMERA_LENS=y`; patch 0069 (ak7375: without CONFIG_PM call the resume function once at probe and the suspend function in remove); vcm-hold now sets the focus back to 0 on SIGTERM (the motor stays powered without PM). Kernel package pkgrel 25 (patches through 0069, the APKBUILD lists every patch).
m24l = m24k + these: out/a5y17lte-mainline-m24l-boot.img, sha256 b49161336b622710becfe6b62d25d66cec0320bb5c067b6cee01e76539ebcbac (copy ~/a5-reflash). NOT flashed. Until it is, the rear camera does not enumerate on the phone (front works).

## 236. m24l on the phone: lens motor works, sharp rear photos at 50 cm; the flash LED stays on after a strobe; m24m built, NOT flashed (2026-12-01)
m24l flashed (battery 64 %; the first two "no adb device" attempts were a stale adb server on the PC: `adb kill-server` fixed it), booted ("usb up"): both cameras and `ak7375 7-000c` (v4l-subdev2) enumerate, `focus_absolute` 0..1023 on it, the flash control pin is `out hi` right after the cold boot, flash_strobe is group video (the hand-installed udev rule persisted), torch max_brightness is 3 (100 mA). The Megapixels user launcher file in ~/.local/share/applications had vanished and was recreated; the wrapper started `vcm-hold 380` and the motor registers read 0x5f / 0x00 (position 380) and mode 0 (active).
Jimmy's photos (rear 50 cm, 20 cm, 30 cm with flash, front): at 50 cm the laptop screen text and keyboard are sharp (focus 380 works); at 20 cm the text is blurry (expected, the lens is fixed at 380); with flash a Nurofen box on a keyboard is readable with two flash hot spots, colours still pinkish/greenish; the front selfie is dark and greenish.
Flash LED: after the flash photo "led can't shutdown, is still open": the KTD2692 stayed lit until I wrote 0 to brightness and flash_strobe as root (00:05:07). libmegapixels_flash_on() writes "1" to flash_strobe and libmegapixels_flash_off() does nothing ("the strobe stops automatically"); the mainline driver sends the flash-mode command and relies on the chip to end the flash, which this chip does not. (Also: brightness is root:feedbackd, my udev chgrp on it is overridden; Megapixels does not use it.) Patch 0070 (leds-ktd2692): a delayed work sends the disable command when the flash timeout is over (500 ms if none), cancelled by a manual strobe 0 and on remove. (I first mistyped the author email on that commit; fixed with --amend --reset-author before the patch was generated.)
m24m = m24l + 0070: out/a5y17lte-mainline-m24m-boot.img, copy ~/a5-reflash, kernel package pkgrel 26. NOT flashed. Until it is: if the LED is on, `echo 0 > /sys/class/leds/white:flash/flash_strobe` as root (and brightness).
Open: colour tint (a neutral target for a calibration), front brightness (dark, greenish), macro mode, volume-key shutter, CLI trigger, rootfs r25 (a clean boot with all packages), pushing the commits.

## 237. m24m on the phone: the LED switches itself off; rootfs r25 built (2026-12-01)
m24m flashed (battery 62 %, read-back 02d767b8...067c1e), booted ("usb up"): both cameras + `ak7375 7-000c`, `ctrl out hi`. The udev rule file on the phone was EMPTY (my previous ssh install, which piped the file through `cat > ... ; sudo cp` in one command, produced a 0-byte copy: always check `wc -c` after installing a file), so flash_strobe was root-only again; reinstalled (561 bytes), `udevadm trigger --subsystem-match=leds`: strobe and timeout are root:video 664. Safety test: ONE strobe (`echo 1 > flash_strobe` as the user) at 21:10:04 with no off command: Jimmy: "yes" (the LED lit and went off by itself after about half a second): patch 0070 works.
Photos (rear wide shot of a laptop on a table, rear close-up of a medicine box, front light string; Jimmy: "taken"): the system clock had reset to Nov 29 (no RTC, no network time yet), so the photos are named IMG20261129211144/211228/211400 and sort BEFORE the Dec 1 ones in `ls -t`. Rear wide: screen text, keyboard and wall sharp and readable, but strongly tinted (green-cyan wall, red screen) from the grey-world white balance; rear close-up blurry (closer than the fixed focus 380); front: dark light string with handshake streaks.
Rootfs r25: `./build-pmos.sh` (kernel pkg 7.2-r26 with patches 0001-0070, device pkg 3-r24, megapixels 2.1.0-r13), exit 0, ~/a5-reflash/samsung-a5y17lte-root-r25.img, 2,398,093,312 B, sha256 75dd3247c15d3f3dfb3d35a0a45ae72ce50e0d11af70627f3f1bf0c8a48dfbcd. Checked in the image with debugfs: /usr/bin/a5y17lte-megapixels, /usr/lib/a5y17lte/vcm-hold, /usr/lib/udev/rules.d/60-a5y17lte-flash.rules, the launcher (Exec ... a5y17lte-megapixels) in /usr/share/a5y17lte/xdg/applications, config with FlashPath, GBRG10P and the rotations, postprocess.sh with `-a` and the softer curve, megapixels V:2.1.0-r13, v4l2-ctl, the MFC firmware. NOT flashed. After flashing: ext4-grow, Wi-Fi password, wallpaper, store catalogue; a cold boot + Megapixels + a flash photo is the acceptance test.

## 238. Jimmy's last Megapixels photos and video: usable, not yet natural colour; video is not saved (2026-12-01)
Pulled from the phone (the clock was right again, Dec 1 00:33, so the files sort normally): three photos IMG20261201002705 (rear, wide), IMG20261201002813 (front, selfie) and IMG20261201003009 (rear), all 1732 x 2312 portrait, upright (rear Rotate 270, front Rotate 90 + Mirror), means 129 / 101 / 120, min 0 max 255; copies in ~/a5-camera/megapixels/ on the PC (NOT in git: big, and they show a person). Jimmy counted 4 photos and 1 video: only 3 photos exist; no 4th photo was processed and there is no video file.
What the three photos show: rear wide = a room with a washing machine, a lit TV, a shelf and a granite floor: sharp structure, text on the screen not readable at that distance, handheld noise visible at 100 %, the TV blown out green, the WHITE washing machine PINK and the floor teal; front = a recognisable face, the text on the shirt legible, background sharp, skin BLUE-GREY (too much blue/green, too little red), exposure fine (mean 101: the earlier "dark front" was a dim-room one-off); rear 2 = a kitchen with blue-teal cabinets, the white washing machine pink again, a dark teal floor, sharp. Orientation correct in all three; no streaks, no banding, no row pattern (the DNG stride and the GBRG fixes hold). So: both cameras are genuinely USABLE for snapshots; the colour is NOT natural yet: whites come out pink and shadows teal, which the grey-world `dcraw -a` on scenes dominated by blue/teal cannot cure.
Black level: the sensor pedestal is 64 (10 bit) but the DNG has no BlackLevel tag, so dcraw subtracts nothing. Test on the phone with the same three DNGs: `dcraw_emu +M -H 4 -o 1 -q 3 -T -a -k 64 -fbdd 1` (explicit black level) versus the shipped command: denser blacks and better contrast/depth, same colour cast (pink whites, teal shadows); with `-sigmoidal-contrast 3,30% -gamma 1.1` still the same cast. So `-k 64` belongs in postprocess.sh (candidate patch 0005, not applied), but the cast needs a proper white balance: a neutral target (white paper under a lamp), fixed per-channel multipliers instead of `-a`, or the rear EEPROM AWB data.
Video: Megapixels' video mode (movie.sh -> mpegize.py + movie_audio_rec) wrote 16 JPEG frames (62 MB) into /tmp/megapixels.omBOjg/sm/ and nothing was muxed: ffmpeg is not installed (only gst-launch-1.0), so `mpegize.py stop` has nothing to run. Video recording needs ffmpeg (or a gst-based muxer) in the device package: open. Also 9 leftover /tmp/megapixels.* burst/video directories (162 MB of tmpfs) from killed runs; the post-process script only cleans after success.
Decision: the analysis agrees that the cameras work and are usable, but not that the colour is finished (whites pink, skin blue-grey): the plan stays: colour calibration (white sheet) + `-k 64`, front mirror test, volume-key shutter, macro toggle, ffmpeg for video, THEN flash r25. Flashing r25 as it is would ship a usable camera with visibly tinted colour and no video.
