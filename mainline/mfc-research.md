# MFC (hardware video decoder) research, Galaxy A5 (2017), Exynos 7880

Status: research only, nothing built or flashed (EVIDENCE 194). Goal: YouTube 1080p VP9 with < 2 % dropped frames on Nura
(Lineage reference: 0.4 % at 1080p VP9, hardware MFC, EVIDENCE 178).

## 1. What the hardware is (all measured or taken from the vendor tree)
| item | value | source |
|---|---|---|
| IP | Samsung MFC "v10", firmware version 0x160106 (vendor log: `MFC open completed [0:1] version = 160106`) | Lineage dmesg, EVIDENCE 178 |
| registers | 0x12C30000, size 0x10000 | vendor DT `mfc0@12C30000` |
| interrupt | SPI 354 (GIC 386; ticks 27/s = one per frame at 25 fps during 1080p VP9) | vendor DT, /proc/interrupts on Lineage |
| clock | `aclk_mfc`, vendor target 400 MHz; path: CCORE MUX/DIV_CLKCMU_MFCMSCL_MFC (0x10680280 / 0x480) -> CMU_MFCMSCL (0x12CB0000) MUX_MFC_USER 0x204 -> gate CLK_ENABLE_CLK_MFCMSCL_MFC 0x808 | vendor pwrcal headers |
| state S-Boot leaves on Nura | CCORE MUX 0x202000, DIV 2, gate 1; MFCMSCL MFC_USER 0x201000 (selected, STAT 0x2000), EN_MFC 0x7, EN_MSCL 0xf, EN_APB 1: the clock is already running | read-only /dev/mem, m22e |
| power domain | MFCMSCL (PMU 0x106B4060 CONFIG 0xf, STATUS 0x3000f = on, same as ISP and G3D) | read-only /dev/mem |
| SysMMU | 0x12C90000, CTRL 0x3 / STATUS 0x1 = blocked (same S-Boot state as the ISP SysMMUs, EVIDENCE 163) | read-only /dev/mem |
| QoS while decoding 1080p VP9 | vendor driver asks INT 267 MHz (134 idle) and MIF 546 MHz (450 idle); our MIF/INT already run at the top level (EVIDENCE 193) | Lineage dmesg `mfc_qos_print` |
| nodes (Lineage) | /dev/video6 s5p-mfc-dec0, video7 enc0, video8 dec-secure0, video9 enc-secure0; decoder codec id 18 = VP9 | Lineage sysfs/dmesg |
| firmware | `/system/vendor/firmware/mfc_fw.bin`, 778,268 B, sha256 8eb7c1525f1b63131...; ARM code (branch table at 0); copy in ~/a5-reflash/lineage-firmware (NOT in git: Samsung blob) | pulled from Lineage |

## 2. What mainline already has
* `drivers/media/platform/samsung/s5p-mfc` (v7.2): variants v5, v6, v7, v8, **v10** (`samsung,mfc-v10`, firmware name `s5p-mfc-v10.fw`)
  and v12. The DT binding (`samsung,s5p-mfc.yaml`) lists `samsung,mfc-v10  # Exynos7880`.
* Decoder formats include H.264, HEVC, VP8, **VP9** (`S5P_FIMV_CODEC_VP9_DEC`), MPEG-4, MPEG-2, VC-1, H.263; encoders for
  H.264/HEVC/VP8/MPEG-4/H.263. It is a stateful V4L2 mem2mem driver (OUTPUT = bitstream, CAPTURE = NV12M / NV12MT tiled).
* Non-IOMMU operation (our case: no SysMMU driver) uses CMA contiguous memory for v6+ (no memory-region needed).

