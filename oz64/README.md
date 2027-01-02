# Pine64 Oz64 (Sophgo SG2000, ARM64)

U-Boot 2026.07 for the Oz64's ARM Cortex-A53, built by row-boot and packed as
the `LOADER_2ND` payload of a CVITEK FIP.  The SoC has no upstream U-Boot
ARM64 target, so row-boot carries a patch with the board files and device
tree.  The FIP's BL2 (Sophgo FSBL) and BL31 (TF-A) stay vendor binaries: they
are the parts the BootROM and secure monitor require, and rebuilding them is
out of scope.

> **Status: working.**  This 2026.07 port boots over the ROM USB loader to
> the U-Boot prompt, EFI (`helloworld.efi`), DHCP/TFTP, and `blkmap`.  The
> vendor [`oz64-vendor` target](vendor/README.md) remains the byte-for-byte
> Armbian 2021.10 fallback.  Nothing in either target writes eMMC or SPI
> flash.

## Hardware status

The FIP loads over the ROM USB path and the FSBL initialises DDR, loads the
vendor BL31, decompresses `LOADER_2ND` and enters U-Boot.  U-Boot then prints
its banner and prompt, initialises the DesignWare GMAC (internal ePHY), DHCPs,
and executes EFI binaries fetched over TFTP.  The final cold boot reaches
`oz64=>` with no exception.

Two boot-time details were the whole crash:

* **The FSBL always enters at `runaddr + 32`.**  `load_loader_2nd()` copies
  the 32-byte `LOADER_2ND` header to `runaddr` and decompresses the payload to
  `runaddr + 32`; `*loader_2nd_entry = loader_2nd_header->runaddr +
  sizeof(struct loader_2nd_header)` (`sophgo/fsbl`, `plat/cv181x/bl2/bl2_opt.c`).
  The wrapper is therefore placed at `0x801fffe0`, not `0x80200000`, so the
  entry is the page-aligned `0x80200000` where U-Boot is linked.  Its `B +0x20`
  still lands on the same address.
* **U-Boot's text base must be page-aligned.**  The tempting alternative,
  linking U-Boot at `0x80200020` so that a wrapper at `0x80200000` enters it,
  removes the original crash but breaks `adrp`/`add` after relocation (the
  EFI runtime relocation table is read 0x20 bytes off and U-Boot hangs).  Link
  at `0x80200000` and move the wrapper down by 32 bytes instead.

`CFG_SYS_SDRAM_BASE=0x80000000` is also required.  Without it `gd->ram_base`
defaults to 0 and U-Boot relocates to `0x1fe00000` (not DRAM) instead of
`0x9fd6b000`, which was the original post-relocation abort.  The 510 MiB size
leaves the top 2 MiB of the 512 MiB region out of U-Boot's allocator.

`CONFIG_NET_RANDOM_ETHADDR=y` is required for the internal ePHY bring-up: with
no MAC address, the first DesignWare probe fails and a later retry dereferences
a stale `phydev->drv` in `board_phy_config()`.  The random MAC makes the first
probe complete.

The eMMC now detects.  U-Boot has no SG2000 pinctrl driver, so the `pinctrl-0`
properties in the board DTS are inert; the FSBL leaves the eMMC pins muxed to
function 1 with pulldowns, and CMD1 times out with
`Card did not respond to voltage select! : -110`.  `board_init()` now applies
the same settings as Linux's `emmc_cfg`: function 0, pull-up and 10.8 mA at
3.3 V.  The DTS uses `power-source = <3300>`, `cap-mmc-highspeed` and
`no-1-8-v`, so the card stays at 3.3 V/high speed.

On the jukebox DA4032 the negotiated 52 MHz/4-bit link is unreliable (EFI and
btrfs reads fail with `fs_devread read error`).  The board DTS now caps it at
**13 MHz/4-bit**, and `patches/u-boot-cv1800b-sdhci-honour-dt.patch` makes that
effective: `cv1800b_sdhci_probe()` otherwise calls `sdhci_setup_cfg()` with
`f_max=0` (discarding `max-frequency`) and the SDHCI core unconditionally adds
4-bit.  The eMMC boot bus is also set to **x1 backward** (`BOOT_BUS_CONDITIONS`
`0x04`); with the old x4 high-speed boot bus (`0x09`) the FSBL's boot0 read
left the card in a state where U-Boot intermittently failed to re-init it
(`mmc fail to send stop cmd`, `MMC: no card present`).

Cold-boot reliability, five `fred` power cycles each (off >= 5 s) with the
FIP rewritten to boot0 and read back, and `BOOT_BUS_CONDITIONS` `0x04`:

