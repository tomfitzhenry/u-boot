{ lib, pkgs, ... }:
let
  inherit (lib) mkDefault;
in
{
  build = {
    crossSystem = mkDefault { config = "aarch64-unknown-linux-gnu"; };
    platforms = mkDefault [ "aarch64-linux" ];
    filesToInstall = mkDefault [
      "u-boot-rockchip.bin"
      "u-boot.itb"
      "idbloader.img"
    ];
    env = {
      BL31 = mkDefault "${pkgs.armTrustedFirmwareRK3568}/bl31.elf";
      ROCKCHIP_TPL = mkDefault pkgs.rkbin.TPL_RK3566;
    };
  };
}
