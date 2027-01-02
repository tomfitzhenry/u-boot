{ lib, config, ... }:
{
  imports = [ ../soc/sun50i-h616.nix ];

  build.defconfig = "anbernic_rg35xx_h700_lpddr3_defconfig";

  watchdog.timeoutMs = 16000;

  kconfig = lib.mkIf (config.role == "efi") {
    USB_FUNCTION_FASTBOOT = true;
    FASTBOOT_BUF_ADDR = "0x42000000";
    FASTBOOT_BUF_SIZE = "0x4000000";
    FASTBOOT_OEM_RUN = true;
    BOOTCOMMAND = "setenv stdin serial; setenv stdout serial; setenv stderr serial; fastboot usb 0";
    BOOTDELAY = 2;
  };
}