| DTS eMMC link | boot0 FIP sha256 | clean boots | reached login | failures |
| --- | --- | --- | --- | --- |
| 26 MHz/4-bit | `5c4909b9...` | 3/5 | 4/5 | one `mmc fail to send stop cmd` + `fs_devread`; one reset after `Error preparing initrd`, then booted |
| **13 MHz/4-bit** | **`f1c6aa68...`** | **5/5** | **15/15** | none (5/5 plus a 10/10 confirmation run) |
| 26 MHz/1-bit | `8c13a242...` | 0/5 | 0/5 | `mmc fail to send stop cmd` / `Error reading cluster` before the kernel |
| 52 MHz/4-bit | `a5413403...` | 0/5 | 0/5 | `fs_devread` on every boot, up to four per boot |

The 1-bit build confirms the link is not fixed by width alone: it still hits
the stop-command/cluster-read failure.  13 MHz is slower than 26 MHz but is
the only configuration that booted every time; speed is secondary here.

```
oz64=> mmc list
mmc@4310000: 0
mmc@4300000: 1 (eMMC)
oz64=> mmc dev 1
switch to partitions #0, OK
mmc1(part 0) is current device
oz64=> mmc info
Device: mmc@4300000
Manufacturer ID: 45
OEM: 0
Name: DA4032
Bus Speed: 13000000
Mode: MMC High Speed (52MHz)
Rd Block Len: 512
MMC version 5.1
High Capacity: Yes
Capacity: 29.1 GiB
Bus Width: 4-bit
```

`Mode` names the card's HS52 capability; `Bus Speed` is the clock actually
negotiated (13 MHz).

The SD slot is empty.  The eMMC user area is **not** written by this build.
On the current jukebox board it holds a btrfs NixOS install (`oz64-jukebox`,
NixOS 26.05 generation 1) with a 512 MiB FAT32 ESP; U-Boot's bootflow scan
finds `/EFI/BOOT/BOOTAA64.EFI`, systemd-boot loads the NixOS entry, and the
kernel mounts the btrfs root.  Do not run `mmc erase`, `saveenv`, or a
partition write from this build; the only storage writes in this document are
the deliberate boot0 and EXT_CSD steps below.

## eMMC boot0 and USB host

The USB-capable FIP can live in eMMC boot0, so the BootROM boot path needs no
UART loader.  From a Linux initramfs with `mmc-utils` and a copy of
`fip.oz64`:

```console
# echo 0 > /sys/block/mmcblk1boot0/force_ro
# dd if=fip.oz64 of=/dev/mmcblk1boot0 bs=512 conv=fsync
# sync
# echo 1 > /sys/block/mmcblk1boot0/force_ro

# read back exactly the FIP length and compare
# dd if=/dev/mmcblk1boot0 bs=512 count=625 of=/tmp/boot0.bin
# sha256sum /tmp/boot0.bin fip.oz64

# boot0, boot_ack=1, user-area access
# mmc bootpart enable 1 1 /dev/mmcblk1
# x1 backward, retain reset conditions; the FSBL then reads boot0 slowly
# mmc bootbus set single_backward retain x1 /dev/mmcblk1
# mmc extcsd read /dev/mmcblk1 | grep -E 'PARTITION_CONFIG|BOOT_BUS'
```

The current image is 320,000 bytes (625 sectors), sha256
`f1c6aa68127c2fd3ef91bae0aac84e4804a42a9d75bc6d9b319ed9ec8b8fce8a`.
`PARTITION_CONFIG` is `0x48` (ACK, boot0, user access) and
`BOOT_BUS_CONDITIONS` is `0x04` (x1 backward, reset conditions retained).
After a cold power cycle with no loader, the ROM reports `BS/EMMC`, the FSBL
loads `LOADER_2ND`, U-Boot 2026.07 reaches `oz64=>`, and autoboot runs
systemd-boot and the installed NixOS (the UART stays at 1,500,000 8N1).

The UART loader remains the recovery path and never writes eMMC/SPI.  With a
valid boot0 the ROM selects eMMC immediately, so start the loader before
power-on and use `--urpl-max-wait 1ns --urpl-delay 1ns`; it races the boot
reset and may need two or three `fred` power cycles.  On the RockPro64 CH347
pre-set 1.5 Mbaud with `stty -F /dev/ttyACM0 1500000 raw -echo`; socat's
`b1500000` option is wrong.

