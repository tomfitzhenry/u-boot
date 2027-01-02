{ lib, ... }:
let
  inherit (lib) mkDefault;
in
{
  fastboot.supported = mkDefault true;

  build = {
    crossSystem = mkDefault { config = "aarch64-unknown-linux-gnu"; };
    platforms = mkDefault [ "aarch64-linux" ];
    filesToInstall = mkDefault [ "u-boot.bin" ];
  };
}
