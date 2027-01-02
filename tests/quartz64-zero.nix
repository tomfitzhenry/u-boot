# Host-side check for the Quartz64 Zero combined image: the Rockchip idblock
# header, the combined image layout and the FIT's embedded device tree.  U-Boot
# 2026.10 has no Zero defconfig, so assert the board identity rather than just
# that the build succeeded.
{ pkgs
, row-boot ? import ../.
}:

{
  quartz64Zero = pkgs.runCommand "quartz64-zero-check" {
    nativeBuildInputs = [ pkgs.ubootTools pkgs.dtc ];
  } ''
    fw=${row-boot.firmware.quartz64-zero}

    for f in u-boot-rockchip.bin u-boot.itb idbloader.img; do
      test -s "$fw/$f"
    done

    # The idbloader is a Rockchip idblock; the RK3566 TPL uses the V2 header
    # magic, which is "RKNS" in little-endian byte order.
    magic=$(od -An -tx1 -N4 "$fw/idbloader.img" | tr -d ' \n')
    test "$magic" = "524b4e53"

    # u-boot-rockchip.bin is that idblock followed by the FIT (written whole
    # at 32 KiB), so its prefix must be the standalone idbloader byte for
    # byte.
    size=$(stat -c %s "$fw/idbloader.img")
    head -c "$size" "$fw/u-boot-rockchip.bin" > idblock-prefix.img
    cmp idblock-prefix.img "$fw/idbloader.img"

    # The FIT's flat_dt component must be the Quartz64 Zero's device tree:
    # the model and compatible strings prove the carried DTS was used, and
    # the mmc aliases prove the eMMC/SD controllers were described.
    dumpimage -l "$fw/u-boot.itb"
    pos=$(dumpimage -l "$fw/u-boot.itb" |
      sed -n 's/^ Image \([0-9][0-9]*\) (fdt-1)$/\1/p')
    test -n "$pos"
    dumpimage -T flat_dt -p "$pos" -o u-boot.dtb "$fw/u-boot.itb"
    test "$(fdtget -t s u-boot.dtb / model)" = "Pine64 Quartz64 Model Zero"
    test "$(fdtget -t s u-boot.dtb / compatible)" = \
      "pine64,quartz64-zero rockchip,rk3566"
    test -n "$(fdtget -t s u-boot.dtb /aliases mmc0)"
    test -n "$(fdtget -t s u-boot.dtb /aliases mmc1)"

    # row-boot's shared main config must have taken effect: standard boot and
    # EFI are what this project promises for every board.
    for needle in bootflow bootefi; do
      grep -a -q "$needle" "$fw/u-boot.itb"
    done

    touch $out
  '';
}
