{ ... }:
{
  imports = [ ../soc/rk3566.nix ];

  build.defconfig = "quartz64-zero-rk3566_defconfig";
}
