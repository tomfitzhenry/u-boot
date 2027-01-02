{ ... }:
{
  imports = [ ../soc/armada-370.nix ];

  build = {
    defconfig = "rn102_defconfig";
    filesToInstall = [
      "u-boot-with-spl.kwb"
      "u-boot.bin"
    ];
  };

  # Armada 370 mvneta has no hardware MAC ROM; Netgear stores the factory
  # ethaddr in the u-boot-env NAND partition.
  env.storage = "nand";
}
