# row-boot

Custom U-Boot builds, cross-compiled with Nix.

U-Boot's standard boot (`bootflow scan`) looks for bootable images
(extlinux.conf, EFI, etc.) on attached storage, so any distro boots without
board-specific boot scripts.

Watchdogs are part of the same philosophy: an armed watchdog lets unattended,
hands-free devices self-heal from a hung kernel or initramfs, so every build
enables one wherever the SoC has a watchdog driver (it is inert where none
exists).  The timeout is board/SoC-specific - the Allwinner WDT's 4-bit field
caps at 16 s - and is stated explicitly where it matters.

## Boards and outputs

| Board | SoC | Model | Outputs |
|-------|-----|-------|---------|
| RockPro64 | RK3399 | split | `spi`, `payload`, `recovery` |
| Pinebook Pro | RK3399 | split | `spi`, `payload`, `recovery` |
| PinePhone Pro | RK3399 | split | `spi`, `payload`, `recovery` |
| QuartzPro64 | RK3588 | combined | `firmware`, `recovery` |
| Quartz64 Zero | RK3566T | combined | `firmware` |
| PinePhone | A64 (sun50i) | combined | `u-boot-sunxi-with-spl.bin` |
| Raspberry Pi 1 | BCM2835 (armv6l) | single | `u-boot.bin` (as `kernel.img`) |
| Raspberry Pi 4 | BCM2711 (aarch64) | single | `u-boot.bin` (as `kernel8.img`) |
| Pine64 Oz64 | Sophgo SG2000 (aarch64) | FIP | `fip.oz64` (2026.07, working) |
| Pine64 Oz64 (vendor EFI) | Sophgo SG2000 (aarch64) | FIP | `fip.oz64-vendor` (unchanged Armbian 2021.10, EFI) |

"Split" boards follow the ideal path below; "combined" boards publish their
bootloader image(s) whole, flashed as-is.  See "Why some boards stay
combined" for the reasons.

To add a board, add an entry to the `boards` attrset in `default.nix`.  A
split board is one whose `boards` entry carries a `split` attr
(`spi` file list and `payload` file name).

## Ideal path

A Universal Payload-shaped split of the bootloader, so that the part the
board's BootROM must load is tiny and rarely-changing while the payload it
loads lives on ordinary removable storage.  A recovery U-Boot on an SD card
overrides the main one on eMMC.

1. **SPI NOR** holds only the early stage: Rockchip TPL (DDR init) + SPL,
   i.e. `spi/idbloader-spi.img` (plus the raw `u-boot-tpl.bin`,
   `u-boot-spl.bin` and board `u-boot.dtb`, e.g. for rk2aw-spi-flasher).
   The SoC BootROM loads this and nothing else.
2. **eMMC boot partition** holds the main payload: `payload/u-boot.itb`, a
   FIT wrapping ATF, OP-TEE, U-Boot proper and the board DT.  It sits at
   **byte 0** of the boot partition, so the eMMC user area keeps its OS
   partition table untouched.
3. **SD card** holds the recovery payload: `recovery/u-boot.itb` (the UMS
   `boot-to-ums` build) at a **fixed offset of 1 MiB**, leaving the card's
   MBR/GPT area clear.

On boot the SPL scans for a payload FIT on an SD card (at 1 MiB) first, then
on the eMMC boot partition (byte 0), and jumps into the chain
(BL31 -> OP-TEE -> U-Boot proper -> OS).  Recovery is "insert this card,
power on, flash over USB"; with no card present the main eMMC payload boots.

Because the eMMC boot partition and SD cards hold only bare FITs - no
Rockchip loader header - the BootROM cannot boot them, so it always lands on
the SPI NOR early stage.  The SPL's own SD-first/eMMC-second order therefore
applies even though the BootROM would otherwise try eMMC before SD.

> **Status: enabled by carried patches, not yet hardware-validated.**  This
> repo carries the U-Boot patches that make it work: rockchip's SPL returns
> `MMCSD_MODE_EMMCBOOT` when it was booted from SPI NOR, so it reads the
> payload from the eMMC boot partition (`u-boot-rockchip-emmc-boot-partition.patch`),
> and the RK3399 boot order is overridden to try an SD card first
> (`u-boot-rk3399-sd-first-boot-order.patch`).  The offsets above are honoured
> by the SPL (SD at sector 2048 = 1 MiB, eMMC boot partition at sector 0);
> the split has not yet been validated on hardware.

