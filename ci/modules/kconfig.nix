{ lib, config, ... }:
let
  inherit (lib) mkOption types mapAttrsToList concatStringsSep filterAttrs;

  formatLine =
    name: val:
    if val == true then
      "CONFIG_${name}=y"
    else if val == false then
      "# CONFIG_${name} is not set"
    else if builtins.isInt val then
      "CONFIG_${name}=${toString val}"
    else if lib.hasPrefix "0x" val then
      "CONFIG_${name}=${val}"
    else
      "CONFIG_${name}=${builtins.toJSON val}";
in
{
  options = {
    kconfig = mkOption {
      type = types.attrsOf (types.nullOr (types.oneOf [ types.bool types.int types.str ]));
      default = { };
      description = "U-Boot Kconfig symbols without the CONFIG_ prefix. Setting to null omits the symbol.";
    };

    assertions = mkOption {
      type = types.listOf (
        types.submodule {
          options = {
            assertion = mkOption {
              type = types.bool;
              description = "Condition that must evaluate to true.";
            };
            message = mkOption {
              type = types.str;
              description = "Error message shown when the assertion fails.";
            };
          };
        }
      );
      default = [ ];
      description = "Module assertions checked before rendering Kconfig.";
    };

    build.extraConfig = mkOption {
      type = types.lines;
      readOnly = true;
      defaultText = lib.literalMD "rendered Kconfig lines from `kconfig`";
      description = "Rendered Kconfig fragment passed to buildUBoot.";
      default =
        let
          failed = map (a: a.message) (builtins.filter (a: !a.assertion) config.assertions);
        in
        if failed != [ ] then
          throw "U-Boot module assertions failed:\n- ${concatStringsSep "\n- " failed}"
        else
          concatStringsSep "\n" (mapAttrsToList formatLine (filterAttrs (_: v: v != null) config.kconfig));
    };
  };
}