USB host support is in `patches/u-boot-oz64-usb-host.patch`: the DWC2 match
for `sophgo,cv1800b-usb`, a minimal `sophgo,cv1800b-usb2-phy` driver, host-mode
DTS, and `CONFIG_USB_DWC2`/`CONFIG_USB_STORAGE`/`CONFIG_CMD_USB`.  VBUS is
enabled through the SoC's dedicated **C12/USB_VBUS_EN** pin (function 0), as
in the Linux Oz64 DT, not through B5.  `0x0ec` is **PWM0_BUCK** on SG2000;
muxing or driving it as GPIOB5 breaks eMMC CMD1, so `board_init()` restores
PWM function 0 there.

```console
oz64=> usb start
starting USB...
USB DWC2
Bus usb@4340000: 1 USB Device(s) found
       scanning usb for storage devices... 0 Storage Device(s) found
oz64=> usb tree
USB device tree:
  1  Hub (480 Mb/s, 0mA)
      U-Boot Root Hub
```

With no USB stick attached, only the root hub enumerates and
`bootflow scan -l usb0` reports `Cannot find bootdev 'usb0'`.  The boot command
is `usb start; bootflow scan -b usb0 || bootflow scan -b`, so an EFI USB stick
is preferred when present and the eMMC bootflow remains the fallback.

Current FIP hash for the carried code:

```
sha256  f1c6aa68127c2fd3ef91bae0aac84e4804a42a9d75bc6d9b319ed9ec8b8fce8a  fip.oz64
```

The previous 26 MHz/4-bit FIP (same code, `max-frequency = <26000000>`) is
`5c4909b9ca4b0033adf4e155b03c116eed20e7933ba36e8ca274e4c1809c759b`.  The
older 304,640-byte FIP (before USB host support) is
`cd748c997636688ed2f6df1fde09441496678dd6f82dfb83def08538d5895b8d`.
The older known-good FIP, kept in `/mnt/share/row-boot-oz64/2026.07-tb20/`
and as the `fallback/` Armbian FIP, is
`939ed5b35f389417b5301fff3bf7b82fba95358d7e1a6203beb7e2ecc5aeb363`.


## Artifacts

```console
$ nix-build default.nix -A fips.oz64 -A firmware.oz64
$ ls result*/fip.oz64 result*/u-boot-dtb.bin
```

* `fip.oz64` — the image to put in a FAT boot partition's `/fip.bin`, or to
  send over the ROM USB loader below.  It is the working Armbian ARM64 FIP
  with only its `LOADER_2ND` replaced by row-boot's `u-boot-dtb.bin`.
* `u-boot-dtb.bin`, `u-boot`, `System.map`, `helloworld.efi` — the normal
  U-Boot build.  `helloworld.efi` is a small EFI application used to prove
  EFI execution without needing a disk.
* `fallback/armbian-duos-arm64.fip` — untouched vendor FIP, kept as the
  known-good fallback.

The FIP base is the Armbian Duo S ARM64 26.11.0-trunk.108 `fip.bin`:

* release:
  <https://github.com/armbian/community/releases/tag/26.11.0-trunk.108>
* image:
  <https://github.com/armbian/community/releases/download/26.11.0-trunk.108/Armbian_community_26.11.0-trunk.108_Milkv-duos-arm_trixie_edge_7.2.11_minimal.img.xz>
* path in image: `/fip.bin` (FAT partition, sector 2048)
* sha256: `382296a757e14070fc956fe348d6f0e4d3efabb07208e8e56117f66dcfd01061`
* FIP header: `CVBL01` at 0; `CVLD02` param2 at `0xe800`
* BL2: 55,296 bytes, sha256
  `b9cd813cbbc6b4de4dfbf3a99ef0822e32268d5f43856a7abcb0cc2ef84f551e`
* BL31 (`MONITOR`): 25,088 bytes, run address `0x80000000`, sha256
  `b8cd34d98642d24ede88a4617d3435138258adb715cb163eadc9bdbaa0f20a9f`

`oz64/fip/fiptool.py` and `make_fip.py` come from the CVITEK FIP tooling used
by the Armbian/Duo S images.  `make_fip.py` wraps U-Boot with the 32-byte
`BL33` header at run address **`0x801fffe0`** (so the FSBL's `runaddr + 32`
entry is `0x80200000`), replaces `LOADER_2ND`, and keeps BL2/BL31 intact.

## Configuration

The carried `oz64_arm64_defconfig` sets, among other things:

