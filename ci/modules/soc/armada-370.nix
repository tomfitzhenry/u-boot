{ lib, ... }:
let
  inherit (lib) mkDefault;
in
{
  build = {
    crossSystem = mkDefault { config = "armv7l-unknown-linux-gnueabihf"; };
    platforms = mkDefault [ "armv7l-linux" ];
  };
}
