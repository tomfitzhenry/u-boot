{ lib, config, ... }:
let
  inherit (lib) mkDefault mkIf;
in
{
  fastboot.supported = mkDefault true;

  build = {
    crossSystem = mkDefault { config = "armv6l-unknown-linux-gnueabihf"; };
    platforms = mkDefault [ "armv6l-linux" ];
    filesToInstall = mkDefault [ "u-boot.bin" ];
  };

  kconfig = mkIf (config.role == "fastboot") {
    FASTBOOT_BUF_ADDR = mkDefault "0x02000000";
    FASTBOOT_BUF_SIZE = mkDefault "0x04000000";
  };
}