```
CONFIG_BOOTSTD_FULL=y
CONFIG_BOOTSTD_DEFAULTS=y
CONFIG_BOOTCOMMAND="usb start; bootflow scan -b usb0 || bootflow scan -b"
CONFIG_CMD_BOOTFLOW=y
CONFIG_EFI_LOADER=y
CONFIG_CMD_BOOTEFI=y
CONFIG_EFI_PARTITION=y
CONFIG_CMD_WGET=y
CONFIG_CMD_DHCP=y
CONFIG_CMD_TFTPBOOT=y
CONFIG_DM_ETH=y
CONFIG_ETH_DESIGNWARE=y
CONFIG_DM_MDIO=y
CONFIG_DM_MDIO_MUX=y
CONFIG_MDIO_MUX_MMIOREG=y
CONFIG_MMC=y
CONFIG_MMC_SDHCI=y
CONFIG_MMC_SDHCI_CV1800B=y
CONFIG_CMD_MMC=y
CONFIG_CMD_BOOTI=y
CONFIG_USB=y
CONFIG_DM_USB=y
CONFIG_USB_DWC2=y
CONFIG_USB_STORAGE=y
CONFIG_CMD_USB=y
CONFIG_PHY=y
CONFIG_PHY_SOPHGO_CV1800B_USB2=y
CONFIG_REGMAP=y
CONFIG_SYSCON=y
CONFIG_TEXT_BASE=0x80200000
CONFIG_SYS_LOAD_ADDR=0x84000000
CONFIG_CUSTOM_SYS_INIT_SP_ADDR=0x82800000
CONFIG_ARMV8_SET_SMPEN=y
CONFIG_NET_RANDOM_ETHADDR=y
# include/configs/oz64.h:
#define CFG_SYS_SDRAM_BASE 0x80000000
```

`CONFIG_DEBUG_UART`/`CONFIG_DEBUG_UART_NS16550` (base `0x04140000`, 25 MHz,
shift 2) are enabled to make early bring-up failures visible.  DRAM is
reported as 510 MiB (0x1fe00000), matching the vendor U-Boot, leaving the top
2 MiB of the 512 MiB region out of U-Boot's allocator.

The boot command starts USB, prefers a USB bootflow, and falls back to
`bootflow scan -b`; an EFI System Partition with `/EFI/BOOT/BOOTAA64.EFI` (or
an extlinux/U-Boot script) on either medium is the native path.  The
environment is `ENV_IS_NOWHERE`: no eMMC or SPI writes from U-Boot itself.

The device tree starts from U-Boot's `OF_UPSTREAM` copy of mainline
`sg2000.dtsi` (which includes `cv180x.dtsi`/`cv181x.dtsi`), so it has the
GIC-400, PSCI, ARMv8 timer, UART0, SDHCI0, eMMC and DesignWare GMAC.  The
board file adds UART0/SD/eMMC pinmux, enables the internal ePHY through the
MDIO mux at `0x3009800`, and takes the ePHY out of reset before the MAC
probes.  Ethernet uses `phy-mode = "internal"`.

eMMC is deliberately enabled only for read-only inspection (`mmc list`,
`mmc info`, bootflow scanning).  Do not run `mmc write`, `saveenv`, or any
flashing command against it from this build.

## RAM-only USB boot

The BootROM USB path never programs storage: the helper only sends the FIP to
RAM, sets the `MGN1` USB boot flag, and breaks into it.  It refuses to run if
the downloader ever gains programming commands.

```console
$ nix-shell oz64/rom-usb/shell.nix --run \
    './oz64/rom-usb/run-fip-ram.sh ./fip.oz64'
```

Start it before power-on/reset.  The ROM USB window is short; hold UPDATE (or
pull UART0_TX low) at reset if the loader misses it.  Console is UART0 on the
USB-C port at 115200 8N1.  The vendor FIP in `fallback/` is the known-good
fallback if the new payload fails.

## Vendor EFI fallback (`oz64-vendor`)

The working path today is the `oz64-vendor` target.  It packages the Armbian
2021.10 ARM64 FIP unchanged (same sha256
`382296a757e14070fc956fe348d6f0e4d3efabb07208e8e56117f66dcfd01061`) plus the
RAM-only ROM USB helper, the EFI proof apps, a `boot.cmd`/`boot.scr`, and a
raw-FAT `esp.img` for future tests.

```console
$ nix-build default.nix -A fips.oz64-vendor -A firmware.oz64-vendor
$ nix-shell oz64/rom-usb/shell.nix --run \
    './oz64/rom-usb/run-fip-ram.sh ./result/fip.oz64-vendor'
```

At `soph#`, prove EFI with TFTP (no ESP or block device needed):

```console
soph# dhcp
soph# setenv loadaddr 0x84000000
soph# tftpboot ${loadaddr} row-boot-oz64/helloworld.efi
soph# bootefi ${loadaddr}
```

