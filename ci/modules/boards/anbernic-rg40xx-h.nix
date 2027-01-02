{ ... }:
{
  imports = [ ../soc/sun50i-h616.nix ];

  build.defconfig = "anbernic_rg35xx_h700_lpddr3_defconfig";
}