## Build

```console
$ nix-build default.nix -A tarballs
$ nix-build default.nix -A spi.rockpro64 -A payload.rockpro64 \
    -A payloadRecovery.rockpro64
```

`spi.<board>`, `payload.<board>` and `payloadRecovery.<board>` publish the
individual artifact classes; `firmware.<board>` and `recovery.<board>` are
kept for combined boards only.

## Flash

### Split boards (RockPro64, Pinebook Pro, PinePhone Pro)

Flash the early stage into SPI NOR (offset 0), e.g. from a running Linux or
via the board's maskrom/USB flashing tool:

```console
$ flashcp spi/idbloader-spi.img /dev/mtd0
```

Write the main payload to byte 0 of the eMMC boot partition (`boot0`):

```console
$ dd if=payload/u-boot.itb of=/dev/mmcblkXboot0 conv=notrunc
```

Make a recovery card from the recovery payload at the fixed 1 MiB offset
(2048 sectors) - a dedicated card, since this clobbers the area a partition
table would use:

```console
$ dd if=recovery/u-boot.itb of=/dev/sdX seek=2048 conv=notrunc
```

eMMC/SD media must never contain a Rockchip-bootable image (no `idbloader`),
or the BootROM will boot it ahead of SPI NOR and the whole scheme is
bypassed.

### Combined boards

PinePhone keeps one combined image, flashed as a whole:

```console
$ dd if=u-boot-sunxi-with-spl.bin of=/dev/mmcblkX bs=1024 seek=8 conv=notrunc
```

