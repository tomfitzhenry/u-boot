{ lib, config, ... }:
let
  inherit (lib) mkOption mkIf mkDefault types;
  cfg = config.optee;
in
{
  options.optee = {
    supported = mkOption {
      type = types.bool;
      default = false;
      description = "Whether the SoC/board supports an OP-TEE secure payload.";
    };

    enable = mkOption {
      type = types.bool;
      default = cfg.supported && config.role == "efi";
      description = "Include OP-TEE support in U-Boot.";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.supported;
        message = "optee.enable is true, but optee.supported is false";
      }
    ];

    kconfig = {
      TEE = mkDefault true;
      OPTEE = mkDefault true;
      OPTEE_TZDRAM_SIZE = mkDefault 0;
      TPM2_FTPM_TEE = mkDefault false;
      UT_OPTEE = mkDefault false;
    };
  };
}
