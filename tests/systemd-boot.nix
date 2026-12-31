# VM test: verify that U-Boot can boot systemd-boot via Standard Boot.
#
# The guest architecture matches the host (x86_64 hosts boot the qemu-x86_64
# U-Boot and systemd-bootx64.efi, aarch64 hosts boot the qemu-aarch64 U-Boot
# and systemd-bootaa64.efi), so the test runs with fully native binaries on
# any host: no cross-compilation and no binfmt emulation.
#
# The ESP and root partition are built with pure host tools (no VM, no LKL,
# no make-disk-image).  U-Boot's EFI bootmethod probes /EFI/BOOT/BOOT*.EFI on
# the ESP, which is systemd-boot; systemd-boot then loads the kernel/initrd
# from the ESP and boots NixOS.

{ pkgs  # native pkgs (for QEMU binary and test runner)
, row-boot ? import ../.
}:

let
  lib = pkgs.lib;
  isX86 = pkgs.stdenv.hostPlatform.isx86_64;
  arch = if isX86 then "x64" else "aa64";
  board = if isX86 then "qemu-x86_64" else "qemu-aarch64";
  qemuBinary = if isX86 then "qemu-system-x86_64" else "qemu-system-aarch64";

  u-boot = row-boot.firmware.${board};
  ubootFile = if isX86 then "u-boot.rom" else "u-boot.bin";

  wrappedUboot = pkgs.runCommand "uboot-qemu-bios" { } ''
    mkdir -p $out
    cp ${u-boot}/${ubootFile} $out/bios.bin
  '';

  nixosConfig = import (pkgs.path + "/nixos/lib/eval-config.nix") {
    inherit (pkgs.stdenv.hostPlatform) system;
    modules = [
      {
        imports = [
          (pkgs.path + "/nixos/modules/profiles/minimal.nix")
          (pkgs.path + "/nixos/modules/profiles/qemu-guest.nix")
          (pkgs.path + "/nixos/modules/testing/test-instrumentation.nix")
        ];

        boot.loader.systemd-boot.enable = true;
        environment.etc."machine-id".text = "1234567890abcdef1234567890abcdef\n";

        # The backdoor's device-unit dependencies (dev-ttyAMA0/dev-hvc0)
        # only resolve after udev coldplug, which takes minutes under TCG
        # and outlives the device timeout.  The device nodes themselves are
        # created by devtmpfs at kernel probe, so the backdoor works without
        # waiting on the units.
        systemd.services.backdoor = {
          requires = lib.mkForce [ ];
          after = lib.mkForce [ ];
        };

        # NB: no fileSystems entry for the ESP.  Mounting /boot by label in
        # stage 2 requires udev to finish coldplugging (to create the
        # by-label symlink), which takes minutes under TCG and outlives the
        # device-unit timeout.  The test script mounts the ESP directly
        # instead (the /dev/vda1 node is created by devtmpfs immediately).
        fileSystems."/" = {
          device = "/dev/disk/by-label/nixos";
          fsType = "ext4";
        };
        # The Nix store is shared from the host (see the -virtfs in the
        # start command below); mount it in the initrd so stage 2 can run.
        fileSystems."/nix/store" = {
          device = "nix-store";
          fsType = "9p";
          neededForBoot = true;
          options = [
            "trans=virtio"
            "version=9p2000.L"
            "x-systemd.requires=modprobe@9pnet_virtio.service"
          ];
        };
      }
    ];
  };

  cfg = nixosConfig.config;
  toplevel = cfg.system.build.toplevel;
  systemdBootEfi = "${cfg.systemd.package}/lib/systemd/boot/efi/systemd-boot${arch}.efi";

  # What systemd-boot-builder.py would install on the ESP, hand-assembled.
  #
  # This is the real systemd-boot EFI binary in the standard UEFI layout
  # (EFI/BOOT/BOOTAA64.EFI + loader entries in the exact format the NixOS
  # systemd-boot-builder.py writes).  The installer itself can't be run in
  # a derivation: `bootctl install` requires the ESP to be a mounted FAT
  # filesystem (it refuses a plain directory), which needs privileges the
  # Nix build sandbox doesn't have; and the builder additionally needs
  # `nix-env --list-generations` against an installed system profile.  The
  # only nixpkgs path that provides all that is make-disk-image with
  # installBootLoader, which performs the install inside a VM
  # (runInLinuxVM) — and that VM phase is what failed on GitHub runners:
  # it requires the kvm builder feature, trips virtiofsd's mount-ID check,
  # and its store-copy step (cptofs/LKL) OOMs on this closure.
  esp = pkgs.runCommand "systemd-boot-esp" {
    nativeBuildInputs = with pkgs; [ dosfstools mtools ];
  } ''
    mkdir -p esp/EFI/BOOT esp/EFI/systemd esp/EFI/nixos esp/loader/entries
    cp ${systemdBootEfi} esp/EFI/BOOT/BOOT${if isX86 then "X64" else "AA64"}.EFI
    cp ${systemdBootEfi} esp/EFI/systemd/systemd-boot${arch}.efi
    cp ${toplevel}/kernel esp/EFI/nixos/kernel.efi
    cp ${toplevel}/initrd esp/EFI/nixos/initrd.img

    cat > esp/loader/loader.conf <<EOF
    default nixos-generation-1.conf
    timeout 5
    console-mode max
    EOF

    cat > esp/loader/entries/nixos-generation-1.conf <<EOF
    title NixOS
    sort-key nixos
    version Generation 1 NixOS
    machine-id 1234567890abcdef1234567890abcdef
    linux /EFI/nixos/kernel.efi
    initrd /EFI/nixos/initrd.img
    options init=${toplevel}/init ${toString cfg.boot.kernelParams} systemd.gpt_auto=0
    EOF

    # Build a FAT image and copy the ESP tree into it.
    dd if=/dev/zero of=esp.img bs=1M count=256
    mkfs.vfat -n ESP esp.img
    mcopy -s -i esp.img esp/* ::/
    fsck.vfat -vn esp.img > /dev/null

    mkdir -p $out
    cp esp.img $out/esp.img
  '';

  # GPT disk: ESP (with systemd-boot) + empty ext4 root labeled "nixos".
  diskImage = pkgs.runCommand "systemd-boot-disk" {
    nativeBuildInputs = with pkgs; [ util-linux parted e2fsprogs ];
  } ''
    truncate -s 1G disk.raw
    parted --script disk.raw -- \
      mklabel gpt \
      mkpart ESP fat32 8MiB 264MiB \
      set 1 boot on \
      set 1 esp on \
      mkpart primary ext4 264MiB 100% \
      align-check optimal 1 \
      align-check optimal 2 \
      print

    # ESP partition: vfat has no -E offset support, so dd a prebuilt image.
    eval $(partx disk.raw -o START,SECTORS --nr 1 --pairs)
    dd if=${esp}/esp.img of=disk.raw seek=$START conv=notrunc

    # Root partition: empty ext4 labeled nixos (store arrives via 9p).
    eval $(partx disk.raw -o START,SECTORS --nr 2 --pairs)
    mkfs.ext4 -b 4096 -F -L nixos disk.raw \
      -E offset=$((START * 512)) $((SECTORS / 2))K

    mkdir -p $out
    cp disk.raw $out/disk.raw
  '';

  qemu = "${pkgs.qemu_test}/bin/${qemuBinary}";

  startCommand = lib.concatStringsSep " " ([
    qemu
    "-name machine"
    "-m 1024"
    # More vCPUs speed up udev's coldplug, which is very slow under TCG.
    "-smp 4"
    # Use KVM when the host provides it, TCG otherwise.  The colon
    # fallback list must be passed via -machine accel=, not -accel.
  ] ++ (if isX86 then [ "-machine" "accel=kvm:tcg" ]
       else [ "-machine" "virt,accel=kvm:tcg" "-cpu" "cortex-a57" ])
    ++ [
    "-bios ${wrappedUboot}/bios.bin"
    "-drive file=${diskImage}/disk.raw,if=virtio,format=raw,snapshot=on"
    "-virtfs local,path=/nix/store,security_model=none,mount_tag=nix-store"
    "-netdev user,id=net0"
    "-device virtio-net-pci,netdev=net0"
  ]);
in
{
  ubootSystemdBoot = pkgs.testers.runNixOSTest {
    name = "uboot-systemd-boot";
    # No KVM requirement: this runs with TCG on hosts without KVM.
    requiredFeatures.kvm = false;
    nodes = {};
    testScript = /* python */ ''
      machine = create_machine("${startCommand}")
      machine.start()
      machine.wait_for_unit("multi-user.target")

      # Mount the ESP directly: the by-label device unit would have to wait
      # for udev coldplug to finish, which takes minutes under TCG.
      machine.succeed("modprobe vfat")
      machine.succeed("mkdir -p /boot && mount -t vfat /dev/vda1 /boot")

      machine.succeed("test -e /boot/EFI/systemd/systemd-boot${arch}.efi")
      machine.succeed("ls /boot/loader/entries/nixos-*.conf")

      machine.shutdown()
    '';
  };
}
