{
  description = "U-Boot branch integration tree, board firmware builds, and verification suite";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { self, nixpkgs }:
    let
      ciFlake = (import ./ci/flake.nix).outputs {
        inherit nixpkgs;
        self = ./ci;
      };
      rowBoot = import ./default.nix { inherit nixpkgs; };
      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;
    in
    {
      inherit (ciFlake) devShells;
      inherit (rowBoot)
        firmware
        recovery
        fips
        spi
        payload
        payloadRecovery
        tarballs
        ;

      checks = forAllSystems (
        system:
        {
          inherit (ciFlake.checks.${system}) integrate-tests;
        }
        // rowBoot.checks
      );
    };
}
