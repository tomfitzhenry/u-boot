{ lib, ... }:
let
  inherit (lib) mkDefault;
in
{
  build = {
    crossSystem = mkDefault { config = "aarch64-unknown-linux-gnu"; };
    platforms = mkDefault [ "aarch64-linux" ];
  };
}
