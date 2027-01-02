{ lib, config, ... }:
let
  inherit (lib) mkOption mkIf types;
in
{
  options.fastboot = {
    supported = mkOption {
      type = types.bool;
      default = false;
      description = "Whether this board supports a USB fastboot image.";
    };

    payload = mkOption {
      type = types.str;
      default = builtins.head config.build.filesToInstall;
      defaultText = lib.literalMD "first entry of `build.filesToInstall`";
      description = "Primary fastboot bootloader image filename.";
    };

    recoveryMethod = mkOption {
      type = types.str;
      readOnly = true;
      defaultText = lib.literalMD "mechanically derived from `fastboot.*`, `spiBoot.*`, and `kconfig`";
      default =
        let
          methods =
            lib.optional (config.fastboot.supported && config.spiBoot.enable)
              "write `fastboot/${config.fastboot.payload}` to SD (SPI SPL loads it over eMMC)"
            ++ lib.optional (config.fastboot.supported && !config.spiBoot.enable)
              "boot `fastboot` image (`${config.fastboot.payload}`)"
            ++ lib.optional (config.kconfig.ROCKCHIP_MASKROM_IMAGE or false)
              "MaskROM USB (`u-boot-rockchip-usb471/472.bin`)"
            ++ lib.optional (!config.fastboot.supported)
              "no USB fastboot (use USB/netboot or serial ROM boot)";
        in
        lib.concatStringsSep "; " methods;
      description = "Mechanically derived recovery / fastboot entry methods for this board.";
    };
  };

  config = lib.mkMerge [
    {
      kconfig = {
        CONSOLE_MUX = true;
        SYS_CONSOLE_IS_IN_ENV = true;
        USE_BOOTCOMMAND = true;
      };
    }

    (mkIf (config.role == "efi") {
      kconfig = {
        EFI_LOADER = true;
        BOOTSTD_DEFAULTS = true;
      };
    })

    (mkIf (config.role == "fastboot") {
      assertions = [
        {
          assertion = config.fastboot.supported;
          message = "role = \"fastboot\" requested, but fastboot.supported is false";
        }
      ];

      kconfig = {
        USB_GADGET = true;
        USB_FUNCTION_FASTBOOT = true;
        FASTBOOT_FLASH = true;
        FASTBOOT_FLASH_MMC_DEV = 0;
        FASTBOOT_OEM_RUN = true;
        BOOTCOMMAND = "fastboot usb 0; reset";
      };
    })
  ];
}