## 3. The compatibility question (the real risk)
Mainline already has a v8+ register table (`s5p_mfc_init_regs_v6_plus()`, `IS_MFCV8_PLUS` block with plane-based DPB/CPB/scratch/display
registers, v10 adds a few more). Comparing the vendor `regs-mfc-v10.h` (466 defines) with that effective table (suffix and LUMA/CHROMA <-> FIRST/SECOND_PLANE
normalised): 184 registers are identical, including the whole command interface (HOST2RISC_CMD 0x1100, RISC2HOST_CMD 0x1104, FW_VERSION 0xf000,
INSTANCE_ID 0xf008, CODEC_TYPE 0xf00c, D_SET_FRAME_WIDTH 0xf0bc, D_MIN_NUM_DPB 0xf0f0, ERROR_CODE 0xf074), the DPB/CPB/scratch/stride registers, D_DISPLAY_STATUS 0xf608,
D_DECODED_STATUS 0xf644 and the display plane addresses. **32 genuinely differ**, all in the decoder RESULT/metadata block (vendor +0x100 against the v6 values the
mainline v8 table keeps): D_DECODED_FRAME_WIDTH/HEIGHT 0xf63c/0xf640 (mainline 0xf53c/0xf540), D_DISPLAY_ASPECT_RATIO/EXTENDED_AR 0xf634/0xf638, D_DECODED_CROP_INFO1/2
0xf658/0xf65c, D_DECODED_PICTURE_PROFILE 0xf660, D_RET_PICTURE_TIME_TOP/BOT 0xf67c/0xf680, D_CHROMA_FORMAT 0xf684, D_MPEG4_INFO 0xf68c, D_H264_INFO 0xf690, D_PICTURE_TAG 0xf5c8
(0xf4c8), D_AVAILABLE_DPB_FLAG_UPPER 0xf5b8, the METADATA address/size pairs 0xf56x/0xf6bx, FRAME_PACK 0xf6e0-0xf6e8 and the encoder source/encoded-source addresses
(E_SOURCE_LUMA/CHROMA_ADDR 0xf9e0/0xf9e4, E_ENCODED_SOURCE 0xfa70/0xfa74; mainline 0xf9f0/0xf9f4, 0xfa94/0xfa98). 39 vendor-only decoder registers are not
in mainline: per-plane MIN DPB sizes (D_MIN_FIRST/SECOND/THIRD_PLANE_DPB_SIZE and the 2-bit variants), per-plane DPB0/MV0 addresses, 10-bit (2-bit plane) sizes/strides,
dynamic/used DPB flags, CRC registers, VIDEO_SIGNAL_TYPE, HEVC/VC1 info; plus NAL-queue and the DRAM base registers (MC_DRAMBASE_ADR_A/B).
=> A v10-vendor variant in mainline means: a register-table override block for those 32 offsets (the decoder fields mainline actually reads: frame size/crop,
chroma format, picture tag, H.264/MPEG-4 info, display aspect ratio) and, if the firmware insists, the MIN_*_PLANE_DPB_SIZE handshake. Nothing of that is
known to matter until the first decode runs. The reliable test is to load `mfc_fw.bin` as `s5p-mfc-v10.fw` with the stock mainline v10 variant and watch init, header
parse (frame size, min DPB) and the first frame.

## 4. Plan (stages, each with a pass/fail check; all BOOT-only flashes, rootfs unchanged except the firmware file)
0. Kernel: enable `VIDEO_SAMSUNG_S5P_MFC` (+ V4L_MEM2MEM_DRIVERS, VIDEOBUF2_DMA_CONTIG already there from the camera work), raise CMA
   (1080p VP9: context 20-30 MB + 10-14 DPB frames of 3 MB + ref frames; the 64 MB of today is too small, 256 MB is affordable with 2.8 GB RAM).
1. DT: `mfc: codec@12c30000 { compatible = "samsung,mfc-v10"; reg; interrupts = <GIC_SPI 354 ...>; clocks = <&fixed 400 MHz placeholder>;
   clock-names = "mfc"; }` (the real CMU_MFCMSCL clock driver is not needed: S-Boot already runs the clock; a fixed-clock stand-in like the
   camera MCLK works), no power domain node (domain is on, `pd_ignore_unused`), SysMMU bypass in the driver or a tiny syscon write as for the ISP.
2. Firmware: copy `mfc_fw.bin` to `/lib/firmware/s5p-mfc-v10.fw` on the phone (local, not packaged in git).
3. Bring-up check: probe, firmware load, `MFC open`, the version register reading, no hang. Expected failure modes: wrong register table
   (garbage frame sizes), firmware refuses commands (timeout interrupts), SysMMU blocked (DMA stall like the camera, EVIDENCE 163).
4. Decode tests with `v4l2-ctl` / ffmpeg `h264_v4l2m2m` and `vp9_v4l2m2m` on a local file; prove hardware use with the IRQ count
   (27/s at 25 fps), CPU load, and output vs software reference (md5 of frames).
5. Userspace for YouTube: the usable route is a GStreamer or ffmpeg based player (Epiphany/WebKitGTK via GStreamer `v4l2*dec`,
   mpv `--hwdec=v4l2m2m-copy`); Firefox ESR has no stateful V4L2 decode path that I know of (unverified, to check before promising it).
   Display of the (possibly tiled NV12MT) output goes through the GPU (dmabuf import) or a CPU/Panfrost conversion.
6. Power: QoS requests for INT/MIF are not needed while our INT/MIF stay at the top level (they cost battery, EVIDENCE 193).

## 5. Open questions to answer first
* Exact v10 register differences (section 3): read `s5p_mfc_opr_v6.c` against the vendor `s5p_mfc_opr_v10.h`/`regs-mfc-v10.h`.
* Whether the firmware needs the vendor's "NAL queue"/other initialisation (vendor driver `s5p_mfc_nal_q.c`) or runs in plain command mode (mainline).
* Output pixel formats the firmware gives for 8-bit VP9 profile 0 (NV12M plain, or only tiled `NM12`/`NV12MT_16X16`).
* Is a `memory-region` needed because the MFC addresses DRAM relative to a base (MC_DRAMBASE_ADR) and 256 MB windows?
