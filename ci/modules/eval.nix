{
  nixpkgs,
  system ? builtins.currentSystem,
}:
let
  basePkgs = import nixpkgs { inherit system; };
  inherit (basePkgs) lib;

  # Memoize cross-compilation nixpkgs instances by target triple so we only
  # evaluate each crossSystem once across all boards and roles.
  crossPkgsCache = lib.genAttrs [
    "aarch64-unknown-linux-gnu"
    "armv7l-unknown-linux-gnueabihf"
    "armv6l-unknown-linux-gnueabihf"
  ] (
    config:
    import nixpkgs {
      localSystem = system;
      crossSystem = { inherit config; };
      config.allowUnfree = true;
    }
  );

  mkCrossPkgs =
    crossSystem:
    if crossSystem == null then
      basePkgs
    else if crossPkgsCache ? ${crossSystem.config} then
      crossPkgsCache.${crossSystem.config}
    else
      import nixpkgs {
        localSystem = system;
        inherit crossSystem;
        config.allowUnfree = true;
      };

  # Evaluate a board module for a given role ("efi" | "fastboot") and optional
  # extra modules (e.g. per-host overrides).
  evalBoard =
    {
      board,
      role ? "efi",
      extraModules ? [ ],
    }:
    let
      # First pass only to read build.crossSystem without forcing pkgs.
      probe = lib.evalModules {
        modules = [
          ./default.nix
          board
          { inherit role; }
        ] ++ extraModules;
        specialArgs.pkgs = basePkgs;
      };
      buildPkgs = mkCrossPkgs probe.config.build.crossSystem;
    in
    lib.evalModules {
      modules = [
        ./default.nix
        board
        { inherit role; }
      ] ++ extraModules;
      specialArgs.pkgs = buildPkgs;
    };

  boards = {
    rn102 = evalBoard { board = ./boards/rn102.nix; };
    rockpro64 = evalBoard { board = ./boards/rockpro64.nix; };
    rockpro64-fastboot = evalBoard {
      board = ./boards/rockpro64.nix;
      role = "fastboot";
    };
    qemu-aarch64 = evalBoard { board = ./boards/qemu-aarch64.nix; };
  };
in
{
  inherit evalBoard boards crossPkgsCache;
}
