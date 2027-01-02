{ lib, config, pkgs, ... }:
let
  inherit (lib) mkDefault mkIf;
in
{
  fastboot.supported = mkDefault true;

  build = {
    crossSystem = mkDefault { config = "aarch64-unknown-linux-gnu"; };
    platforms = mkDefault [ "aarch64-linux" ];
    filesToInstall = mkDefault [ "u-boot-sunxi-with-spl.bin" ];
    env = {
      BL31 = mkDefault "${pkgs.armTrustedFirmwareAllwinner}/bl31.bin";
      SCP = mkDefault "/dev/null";
    };
  };

  kconfig = mkIf (config.role == "fastboot") {
    USB_MUSB_GADGET = mkDefault true;
    USB_MUSB_SUNXI = mkDefault true;
    PHY_SUN4I_USB = mkDefault true;
  };
}
