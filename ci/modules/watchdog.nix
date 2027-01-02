{ lib, config, ... }:
let
  inherit (lib) mkOption mkIf mkDefault types;
  cfg = config.watchdog;
in
{
  options.watchdog = {
    supported = mkOption {
      type = types.bool;
      default = true;
      description = "Whether the SoC/board has a supported hardware watchdog.";
    };

    enable = mkOption {
      type = types.bool;
      default = cfg.supported;
      description = "Arm the SoC watchdog before booting the next stage.";
    };

    timeoutMs = mkOption {
      type = types.nullOr types.int;
      default = null;
      description = "Explicit watchdog timeout in milliseconds, when the driver default is unsuitable.";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.supported;
        message = "watchdog.enable is true, but watchdog.supported is false";
      }
    ];

    kconfig = {
      WATCHDOG_AUTOSTART = mkDefault true;
      WATCHDOG_TIMEOUT_MSECS = mkIf (cfg.timeoutMs != null) (mkDefault cfg.timeoutMs);
    };
  };
}
