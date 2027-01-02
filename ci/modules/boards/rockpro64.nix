{ ... }:
{
  imports = [ ../soc/rk3399.nix ];

  build.defconfig = "rockpro64-rk3399_defconfig";
}
