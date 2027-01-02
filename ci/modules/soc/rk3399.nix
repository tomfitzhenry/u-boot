{ lib, config, pkgs, ... }:
let
  inherit (lib) mkDefault mkIf mkMerge;

  atfRK3399 = pkgs.armTrustedFirmwareRK3399.override {
    extraMakeFlags = [ "bl31" "SPD=opteed" ];
  };

  opteeOSRK3399 = pkgs.buildOptee {
    platform = "rockchip-rk3399";
    extraMeta.platforms = [ "aarch64-linux" ];
  };

  spiFiles = [
    "idbloader-spi.img"
    "tpl/u-boot-tpl.bin"
    "spl/u-boot-spl.bin"
    "u-boot.dtb"
  ];
  payloadFile = "u-boot.itb";
in
{
  optee.supported = mkDefault true;
  spiBoot = {
    supported = mkDefault true;
    spiFiles = mkDefault spiFiles;
    payloadFile = mkDefault payloadFile;
  };
  fastboot = {
    supported = mkDefault true;
    payload = mkDefault payloadFile;
  };

  build = {
    crossSystem = mkDefault { config = "aarch64-unknown-linux-gnu"; };
    platforms = mkDefault [ "aarch64-linux" ];
    filesToInstall = mkDefault (
      if config.role == "fastboot" then [ payloadFile ] else spiFiles ++ [ payloadFile ]
    );
    extraMakeFlags = mkIf (config.role == "fastboot") (mkDefault [ payloadFile ]);
    env = {
      BL31 = mkDefault "${atfRK3399}/bl31.elf";
      TEE = mkIf config.optee.enable (mkDefault "${opteeOSRK3399}/tee.bin");
    };
  };

  kconfig = mkMerge [
    (mkIf (config.role == "efi") {
      USE_PREBOOT = mkDefault true;
      PREBOOT = mkDefault "usb start";
      SUPPORT_EMMC_BOOT = mkDefault true;
      SUPPORT_EMMC_BOOT_OVERRIDE_PART_CONFIG = mkDefault true;
      SYS_MMCSD_RAW_MODE_EMMC_BOOT_PARTITION = mkDefault 1;
      SYS_MMCSD_RAW_MODE_U_BOOT_USE_SECTOR = mkDefault true;
      SYS_MMCSD_RAW_MODE_U_BOOT_SECTOR = mkDefault "0x800";
    })
    (mkIf (config.role == "fastboot") {
      DM_USB_GADGET = mkDefault true;
      USB_DWC3_GADGET = mkDefault true;
    })
  ];
}
