{ ... }:
{
  watchdog.supported = false;

  build = {
    defconfig = "qemu_arm64_defconfig";
    crossSystem = { config = "aarch64-unknown-linux-gnu"; };
    platforms = [ "aarch64-linux" ];
    filesToInstall = [ "u-boot.bin" ];
  };
}
