# Pine64 Oz64 — vendor U-Boot 2021.10 EFI fallback (`oz64-vendor`)

This target packages the **known-good Armbian 2021.10 ARM64 FIP unchanged**
and boots it entirely from RAM over the SG2000 BootROM USB path.  It exists
because the row-boot 2026.07 Oz64 port builds and packs a FIP but crashes
after BL31 with a `Synchronous Abort` after relocation, so it never reaches
an EFI prompt.

The user explicitly allows an awkward row-boot target that relies on the
older vendor U-Boot: EFI-style boot (and eventually systemd-boot) matters more
than replacing the vendor BL2/BL31.  This target is RAM-only.  **Do not write
eMMC or SPI flash.**

## Artifacts

```console
$ nix-build default.nix -A fips.oz64-vendor -A firmware.oz64-vendor
$ ls result*/fip.oz64-vendor result*/efi result*/esp.img
```

`fips.oz64-vendor/` contains:

* `fip.oz64-vendor` — the Armbian 2021.10 FIP, byte-for-byte unchanged.
* `fip.oz64-vendor.sha256` — sha256 of that file.
* `rom-usb/` — the RAM-only ROM USB loader/helper.

`firmware.oz64-vendor/` additionally contains:

* `efi/helloworld.efi` — tiny UEFI app used to prove `bootefi`.
* `efi/systemd-bootaa64.efi` — AArch64 systemd-boot for future work.
* `esp.img` — 32 MiB raw FAT image with `EFI/BOOT/BOOTAA64.EFI` and
  `loader/loader.conf` (no kernel/entries).
* `boot.cmd`, `boot.scr` — the TFTP + `bootefi` script below.
* `README.md` — this file.
* `efi/SOURCE.md` — provenance and hashes of the EFI binaries.

## FIP provenance

The base is the Armbian Duo S ARM64 2021.10 FIP:

* release: <https://github.com/armbian/community/releases/tag/26.11.0-trunk.108>
* image: <https://github.com/armbian/community/releases/download/26.11.0-trunk.108/Armbian_community_26.11.0-trunk.108_Milkv-duos-arm_trixie_edge_7.2.11_minimal.img.xz>
* path in image: `/fip.bin` (FAT partition, sector 2048)
* sha256: `382296a757e14070fc956fe348d6f0e4d3efabb07208e8e56117f66dcfd01061`
* size: 303,616 bytes
* header: `CVBL01` at 0; `CVLD02` param2 at `0xe800`
* LOADER_2ND: LZMA (`B3MA`), run address `0x80200000`

The payload decompresses to U-Boot:

```
U-Boot 2021.10_armbian-2021.10-Sbb74-P3083-H1f61-V689c-Bb936-R448a
(Oct 17 2026 - 08:35:50 +0000) cvitek_cv181x
```

`checks.oz64-vendor-fip` asserts the `CVBL01`/`CVLD02` headers, the sha256,
the `B3MA` LZMA payload at `0x80200000`, the `U-Boot 2021.10` version string
and the presence of `bootefi`.

## What this U-Boot can and cannot do

Present:

* `EFI_LOADER`, `bootefi`, `bootm`, TFTP/DHCP, FAT, MMC, USB.
* Enough EFI to run `helloworld.efi` and systemd-boot from RAM.

Missing (verified by strings in the decompressed payload):

* `bootflow` / standard boot — use explicit `tftpboot`/`bootefi`, not
  `bootflow scan`.
* `wget` — use TFTP, not UEFI HTTP boot.
* `EFI_PARTITION` / GPT — a GPT-partitioned ESP is not recognised.  The
  supplied `esp.img` is a raw FAT filesystem, not a GPT disk, and is only for
  future testing.

## RAM-only USB boot

Start the loader **before** power-on/reset.  The ROM USB window is short; hold
UPDATE (or pull UART0_TX low) at reset if it is missed.  Console is UART0 on
the USB-C port at 115200 8N1.

```console
$ nix-build default.nix -A fips.oz64-vendor
$ nix-shell oz64/rom-usb/shell.nix --run \
    './oz64/rom-usb/run-fip-ram.sh ./result/fip.oz64-vendor'
```

The helper only sends the FIP to RAM and breaks into it.  It refuses to run
if the downloader gains storage-programming commands.

The vendor U-Boot prompt is `soph#`.

## Prove EFI at `soph#`

Put `helloworld.efi` at the root of a TFTP server reachable from the board
(the examples below assume it is under `row-boot-oz64/`).  Then:

```console
soph# dhcp
soph# setenv loadaddr 0x84000000
soph# tftpboot ${loadaddr} row-boot-oz64/helloworld.efi
soph# bootefi ${loadaddr}
```

`helloworld.efi` should print its greeting and return to `soph#`.  That is
the EFI proof; no block device or ESP is required.

The same flow can run systemd-boot:

```console
soph# tftpboot ${loadaddr} row-boot-oz64/systemd-bootaa64.efi
soph# bootefi ${loadaddr}
```

systemd-boot will start but has no loader entries, so it shows its fallback
menu rather than booting an OS.

If you prefer the packaged script, put `boot.scr` and `helloworld.efi` on the
TFTP server and run:

```console
soph# dhcp
soph# setenv efi row-boot-oz64/helloworld.efi
soph# tftpboot ${loadaddr} row-boot-oz64/boot.scr
soph# source ${loadaddr}
```

## systemd-boot / ESP limitation

systemd-boot needs an ESP containing `/EFI/BOOT/BOOTAA64.EFI`,
`/loader/loader.conf` and `/loader/entries/*.conf`, plus the kernels they
reference on a filesystem it can read.  It also needs U-Boot to expose that
filesystem as an EFI Simple File System.

This vendor U-Boot has **no GPT support** (`EFI_PARTITION` is disabled), so a
normal GPT ESP is not an option.  `esp.img` is provided only as a raw FAT
image for later eMMC/SD experiments; the current task deliberately does not
write it, or anything else, to the board.

The smallest safe test without writing eMMC is:

1. Prove EFI execution with `helloworld.efi` over TFTP (above).  This is the
   supported test for this target.
2. To exercise systemd-boot without storage, load `systemd-bootaa64.efi` over
   TFTP with `bootefi` and confirm it reaches its menu.  It will not boot an
   OS without entries.
3. A real systemd-boot boot requires a writable ESP on SD or eMMC.  That is a
   separate task and needs explicit approval and a verified, backed-up medium;
   this target must never write the board's eMMC or SPI flash.

## 2026.07 status

The row-boot 2026.07 target (`fips.oz64`, `firmware.oz64`) remains in the
branch as **experimental / blocked**.  Its FIP loads over ROM USB through
vendor BL2/BL31, then U-Boot enters the AArch64 exception handler
(`Synchronous Abort ... (reloc)`) and never prints a banner.  See the parent
[`oz64/README.md`](../README.md) for the crash report.  Do not delete the
working vendor FIP; it is this target's only bootable path today.
