{ lib, ... }:
let
  inherit (lib) mkDefault;
in
{
  fastboot.supported = mkDefault true;

  build = {
    crossSystem = mkDefault { config = "armv6l-unknown-linux-gnueabihf"; };
    platforms = mkDefault [ "armv6l-linux" ];
    filesToInstall = mkDefault [ "u-boot.bin" ];
  };
}
