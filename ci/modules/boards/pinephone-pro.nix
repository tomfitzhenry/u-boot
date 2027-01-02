{ ... }:
{
  imports = [ ../soc/rk3399.nix ];

  build.defconfig = "pinephone-pro-rk3399_defconfig";
}
