{ lib, config, pkgs, ... }:
let
  inherit (lib) mkDefault mkIf;
in
{
  fastboot.supported = mkDefault true;

  build = {
    crossSystem = mkDefault { config = "aarch64-unknown-linux-gnu"; };
    platforms = mkDefault [ "aarch64-linux" ];
    filesToInstall = mkDefault (
      if config.role == "fastboot" then
        [
          "u-boot.itb"
          "u-boot-rockchip-usb471.bin"
          "u-boot-rockchip-usb472.bin"
        ]
      else
        [
          "u-boot.itb"
          "idbloader.img"
          "u-boot-rockchip-usb471.bin"
          "u-boot-rockchip-usb472.bin"
        ]
    );
    env = {
      BL31 = mkDefault "${pkgs.armTrustedFirmwareRK3588}/bl31.elf";
      ROCKCHIP_TPL = mkDefault pkgs.rkbin.TPL_RK3588;
    };
  };

  kconfig = lib.mkMerge [
    {
      ROCKCHIP_MASKROM_IMAGE = mkDefault true;
    }
    (mkIf (config.role == "fastboot") {
      DM_USB_GADGET = mkDefault true;
      USB_DWC3_GADGET = mkDefault true;
      FASTBOOT_BUF_ADDR = mkDefault "0x0a200000";
      FASTBOOT_BUF_SIZE = mkDefault "0x07000000";
      FASTBOOT_FLASH_MMC_DEV = mkDefault 0;
    })
  ];
}
