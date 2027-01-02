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
      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;
      rowBootFor = system: import ./ci/boards.nix { inherit nixpkgs system; };
    in
    {
      inherit (ciFlake) devShells;

      packages = forAllSystems (
        system:
        let
          rb = rowBootFor system;
        in
        {
          inherit (rb) tarballs docs;
        }
        // rb.efi
      );

      legacyPackages = forAllSystems rowBootFor;

      checks = forAllSystems (
        system:
        let
          rb = rowBootFor system;
        in
        {
          inherit (ciFlake.checks.${system}) integrate-tests;
        }
        // rb.checks
      );
    };
}
