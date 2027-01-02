# Quick sanity check: does the qemu-aarch64 U-Boot print its banner?

{ pkgs
, row-boot ? import ../.
}:

{
  qemuBoot = pkgs.runCommand "qemu-aarch64-boot-check" {
    nativeBuildInputs = [ pkgs.qemu ];
  } ''
    timeout 15 qemu-system-aarch64 \
      -machine virt -cpu cortex-a57 \
      -bios ${row-boot.firmware.qemu-aarch64}/u-boot.bin \
      -nographic \
      > output 2>&1 || true
    grep -q 'U-Boot' output
    touch $out
  '';
}