QuartzPro64 is combined for a hardware reason (see "Why some boards stay
combined"): `firmware.quartzpro64` holds Rockchip's `idbloader.img` (TPL+SPL)
and the `u-boot.itb` FIT.  Its DDR TPL comes from
[rkbin](https://github.com/rockchip-linux/rkbin), which is proprietary but
redistributable under Rockchip's license; the RK3399 builds are fully open
source.

The Quartz64 Zero is combined for the same reason: its SPI NOR footprint is
unpopulated and its FSPI pins are shared with the eMMC, so there is no
BootROM-bootable home for a split early stage.  `firmware.quartz64-zero` holds
`u-boot-rockchip.bin` (the `idbloader.img`, then the `u-boot.itb` FIT at
Rockchip's 0x7F8000 offset), plus the two parts separately:

```console
$ dd if=u-boot-rockchip.bin of=/dev/mmcblkX bs=32k seek=1 conv=notrunc
```

U-Boot 2026.10 has no Zero defconfig or device tree, so the board DTS, its
`-u-boot.dtsi` and `quartz64-zero-rk3566_defconfig` are carried by
`patches/u-boot-quartz64-zero.patch`.  The build also carries an RK817
input-current-limit fix: the Zero's VCC_SYS comes out of the charger power
path, and the reset value is too low for the USB VBUS switches, so a
bus-powered USB 3 hub can reset the PMIC in a loop.  The board's only USB port
is a host port, so it has no UMS `recovery` build - a microSD card holding
this image is the recovery path.

### Pine64 Oz64

The Oz64 is booted through a CVITEK FIP.  There are two targets:

* `oz64` (`fips.oz64`, `firmware.oz64`) — row-boot's U-Boot 2026.07 as
  `LOADER_2ND` in the vendor BL2/BL31 FIP.  It boots over the ROM USB loader
  to the U-Boot prompt, Ethernet (DHCP/TFTP), `bootefi`, `bootflow` and a
  RAM `blkmap` GPT ESP running systemd-boot.  The wrap/link details are in
  [`oz64/README.md`](oz64/README.md).
* `oz64-vendor` (`fips.oz64-vendor`, `firmware.oz64-vendor`) — the known-good
  Armbian 2021.10 FIP, **byte-for-byte unchanged**, kept as the fallback.
  That vendor U-Boot has `EFI_LOADER`/`bootefi` (but no `bootflow`, `wget` or
  GPT).  It is RAM-only over the ROM USB helper.

Both targets are RAM-only and never write eMMC or SPI.  The 2026.07 target is
the primary path; the vendor FIP remains the known-good recovery image.

The FIP base is the Armbian Duo S ARM64 2021.10 `fip.bin` with sha256
`382296a757e14070fc956fe348d6f0e4d3efabb07208e8e56117f66dcfd01061`
(from
<https://github.com/armbian/community/releases/tag/26.11.0-trunk.108>).  It
is kept in `oz64/fip/`.

```console
$ nix-build default.nix -A fips.oz64-vendor -A firmware.oz64-vendor
$ nix-shell oz64/rom-usb/shell.nix --run \
    './oz64/rom-usb/run-fip-ram.sh ./result/fip.oz64-vendor'
```

At the vendor `soph#` prompt, prove EFI with TFTP:

```console
soph# dhcp
soph# setenv loadaddr 0x84000000
soph# tftpboot ${loadaddr} row-boot-oz64/helloworld.efi
soph# bootefi ${loadaddr}
```

`firmware.oz64-vendor` also carries `efi/helloworld.efi`,
`efi/systemd-bootaa64.efi`, a raw-FAT `esp.img` (for future eMMC/SD tests,
not to be written to the board) and the ROM helper.  The full EFI flow and
the systemd-boot/GPT limitation are in
[`oz64/vendor/README.md`](oz64/vendor/README.md).  These targets never write
eMMC or SPI flash.

### Raspberry Pi

Copy `u-boot.bin` to the FAT boot partition:

```console
# RPi 1: place u-boot.bin as kernel.img on the boot partition
$ cp u-boot.bin /boot/firmware/kernel.img
# RPi 4: place u-boot.bin as kernel8.img on the boot partition
$ cp u-boot.bin /boot/firmware/kernel8.img
# Or add kernel=kernel.img (or kernel8.img) to config.txt
```

## Why some boards stay combined

- **PinePhone (A64):** has no SPI NOR.  A split needs a BootROM-bootable
  home for the SPL that is not on the same byte-0 space as the payload; with
  only eMMC/SD available, the BootROM's eMMC-before-SD order defeats SD-based
  recovery.  It keeps the combined image.
- **QuartzPro64 (RK3588):** the board's SPI NOR footprint is DNP (the
  schematic's optional GigaDevice GD25LQ255E is not populated) and the FSPI
  M0 pins it would use are the same nets as the eMMC (`eMMC_D0/FSPI_D0`,
  `eMMC_CMD/FSPI_CLK`, sheet 13), so SPI boot is unusable and there is no
  BootROM-bootable home for a split early stage.  It keeps the combined
  `idbloader.img` + `u-boot.itb`.  See the
  [QuartzPro64 Dev Board Schematic V1.0, sheet 43](https://web.archive.org/web/20221222173030id_/https://devzone.pine64.org/uploads/d392f228-d53b-11ec-9ab8-fe0395c0c83d/9fee695f-39a4-4858-a58a-c91b86d4fa2c/QuartzPro64-DevBoard-Schematic-V1.0_20220216.pdf)
  and h700-harness `docs/quartzpro64-spi.md`.
- **Quartz64 Zero (RK3566T):** the SPI NOR footprint is unpopulated and its
  FSPI pins are shared with the eMMC, as on the QuartzPro64, so there is no
  BootROM-bootable home for a split early stage.  It keeps the combined
  `u-boot-rockchip.bin` (`idbloader.img` + `u-boot.itb`).
- **Raspberry Pi:** the GPU ROM loads `u-boot.bin` from the FAT partition;
  there is no early stage on SPI NOR and no equivalent split.

## Limitations by architecture

- **Rockchip:** the BootROM requires the vendor-header TPL+SPL idblock (in SPI
  NOR for split boards, on eMMC/microSD for the combined ones); the payload FIT
  uses rockchip binman node conventions rather than
  the strict Universal Payload schema; reading an eMMC boot partition from an
  SPI-booted SPL relies on the carried `MMCSD_MODE_EMMCBOOT` patch (not yet
  upstream); no cryptographic verification is done.
- **Allwinner (PinePhone):** not split (see above); the SPL also does DRAM
  init and there is no TPL.
- **Raspberry Pi:** no SPL split at all; `u-boot.bin` is the whole U-Boot.
