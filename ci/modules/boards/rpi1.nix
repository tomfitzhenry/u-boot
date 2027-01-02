{ ... }:
{
  imports = [ ../soc/bcm2835.nix ];

  build.defconfig = "rpi_defconfig";
}