The vendor U-Boot is 2021.10 and has `EFI_LOADER`/`bootefi`, but **no**
`bootflow`/standard boot, **no** `wget`, and **no** `EFI_PARTITION`/GPT.
systemd-boot itself can be loaded over TFTP and will show its fallback menu,
but it needs loader entries and a writable ESP to boot an OS.  The bundled
`esp.img` is raw FAT (not GPT) for a future eMMC/SD test after explicit
approval; do not write it to the board.  Full details:
[`vendor/README.md`](vendor/README.md).

## systemd-boot and EFI

`nix-build` an aarch64 systemd and use
`lib/systemd/boot/efi/systemd-bootaa64.efi`; or use the `helloworld.efi` that
ships with the firmware.  Load either with TFTP and `bootefi`:

```console
=> dhcp
=> tftpboot 0x84000000 172.17.1.181:row-boot-oz64/helloworld.efi
=> bootefi 0x84000000
```

`bootflow scan -l` lists an EFI bootflow only when a block device has an ESP
with `/EFI/BOOT/BOOTAA64.EFI`.  systemd-boot itself needs loader entries
(`loader/loader.conf`, `loader/entries/*.conf`) and the images they reference
on a filesystem it can read.

A RAM-only, stateless GPT/FAT ESP works with `blkmap`.  The tested image
(`/mnt/share/row-boot-oz64/2026.07-tb20/esp16.img`) contains systemd-boot as
`/EFI/BOOT/BOOTAA64.EFI`, `helloworld.efi`, and one loader entry:

```console
=> setenv serverip 172.17.1.181
=> dhcp
=> tftpboot 0x90000000 esp16.img
=> blkmap create esp
=> blkmap map esp 0 0x8000 mem 0x90000000
=> blkmap dev esp
=> blkmap part
=> bootflow scan -l
=> bootflow scan -b
```

`blkmap` exposes the 16 MiB RAM image as a 32768-block disk, the GPT ESP
partition is found, systemd-boot draws its menu, and its entry boots
`helloworld.efi` (`Hello, world!`, UEFI 2.11, firmware 20260700).  Nothing is
written to eMMC or SPI.

Invoking `systemd-bootaa64.efi` directly with `bootefi` over TFTP is
different: systemd-boot rejects a network NBP ("Unable to open root
directory: Unsupported").  It must be reached from a GPT ESP, as above.
Installing a persistent boot entry would require writing an ESP; this task
deliberately does not write the Oz64's eMMC.

## References

* U-Boot 2026.07: <https://ftp.denx.de/pub/u-boot/u-boot-2026.07.tar.bz2>
* Mainline SG2000 device trees:
  <https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/arch/arm64/boot/dts/sophgo/sg2000.dtsi>
* Community Oz64 2026.07 port used as the starting point:
  <https://github.com/jdavidson89/u-boot-oz64>
* Sophgo FSBL `load_loader_2nd()` (`runaddr + sizeof(header)` entry):
  <https://github.com/sophgo/fsbl/blob/master/plat/cv181x/bl2/bl2_opt.c>
* U-Boot AArch64 relocation/`adrp` assumptions:
  <https://github.com/u-boot/u-boot/blob/v2026.07/arch/arm/lib/relocate_64.S>
* CVITEK FIP tooling provenance: `oz64/rom-usb/SOURCE.md`

## 1.5 Mbaud console build (2026-10-28)

`oz64_arm64_defconfig` now sets `CONFIG_BAUDRATE=1500000`, and
`include/configs/oz64.h` carries
`CFG_SYS_BAUDRATE_TABLE { 9600, 19200, 38400, 57600, 115200, 1500000 }`.
The FSBL already switches to 1.5M, so U-Boot/Linux can stay there; the UART
loader's `--final-baud 1500000` mode does not switch back to 115200 (which is
what wedges the CH347 TX path).

```console
$ nix-build default.nix -A fips.oz64
$ sha256sum result/fip.oz64
f1c6aa68127c2fd3ef91bae0aac84e4804a42a9d75bc6d9b319ed9ec8b8fce8a
```

Cold boots with the vendor BL2/BL31 and this `LOADER_2ND` deliver
320,000/320,000 bytes and stay at 1.5M with zero BootROM resets.  The banner,
`version`, `bdinfo`, `mmc list`, `mmc dev 1`, `mmc info`, `dhcp`, TFTP,
`bootefi`, `bootflow` and the RAM `blkmap` ESP all work.  The eMMC probe adds
the pinmux fix described above; see
`/mnt/share/row-boot-oz64/2026.07-tb20/` for the earlier loader and console
logs.
