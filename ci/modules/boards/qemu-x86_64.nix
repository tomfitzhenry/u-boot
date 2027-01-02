{ ... }:
{
  watchdog.supported = false;

  build = {
    defconfig = "qemu-x86_64_defconfig";
    platforms = [ "x86_64-linux" ];
    filesToInstall = [ "u-boot.rom" ];
  };

  kconfig = {
    VIRTIO_BLK = true;
    VIRTIO_NET = true;
    VIRTIO_PCI = true;
  };
}
