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
    BOOTSTD_FULL = true;
    BOOTCOMMAND = "bootflow scan -b";
    DM_MDIO = true;
    DM_MDIO_MUX = true;
    MDIO_MUX_MMIOREG = true;
  };
}
