{ ... }:
{
  imports = [ ../soc/bcm2711.nix ];

  build.defconfig = "rpi_4_defconfig";
}
