{ ... }:
{
  imports = [ ../soc/sg2000.nix ];

  build = {
    defconfig = "oz64_arm64_defconfig";
    filesToInstall = [
      "u-boot-dtb.bin"
      "u-boot.bin"
      "u-boot"
      "System.map"
      "lib/efi_loader/helloworld.efi"
    ];
  };

  kconfig = {
    BOOTCOMMAND = "bootflow scan -b";
  };
}
