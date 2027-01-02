{ lib, config, ... }:
let
  inherit (lib) mkOption mkDefault types;
  storage = config.env.storage;
in
{
  options.env.storage = mkOption {
    type = types.enum [ "nowhere" "nand" "mmc" "spi-flash" "fat" "ext4" ];
    default = "nowhere";
    description = "Where U-Boot loads/saves its persistent environment.";
  };

  config.kconfig = {
    ENV_IS_NOWHERE = mkDefault (storage == "nowhere");
    ENV_IS_IN_NAND = mkDefault (storage == "nand");
    ENV_IS_IN_MMC = mkDefault (storage == "mmc");
    ENV_IS_IN_SPI_FLASH = mkDefault (storage == "spi-flash");
    ENV_IS_IN_FAT = mkDefault (storage == "fat");
    ENV_IS_IN_EXT4 = mkDefault (storage == "ext4");
  };
}
