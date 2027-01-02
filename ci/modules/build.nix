{ lib, config, pkgs, ... }:
let
  inherit (lib) mkOption types;
in
{
  options = {
    role = mkOption {
      type = types.enum [ "efi" "fastboot" ];
      default = "efi";
      description = "Build role: efi (OS-booting) or fastboot (USB fastboot).";
    };

    build = {
      defconfig = mkOption {
        type = types.str;
        description = "U-Boot defconfig target name for this board.";
      };

      crossSystem = mkOption {
        type = types.nullOr (types.attrsOf types.anything);
        default = null;
        description = "Nixpkgs crossSystem attrset, or null for native builds.";
      };

      platforms = mkOption {
        type = types.listOf types.str;
        description = "Target Nix platforms for meta.platforms.";
      };

      filesToInstall = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Build artifacts installed from the U-Boot build directory.";
      };

      extraMakeFlags = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Extra flags/targets passed to make during buildUBoot.";
      };

      env = mkOption {
        type = types.attrsOf types.anything;
        default = { };
        description = "Extra environment variables passed to buildUBoot (e.g. BL31, TEE, ROCKCHIP_TPL).";
      };

      uboot = mkOption {
        type = types.package;
        readOnly = true;
        defaultText = lib.literalMD "derived `pkgs.buildUBoot` derivation";
        description = "Resulting U-Boot derivation for this board and role.";
        default =
          let
            ubootSrc = lib.cleanSourceWith {
              src = ../..;
              filter =
                path: _type:
                let
                  relPath = lib.removePrefix (toString ../.. + "/") (toString path);
                in
                !(builtins.elem relPath [
                  ".git"
                  ".github"
                  ".mypy_cache"
                  "ci"
                  "oz64"
                  "tests"
                  "default.nix"
                  "flake.nix"
                  "flake.lock"
                  "ROW-BOOT.md"
                  "RK3399-BOOT-POWER.md"
                ]);
            };
          in
          pkgs.buildUBoot (
            {
              src = ubootSrc;
              version = "2026.10";
              defconfig = config.build.defconfig;
              extraMeta.platforms = config.build.platforms;
              extraConfig = config.build.extraConfig;
              patches = [ ];
              extraPatches = [ ];
              filesToInstall = config.build.filesToInstall;
            }
            // lib.optionalAttrs (config.build.env != { }) {
              inherit (config.build) env;
            }
            // lib.optionalAttrs (config.build.extraMakeFlags != [ ]) {
              inherit (config.build) extraMakeFlags;
            }
          );
      };
    };
  };
}
