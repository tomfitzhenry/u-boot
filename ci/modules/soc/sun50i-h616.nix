{ lib, config, pkgs, ... }:
let
  inherit (lib) mkDefault mkIf mkMerge;
in
{
  fastboot.supported = mkDefault true;

  build = {
    crossSystem = mkDefault { config = "aarch64-unknown-linux-gnu"; };
    platforms = mkDefault [ "aarch64-linux" ];
    filesToInstall = mkDefault [ "u-boot-sunxi-with-spl.bin" ];
    env = {
      BL31 = mkDefault "${pkgs.armTrustedFirmwareAllwinnerH616}/bl31.bin";
    };
  };

  kconfig = mkMerge [
    {
      USB_MUSB_GADGET = mkDefault true;
      USB_MUSB_SUNXI = mkDefault true;
      PHY_SUN4I_USB = mkDefault true;
    }
    (mkIf (config.role == "efi") {
      USB_GADGET = mkDefault true;
      USB_GADGET_DOWNLOAD = mkDefault true;
      USB_FUNCTION_ACM = mkDefault true;
    })
  ];
}
