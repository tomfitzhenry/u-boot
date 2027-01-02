{ ... }:
{
  imports = [ ../soc/rk3399.nix ];

  build.defconfig = "pinebook-pro-rk3399_defconfig";
}
