{ lib, config, ... }:
let
  inherit (lib) mkOption mkIf types;
  cfg = config.spiBoot;
in
{
  options.spiBoot = {
    supported = mkOption {
      type = types.bool;
      default = false;
      description = "Whether the board has populated SPI NOR flash for early-stage boot.";
    };

    enable = mkOption {
      type = types.bool;
      default = cfg.supported;
      description = "Build split SPI early-stage + removable payload artifacts.";
    };

    spiFiles = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Files from the U-Boot build that go into SPI NOR.";
    };

    payloadFile = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Payload FIT loaded by SPL from removable storage.";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.supported;
        message = "spiBoot.enable is true, but spiBoot.supported is false";
      }
    ];
  };
}
