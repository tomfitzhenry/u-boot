{ ... }:
{
  imports = [ ../soc/rk3588.nix ];

  build.defconfig = "quartzpro64-rk3588_defconfig";
}
