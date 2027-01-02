{ ... }:
{
  imports = [ ../soc/sun50i-a64.nix ];

  build.defconfig = "pinephone_defconfig";
}
