# Test that row-boot's qemu-aarch64 U-Boot (with CONFIG_TEE/CONFIG_OPTEE)
# boots under QEMU with TrustZone enabled and exposes the OP-TEE PKCS#11
# token to Linux userspace.
#
# Adapted from nixpkgs nixos/tests/optee.nix, with row-boot's U-Boot as BL33.
# The VM boots the kernel from QEMU's fw_cfg via U-Boot's qfw bootmethod
# (qemu's -kernel/-initrd/-append), and the Nix store is shared from the
# host via 9p, so no disk image has to be built at all.

{ pkgs  # native pkgs (for QEMU binary and test runner)
, row-boot ? import ../.
}:

let
  lib = pkgs.lib;
  hostPkgs = pkgs;
  aarch64Pkgs = import pkgs.path { system = "aarch64-linux"; };

  # ATF and OP-TEE are firmware for the aarch64 guest.  On a non-aarch64
  # host (the x86_64 runner) cross-compile them so the check doesn't need
  # aarch64 binfmt emulation, nor a binary cache that happens to hold
  # native aarch64 builds of these project-specific overrides.
  firmwarePkgs = if hostPkgs.stdenv.hostPlatform.isAarch64
    then aarch64Pkgs
    else import pkgs.path { crossSystem = { config = "aarch64-unknown-linux-gnu"; }; };
  inherit (firmwarePkgs) armTrustedFirmwareQemu opteeQemuAarch64;

  # row-boot's U-Boot for qemu-aarch64 (with CONFIG_TEE/CONFIG_OPTEE).
  #
  # Under `-machine virt,secure=on` QEMU's generated device tree reserves
  # optee_shm@42000000 (2 MiB at 0x42000000) as no-map, which overlaps
  # U-Boot's default kernel/initrd load addresses (0x40400000/0x44000000):
  # booti fails its LMB allocation check for a large NixOS Image and falls
  # through to PXE/TFTP.  Move them clear of the reservation for this test
  # only, rather than carry a board-wide patch; this mirrors the approach of
  # nixpkgs nixos/tests/optee.nix, which also overrides these addresses for
  # its large NixOS kernel/initrd.
  uboot = row-boot.firmware.qemu-aarch64.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      substituteInPlace board/emulation/qemu-arm/qemu-arm.env \
        --replace 'kernel_addr_r=0x40400000' 'kernel_addr_r=0x48000000' \
        --replace 'ramdisk_addr_r=0x44000000' 'ramdisk_addr_r=0x50000000'
    '';
  });

  bios = armTrustedFirmwareQemu.override {
    extraMakeFlags = [
      "SPD=opteed"
      "BL32=${opteeQemuAarch64}/tee-header_v2.bin"
      "BL32_EXTRA1=${opteeQemuAarch64}/tee-pager_v2.bin"
      "BL32_EXTRA2=${opteeQemuAarch64}/tee-pageable_v2.bin"
      "BL33=${uboot}/u-boot.bin"
      "all"
      "fip"
    ];
    filesToInstall = [
      "build/qemu/release/bl1.bin"
      "build/qemu/release/fip.bin"
    ];
    postInstall = ''
      dd if=$out/bl1.bin of=$out/bios.bin bs=4096 conv=notrunc
      dd if=$out/fip.bin of=$out/bios.bin seek=64 bs=4096 conv=notrunc
    '';
  };
in
{
  opteeTest = pkgs.testers.runNixOSTest {
    name = "uboot-optee-pkcs11";
    # The VM runs with accel=tcg (no /dev/kvm on the aarch64 GitHub
    # runner), so don't require the kvm builder feature.
    requiredFeatures.kvm = false;
    nodes.machine = { config, pkgs, ... }: {
      nixpkgs.pkgs = lib.mkForce aarch64Pkgs;

      virtualisation = {
        # qemu_test is built host-cpu-only, so on an x86_64 host it lacks
        # qemu-system-aarch64.  Use the full qemu to be host-agnostic.
        qemu.package = lib.mkForce hostPkgs.qemu;
        inherit bios;
        cores = 2;
        qemu.options = [
          "-machine virt,secure=on,accel=tcg,gic-version=2"
          "-cpu cortex-a57"
        ];
      };

      # VM boots up via qfw
      boot.loader.grub.enable = false;
      boot.kernelModules = [ "optee" ];

      services.tee-supplicant = {
        enable = true;
        # pkcs11 trusted application
        trustedApplications = [ "${opteeQemuAarch64.devkit}/ta/fd02c9da-306c-48c7-a49c-bbd827ae86ee.ta" ];
      };
    };

    testScript = ''
      machine.wait_for_unit("multi-user.target")
      machine.wait_for_unit("tee-supplicant.service")

      out = machine.succeed(
          "${aarch64Pkgs.opensc}/bin/pkcs11-tool"
          + " --module ${lib.getLib aarch64Pkgs.optee-client}/lib/libckteec.so"
          + " --list-token-slots"
      )
      if "OP-TEE PKCS11 TA" not in out:
          raise Exception("OP-TEE PKCS#11 token not found")

      machine.shutdown()
    '';
  };
}
