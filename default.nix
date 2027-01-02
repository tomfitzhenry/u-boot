let
  # Use the latest nixpkgs-weekly mirror (https://flakehub.com/f/DeterminateSystems/nixpkgs-weekly).
  # It tracks a nixpkgs master commit that is at least a week old, so Hydra's
  # nixpkgs:trunk jobset has had time to build the whole closure - in
  # particular the raw-GNU cross toolchains (aarch64-unknown-linux-gnu,
  # armv7l/armv6l-unknown-linux-gnueabihf) the boards below need - and it is
  # fully on cache.nixos.org.  Hydra's release-branch jobsets don't build
  # pkgsCross, so release-branch commits force the release workflow to
  # compile the whole toolchain from source (~2h).  No sha256: re-pinning is
  # not needed, nixpkgs-weekly itself only advances weekly, so CI reuses the
  # cache for the week.  '*' is the latest release channel (like nixpkgs's
  # own '*' pins on FlakeHub); there is no git branch to track - the mirror
  # is published straight to FlakeHub.
  nixpkgs = builtins.fetchTarball {
    url = "https://flakehub.com/f/DeterminateSystems/nixpkgs-weekly/*";
  };
  pkgs = import nixpkgs { };
  inherit (pkgs.lib) optionalAttrs mapAttrsToList;

  # ATF for RK3399 with SPD=opteed to route SMC calls to OP-TEE.
  # Built once and shared by all RK3399 boards.
  atfRK3399 = let
    pkgs = mkCrossPkgs { config = "aarch64-unknown-linux-gnu"; };
  in pkgs.armTrustedFirmwareRK3399.override {
    extraMakeFlags = [ "bl31" "SPD=opteed" ];
  };

  ubootSrc = pkgs.lib.cleanSourceWith {
    src = ./.;
    filter = path: type:
      let relPath = pkgs.lib.removePrefix (toString ./. + "/") (toString path);
      in !(builtins.elem relPath [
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

  # The shared U-Boot config a build is composed from is expressed in exactly
  # three scopes: (G) global - every board; (S) exact SoC - socConfig.<soc>,
  # e.g. rk3399 but never a vendor-wide "rockchip"; and (R) role - main vs
  # recovery.  Everything else is a board-only delta on the board entry.
  # Feature-based subsets (e.g. "H700 and PinePhone") are deliberately not
  # expressed: different exact SoCs of one vendor duplicate their config.
  #
  # globalConfig: every build, main and recovery alike.  The network commands
  # let any image, from the interrupted console, netboot by hand over TFTP or
  # HTTP.  BOOTSTD_DEFAULTS already pulls in tftp/dhcp/pxe via
  # BOOT_DEFAULTS_CMDS when CMD_NET && NET (both default on), so those lines
  # are belt-and-braces; wget (HTTP), nfs, tftpsrv/tftpput and the bootmenu
  # are the ones that would otherwise default off.  Harmless where a board has
  # no NIC.
  #
  # USB host support and console multiplexing are generic too: CONSOLE_MUX/
  # SYS_CONSOLE_IS_IN_ENV let the stdin/stdout/stderr env select a console
  # (the H700 handhelds, which have no UART, use a USB CDC-ACM gadget there;
  # see patches/u-boot-sunxi-console-usbacm.patch).  The gadget side of USB
  # needs a peripheral controller, which not every board has (qemu-x86_64
  # has none and its build fails to link the gadget download core without a
  # UDC), so the gadget symbols live in the role and exact-SoC scopes.
  #
  # WATCHDOG_AUTOSTART arms the SoC watchdog before booting the next stage so
  # a hung kernel/initramfs self-resets (on the H700 this returns to FEL
  # instead of needing a power cycle); a board whose timeout needs stating
  # exactly sets WATCHDOG_TIMEOUT_MSECS itself.
  globalConfig = ''
    CONFIG_CMD_TFTPBOOT=y
    CONFIG_CMD_DHCP=y
    CONFIG_CMD_PXE=y
    CONFIG_CMD_WGET=y
    CONFIG_CMD_NFS=y
    CONFIG_CMD_TFTPPUT=y
    CONFIG_CMD_TFTPSRV=y
    CONFIG_CMD_BOOTMENU=y
    CONFIG_NETCONSOLE=y
    CONFIG_CONSOLE_MUX=y
    CONFIG_SYS_CONSOLE_IS_IN_ENV=y
    CONFIG_USB=y
    CONFIG_DM_USB=y
    CONFIG_USE_BOOTCOMMAND=y
    # Watchdogs are desirable; see README design philosophy.  Inert where no
    # watchdog driver exists.
    CONFIG_WATCHDOG_AUTOSTART=y
  '';

  # globalMainConfig: every main (OS-booting) build.  BOOTSTD,
  # BOOTMETH_EFILOADER, CMD_BOOTEFI, EFI_BINARY_EXEC and the bootcmd are
  # Kconfig default-on given EFI_LOADER, block devices and BOOTSTD_DEFAULTS:
  # the default bootcmd is "bootflow scan", which boots the first available
  # bootflow.  BOOTSTD_DEFAULTS is the upstream-recommended bundle (adds the
  # extlinux/script bootmeths and filesystem commands).  UEFI HTTP Boot (EFI
  # HTTP Boot protocol + 'wget') depends on EFI_LOADER, so it lives here too.
  globalMainConfig = ''
    CONFIG_EFI_LOADER=y
    CONFIG_BOOTSTD_DEFAULTS=y
    CONFIG_EFI_HTTP_BOOT=y
  '';

  # globalRecoveryConfig: every recovery build.  Every board with a recovery
  # image has a USB peripheral controller, so the gadget download core and the
  # UMS command can live at role scope.  The bootcmd exports every present
  # boot medium as a raw disk, so the host flashes the board with plain `dd`,
  # no host tools.  The exact SoC supplies the controller itself (and, for the
  # sunxi MUSB, the legacy non-DM path) in socConfig.
  globalRecoveryConfig = ''
    CONFIG_USB_GADGET=y
    CONFIG_USB_GADGET_DOWNLOAD=y
    CONFIG_CMD_USB_MASS_STORAGE=y
    # UMS uses the `mmc` command to pick a device, so recovery needs it even
    # on SoCs (sunxi) whose normal build leaves MMC commands off.
    CONFIG_CMD_MMC=y
    # UMS is the recovery protocol; don't pull in the fastboot gadget, which
    # defaults on for some SoCs and has no FASTBOOT_BUF_ADDR default on
    # RK3588 (making kconfig prompt for one).
    # CONFIG_USB_FUNCTION_FASTBOOT is not set
    # Recovery must always run the fixed UMS bootcmd, so it must not read
    # (or write) a persistent environment that could override it with a
    # stale bootcmd - e.g. an Anbernic/ROCKNIX /uboot.env on the SD card or
    # the SPI-flash env the rk3399 defconfigs store.  U-Boot picks the first
    # enabled location in env_locations[], and every ENV_IS_IN_* is listed
    # before ENV_IS_NOWHERE, so pin the env to nowhere *and* disable each
    # backend a recovery board's defconfig or arch might select.  FAT
    # defaults on for ARCH_SUNXI && MMC and ARCH_BCM283X;
    # ENV_IS_IN_SPI_FLASH defaults on for ARCH_SUNXI (with SPI flash) and is
    # set explicitly by the rk3399 defconfigs.  MMC and EXT4 are disabled
    # too so a future recovery board cannot silently gain a persistent env.
    CONFIG_ENV_IS_NOWHERE=y
    # CONFIG_ENV_IS_IN_FAT is not set
    # CONFIG_ENV_IS_IN_MMC is not set
    # CONFIG_ENV_IS_IN_SPI_FLASH is not set
    # CONFIG_ENV_IS_IN_EXT4 is not set
  '';

  # socConfig: exact-SoC config, keyed by the board's `soc` attribute.  Each
  # entry may carry `all` (both roles) plus `main`/`recovery` strings.  Two
  # SoCs of one vendor duplicate config rather than share it: only an exact
  # SoC is a valid sharing scope.
  socConfig = {
    # RK3399: ATF with an OP-TEE secure payload.  Every RK3399 board is a
    # "split" board: TPL+SPL (what the BootROM loads) is published for SPI
    # NOR, while U-Boot proper - wrapped with ATF/OP-TEE and the board DT
    # into a FIT - is published as a payload the SPL loads from removable
    # storage (see README "Ideal path").  The combined idbloader.img/
    # u-boot.itb image is not published.
    rk3399 = {
      main = ''
        CONFIG_TEE=y
        CONFIG_OPTEE=y
        CONFIG_OPTEE_TZDRAM_SIZE=0x0000000
        CONFIG_TPM2_FTPM_TEE=n
        CONFIG_UT_OPTEE=n
        # Initialize USB in preboot so keyboards work in U-Boot and in EFI
        # payloads like systemd-boot (matches Tow-Boot).
        CONFIG_USE_PREBOOT=y
        CONFIG_PREBOOT="usb start"
        # The SPL (resident in SPI NOR) loads its payload FIT from the eMMC
        # boot partition (byte 0) or, as a recovery override, from an SD
        # card at 1 MiB (see README "Ideal path").
        CONFIG_SUPPORT_EMMC_BOOT=y
        CONFIG_SUPPORT_EMMC_BOOT_OVERRIDE_PART_CONFIG=y
        CONFIG_SYS_MMCSD_RAW_MODE_EMMC_BOOT_PARTITION=1
        CONFIG_SYS_MMCSD_RAW_MODE_U_BOOT_USE_SECTOR=y
        CONFIG_SYS_MMCSD_RAW_MODE_U_BOOT_SECTOR=0x800
      '';
      recovery = ''
        # DWC3 in device role on the USB-C/Type-C OTG port; the same gadget
        # stack the khadas-edge-rk3399 and rock960-rk3399 defconfigs ship.
        # Unlike the sunxi MUSB it needs the DM gadget path.
        CONFIG_DM_USB_GADGET=y
        CONFIG_USB_DWC3_GADGET=y
      '';
    };
    # RK3588 (QuartzPro64): no split layout - the board's SPI NOR footprint
    # is DNP and its FSPI M0 pins are shared with the eMMC (see README "Why
    # some boards stay combined"), so it boots a combined idbloader.img +
    # u-boot.itb as upstream does.  Its TPL comes from rkbin (the
    # ROCKCHIP_TPL env the board sets) and it carries no OP-TEE payload.
    # Only the recovery (UMS) build needs SoC config.
    rk3588 = {
      main = ''
        CONFIG_ROCKCHIP_MASKROM_IMAGE=y
      '';
      recovery = ''
        CONFIG_DM_USB_GADGET=y
        CONFIG_USB_DWC3_GADGET=y
        CONFIG_ROCKCHIP_MASKROM_IMAGE=y
        CONFIG_USB_FUNCTION_FASTBOOT=y
        CONFIG_FASTBOOT_BUF_ADDR=0x0a200000
        CONFIG_FASTBOOT_BUF_SIZE=0x07000000
        CONFIG_FASTBOOT_FLASH=y
        CONFIG_FASTBOOT_FLASH_MMC=y
        CONFIG_FASTBOOT_FLASH_MMC_DEV=0
        CONFIG_FASTBOOT_OEM_RUN=y
      '';
    };
    # RK3566 (Quartz64 Zero): combined image from eMMC or microSD, and no
    # recovery role - the board's only USB port is host-only, so there is no
    # UDC to run UMS.  Nothing is shared beyond the global config; the entry
    # exists so the exact-SoC scope is explicit.
    rk3566 = { };
    # sun50i-a64 (A64, PinePhone): the OTG is an A33-style MUSB, already
    # dr_mode=peripheral in the board DT; it uses the legacy (non-DM) gadget
    # path, so DM_USB_GADGET must stay off.  The recovery build is where the
    # gadget is used.
    sun50i-a64 = {
      recovery = ''
        CONFIG_USB_MUSB_GADGET=y
        CONFIG_USB_MUSB_SUNXI=y
        CONFIG_PHY_SUN4I_USB=y
      '';
    };
    # sun50i-h616 (H616/H700): the same legacy MUSB path, duplicated from
    # sun50i-a64 as the rule requires.  Here it is the main build: the
    # handheld has no UART, so its console is a CDC-ACM gadget, which is why
    # this SoC also carries the gadget download core and the ACM function.
    sun50i-h616 = {
      main = ''
        CONFIG_USB_GADGET=y
        CONFIG_USB_GADGET_DOWNLOAD=y
        CONFIG_USB_FUNCTION_ACM=y
        CONFIG_USB_MUSB_GADGET=y
        CONFIG_USB_MUSB_SUNXI=y
        CONFIG_PHY_SUN4I_USB=y
      '';
    };
  };

  # Bootcmd for a recovery build: scan the given mmc device numbers, UMS-export
  # the ones that actually have media (each as its own LUN), then reset once
  # the host unplugs - or after UMS's ~60s cable-wait times out, so the board
  # keeps re-offering itself until it is flashed.
  mkUmsBootCmd = scan: ''
    CONFIG_BOOTCOMMAND="for i in ${scan}; do if mmc dev $i; then if test -z $umslist; then setenv umslist $i; else setenv umslist $umslist,$i; fi; fi; done; if test -n $umslist; then ums 0 mmc $umslist; fi; reset"
  '';

  # Compose one build's config from the three scopes plus the board's own
  # board-only delta.  Later definitions win, so a board can override a
  # shared value.
  mkConfig = { soc, role, extra ? "" }:
    globalConfig
    + (if role == "main" then globalMainConfig else globalRecoveryConfig)
    + pkgs.lib.attrByPath [ soc "all" ] "" socConfig
    + pkgs.lib.attrByPath [ soc role ] "" socConfig
    + extra;

  # Shared config for RK3399 boards: ATF with an OP-TEE secure payload.  Each
  # RK3399 board is a "split" board: TPL+SPL (what the BootROM loads) is
  # published for SPI NOR, while U-Boot proper - wrapped with ATF/OP-TEE and
  # the board DT into a FIT - is published as a payload the SPL loads from
  # removable storage (see README "Ideal path").  The combined
  # idbloader.img/u-boot.itb image is not published.
  mkRK3399 = { defconfig }: let
    payload = "u-boot.itb";
    # Build-tree paths of the early stage; buildUBoot installs them flat.
    spi = [
      "idbloader-spi.img"
      "tpl/u-boot-tpl.bin"
      "spl/u-boot-spl.bin"
      "u-boot.dtb"
    ];
  in {
    inherit defconfig;
    soc = "rk3399";
    crossSystem.config = "aarch64-unknown-linux-gnu";
    platforms = [ "aarch64-linux" ];
    env = pkgs: {
      BL31 = "${atfRK3399}/bl31.elf";
      # tee.bin, not tee.elf: since OP-TEE 3.8 the loadable image is the
      # flat binary (with the post-link boot_embdata block); an ELF dies
      # silently before its first console print.
      TEE = "${opteeOSRK3399}/tee.bin";
    };
    recovery = {
      payload = "u-boot.itb";
      # SD, eMMC and sdio all hang off their own mmc controller; scan all.
      scan = "0 1 2";
    };
    split = {
      inherit spi payload;
    };
    filesToInstall = spi ++ [ payload ];
  };

  boards = {
    qemu-aarch64 = {
      defconfig = "qemu_arm64_defconfig";
      soc = "qemu-aarch64";
      crossSystem.config = "aarch64-unknown-linux-gnu";
      platforms = [ "aarch64-linux" ];
      filesToInstall = [ "u-boot.bin" ];
    };
    qemu-x86_64 = {
      defconfig = "qemu-x86_64_defconfig";
      soc = "qemu-x86_64";
      platforms = [ "x86_64-linux" ];
      filesToInstall = [ "u-boot.rom" ];
      extraConfig = ''
        CONFIG_VIRTIO_BLK=y
        CONFIG_VIRTIO_NET=y
        CONFIG_VIRTIO_PCI=y
      '';
    };
    # Pine64 Oz64 (Sophgo SG2000, Cortex-A53).  The BootROM loads a CVITEK
    # FIP whose vendor BL2/BL31 then load this U-Boot as LOADER_2ND.  The
    # defconfig and DTS are carried by the patch above; mkFip below turns the
    # resulting u-boot-dtb.bin into fip.oz64.  eMMC is enabled for read-only
    # inspection only: the environment is pinned to nowhere.
    oz64 = {
      defconfig = "oz64_arm64_defconfig";
      soc = "sg2000";
      crossSystem.config = "aarch64-unknown-linux-gnu";
      platforms = [ "aarch64-linux" ];
      filesToInstall = [
        "u-boot-dtb.bin"
        "u-boot.bin"
        "u-boot"
        "System.map"
        # EFI proof payload, also useful for bootefi smoke tests.
        "lib/efi_loader/helloworld.efi"
      ];
      fip = true;
      extraConfig = ''
        # bootflow scan -b is gated on BOOTSTD_FULL (cmd/bootflow.c rejects
        # flags otherwise); BOOTSTD_DEFAULTS and EFI_LOADER come from the
        # shared main config.  The defconfig also states these explicitly.
        CONFIG_BOOTSTD_FULL=y
        CONFIG_BOOTCOMMAND="bootflow scan -b"
        # The internal ePHY needs the MDIO mux at 0x3009800 to be selected;
        # U-Boot's mdio-mux-mmioreg driver handles that.
        CONFIG_DM_MDIO=y
        CONFIG_DM_MDIO_MUX=y
        CONFIG_MDIO_MUX_MMIOREG=y
        # Never persist the environment: no eMMC/SPI writes from this build.
        CONFIG_ENV_IS_NOWHERE=y
        # CONFIG_ENV_IS_IN_MMC is not set
        # CONFIG_ENV_IS_IN_FAT is not set
        # CONFIG_ENV_IS_IN_EXT4 is not set
        # CONFIG_ENV_IS_IN_SPI_FLASH is not set
      '';
    };
    # Known-good Oz64 vendor chain: the Armbian 2021.10 ARM64 FIP, byte-for-
    # byte unchanged, with no U-Boot build.  It is the EFI-capable fallback
    # while the 2026.07 port above is blocked after BL31; see
    # oz64/vendor/README.md.  RAM-only: never writes eMMC or SPI.
    oz64-vendor = {
      vendorFip = true;
      platforms = [ "aarch64-linux" ];
      filesToInstall = [ ];
    };
    rockpro64 = mkRK3399 { defconfig = "rockpro64-rk3399_defconfig"; };
    pinebook-pro = mkRK3399 { defconfig = "pinebook-pro-rk3399_defconfig"; };
    pinephone-pro = mkRK3399 { defconfig = "pinephone-pro-rk3399_defconfig"; };
    quartzpro64 = {
      defconfig = "quartzpro64-rk3588_defconfig";
      soc = "rk3588";
      crossSystem.config = "aarch64-unknown-linux-gnu";
      platforms = [ "aarch64-linux" ];
      env = pkgs: {
        BL31 = "${pkgs.armTrustedFirmwareRK3588}/bl31.elf";
        ROCKCHIP_TPL = pkgs.rkbin.TPL_RK3588;
      };
      filesToInstall = [
        "u-boot.itb"
        "idbloader.img"
        "u-boot-rockchip-usb471.bin"
        "u-boot-rockchip-usb472.bin"
      ];
      recovery = {
        payload = "u-boot.itb";
        extraFilesToInstall = [
          "u-boot-rockchip-usb471.bin"
          "u-boot-rockchip-usb472.bin"
        ];
        scan = "0 1 2";
      };
    };
    # Pine64 Quartz64 Zero (RK3566T, 1 GB LPDDR4).  The SPI NOR footprint is
    # unpopulated and its FSPI pins are shared with the eMMC, so - like the
    # QuartzPro64 - it boots a combined idbloader.img + u-boot.itb from eMMC
    # or microSD.  U-Boot 2026.10 has no Zero defconfig or DT; the carried
    # patch supplies them (see the ubootPatches comment above).  The carried
    # defconfig keeps the Model B SPI options, which are inert here (no SPI
    # flash) and whose u-boot-rockchip-spi.bin is not published.  Only the
    # USB 3.0 Type-A host port is wired, so there is no UMS recovery build: a
    # microSD card holding this image is the recovery path.
    quartz64-zero = {
      defconfig = "quartz64-zero-rk3566_defconfig";
      soc = "rk3566";
      crossSystem.config = "aarch64-unknown-linux-gnu";
      platforms = [ "aarch64-linux" ];
      env = pkgs: {
        BL31 = "${pkgs.armTrustedFirmwareRK3568}/bl31.elf";
        ROCKCHIP_TPL = pkgs.rkbin.TPL_RK3566;
      };
      filesToInstall = [
        "u-boot-rockchip.bin"
        "u-boot.itb"
        "idbloader.img"
      ];
    };
    pinephone = {
      defconfig = "pinephone_defconfig";
      soc = "sun50i-a64";
      crossSystem.config = "aarch64-unknown-linux-gnu";
      platforms = [ "aarch64-linux" ];
      env = pkgs: {
        BL31 = "${pkgs.armTrustedFirmwareAllwinner}/bl31.bin";
        # No crust SCP firmware (only needed for suspend-to-RAM, which we
        # don't use); /dev/null silences the missing-blob warning.
        SCP = "/dev/null";
      };
      filesToInstall = [ "u-boot-sunxi-with-spl.bin" ];
      recovery = {
        payload = "u-boot-sunxi-with-spl.bin";
        scan = "0 1 2";
      };
    };
    rpi1 = {
      defconfig = "rpi_defconfig";
      soc = "bcm2835";
      crossSystem.config = "armv6l-unknown-linux-gnueabihf";
      platforms = [ "armv6l-linux" ];
      filesToInstall = [ "u-boot.bin" ];
    };
    rpi4 = {
      defconfig = "rpi_4_defconfig";
      soc = "bcm2711";
      crossSystem.config = "aarch64-unknown-linux-gnu";
      platforms = [ "aarch64-linux" ];
      filesToInstall = [ "u-boot.bin" ];
      recovery = {
        payload = "u-boot.bin";
        # Single SD slot.
        scan = "0";
        # rpi_4_defconfig already enables the DWC2-OTG gadget stack, and the
        # shared recovery config supplies the UMS command.
      };
    };
    # Anbernic RG35XX/RG40XX family (Allwinner H700).  The H700 handhelds come
    # in two factory DRAM variants; the RG40XX-H this project targets is
    # LPDDR3, so it uses the LPDDR3 sibling of the mainline (LPDDR4)
    # anbernic_rg35xx_h700_defconfig.  No physical UART is wired, so the
    # console is a USB CDC-ACM gadget on the OTG port (see
    # patches/u-boot-sunxi-console-usbacm.patch and h700-harness/README.md).
    anbernic-rg40xx-h = {
      defconfig = "anbernic_rg35xx_h700_lpddr3_defconfig";
      soc = "sun50i-h616";
      crossSystem.config = "aarch64-unknown-linux-gnu";
      platforms = [ "aarch64-linux" ];
      env = pkgs: {
        BL31 = "${pkgs.armTrustedFirmwareAllwinnerH616}/bl31.bin";
      };
      extraConfig = ''
        # USB fastboot gadget so the harness can transfer the kernel over
        # fastboot instead of a slow ~43 MiB FEL write.  Kconfig's
        # USB_FUNCTION_FASTBOOT default only materialises under
        # ARCH_SUNXI && USB_MUSB_GADGET when olddefconfig runs, and nixpkgs
        # appends this file after make <defconfig> without re-running it, so
        # set the symbol explicitly.  We use the raw stage+oem-run path, not
        # Android boot images.
        CONFIG_USB_FUNCTION_FASTBOOT=y
        # Download buffer 0x42000000..0x46000000 (64 MiB) stays clear of
        # U-Boot proper's text base (0x4a000000), the DTB (0x4e000000) and
        # ramoops (0x4f000000); the 32 MiB FASTBOOT_BUF_SIZE default cannot
        # hold the ~43 MiB Image.
        CONFIG_FASTBOOT_BUF_ADDR=0x42000000
        CONFIG_FASTBOOT_BUF_SIZE=0x4000000
        CONFIG_FASTBOOT_OEM_RUN=y
        # After every reset fall straight into the fastboot gadget instead of
        # distro-booting: the harness's kernel/watchdog reset loop must land
        # back in a host-reachable recovery state with nobody typing into
        # U-Boot.  The single OTG UDC can only run one gadget at a time, so
        # first drop usbacm from the console (setenv stdin/stdout/stderr
        # triggers the CONSOLE_MUX callback that calls acm_stdio_stop ->
        # g_dnl_unregister, releasing the UDC) and then register the fastboot
        # gadget (cmd/fastboot.c do_fastboot_usb).  CONFIG_USE_BOOTCOMMAND is
        # set in the shared global config; CONFIG_BOOTCOMMAND overrides the
        # "run distro_bootcmd"/"bootflow scan" default that CONFIG_EFI_LOADER
        # + CONFIG_BOOTSTD_DEFAULTS would otherwise leave.  If `fastboot usb 0`
        # fails (e.g. no cable) it drops to a serial-only prompt with no
        # console; keeping this one-liner simple is deliberate - the harness
        # always has the cable attached.  CONFIG_BOOTDELAY stays 2 so the
        # countdown can still be interrupted into the usbacm shell.
        CONFIG_BOOTCOMMAND="setenv stdin serial; setenv stdout serial; setenv stderr serial; fastboot usb 0"
        # The sunxi WDT's timeout is a 4-bit field with a 16 s maximum, so the
        # driver clamps anything larger (60000 just becomes 16000 silently).
        # State 16000 explicitly so the register value the kernel adopts is
        # unambiguous and matches the ~16 s reset the initramfs relies on.
        # (WATCHDOG_AUTOSTART, which arms the watchdog, is in the shared
        # global config.)
        CONFIG_WATCHDOG_TIMEOUT_MSECS=16000
        # SD boot reads a persistent environment from /uboot.env on the
        # first FAT partition (CONFIG_ENV_IS_IN_FAT defaults to y for
        # ARCH_SUNXI && MMC).  A stale Anbernic/ROCKNIX env then runs
        # distro_bootcmd and hangs, whereas FEL boot is card-less and uses
        # the built-in default env.  Drop all persistent-env backends so
        # both paths start from the same default env and never touch the
        # card.  (ENV_IS_DEFAULT would select NOWHERE once every ENV_IS_IN_*
        # is off; set it explicitly rather than rely on that.)
        CONFIG_ENV_IS_NOWHERE=y
        # CONFIG_ENV_IS_IN_FAT is not set
        # A short pause so autoboot can be interrupted into the usbacm
        # console.
        CONFIG_BOOTDELAY=2
      '';
      filesToInstall = [ "u-boot-sunxi-with-spl.bin" ];
    };
    rn102 = {
      defconfig = "rn102_defconfig";
      soc = "armada-370";
      crossSystem.config = "armv7l-unknown-linux-gnueabihf";
      platforms = [ "armv7l-linux" ];
      filesToInstall = [
        "u-boot-with-spl.kwb"
        "u-boot.bin"
      ];
    };
  };

  mkCrossPkgs = crossSystem:
    import nixpkgs {
      inherit crossSystem;
      config.allowUnfree = true;
    };

  opteeOSRK3399 = let
    pkgs = mkCrossPkgs { config = "aarch64-unknown-linux-gnu"; };
  in pkgs.buildOptee {
    platform = "rockchip-rk3399";
    extraMeta.platforms = [ "aarch64-linux" ];
  };

  mkUBoot = name: board:
    let buildPkgs = if board ? crossSystem
                    then mkCrossPkgs board.crossSystem
                    else pkgs;
    in buildPkgs.buildUBoot ({
      src = ubootSrc;
      version = "2026.10";
      defconfig = board.defconfig;
      extraMeta.platforms = board.platforms;
      extraConfig = mkConfig {
        inherit (board) soc;
        role = "main";
        extra = board.extraConfig or "";
      };
      patches = [ ];
      extraPatches = [ ];
      filesToInstall = board.filesToInstall;
    } // optionalAttrs (board ? env) {
      env = board.env buildPkgs;
    });

  # Wrap a board's U-Boot as LOADER_2ND in the working Armbian ARM64 FIP.
  # The FIP's BL2/BL31 are the vendor SG2000 FSBL and TF-A; only the payload
  # is replaced.  The base FIP is the Armbian Duo S ARM64 26.11.0-trunk.108
  # fip.bin (sha256 382296a757e14070fc956fe348d6f0e4d3efabb07208e8e56117f66dcfd01061);
  # it is kept in oz64/fip/ with provenance in oz64/README.md.
  mkFip = name: board: let
    uboot = mkUBoot name board;
  in pkgs.runCommand "${name}-fip" {
    nativeBuildInputs = [ pkgs.python3 ];
  } ''
    mkdir -p "$out" work
    cp ${./oz64/fip/armbian-duos-arm64.fip} work/base.fip
    cp ${uboot}/u-boot-dtb.bin work/u-boot-dtb.bin
    cp ${./oz64/fip/make_fip.py} work/make_fip.py
    cp ${./oz64/fip/fiptool.py} work/fiptool.py
    chmod u+w work/*
    (cd work && python3 make_fip.py base.fip u-boot-dtb.bin fip.oz64 lzma)
    cp work/fip.oz64 "$out/fip.oz64"
  '';

  # A vendorFip board ships the known-good FIP unchanged; it performs no
  # U-Boot build.  fips.oz64-vendor/fip.oz64-vendor is the same bytes as the
  # Armbian source, so the EFI-capable 2021.10 chain can always be recovered.
  vendorFipBoards = pkgs.lib.filterAttrs (name: board: board ? vendorFip) boards;

  mkVendorFip = name: board:
    pkgs.runCommand "${name}-fip" { } ''
      mkdir -p "$out"
      cp ${./oz64/fip/armbian-duos-arm64.fip} "$out/fip.${name}"
      (cd "$out" && sha256sum "fip.${name}" > "fip.${name}.sha256")
      cp -a ${./oz64/rom-usb} "$out/rom-usb"
      chmod -R u+w "$out/rom-usb"
    '';

  fipBoards = pkgs.lib.filterAttrs (name: board: board ? fip) boards;
  fips = builtins.mapAttrs mkFip fipBoards
    // builtins.mapAttrs mkVendorFip vendorFipBoards;

  # EFI proof payloads and a raw-FAT ESP for the vendor target.  The ESP is
  # deliberately not GPT: vendor U-Boot 2021.10 has EFI_PARTITION disabled.
  # It is an artifact for future eMMC/SD testing, not something this target
  # writes to the board.
  oz64VendorEsp = pkgs.runCommand "oz64-vendor-esp" {
    nativeBuildInputs = with pkgs; [ dosfstools mtools ];
  } ''
    mkdir -p esp/EFI/BOOT esp/loader
    cp ${./oz64/efi/systemd-bootaa64.efi} esp/EFI/BOOT/BOOTAA64.EFI
    cat > esp/loader/loader.conf <<EOF
    timeout 5
    console-mode max
    EOF
    cat > esp/README.txt <<EOF
    Oz64 vendor EFI test image.  Raw FAT, no partition table (vendor U-Boot
    2021.10 has EFI_PARTITION disabled).  Contains systemd-boot but no loader
    entries or kernel.  Do not write this to the board's eMMC or SPI flash.
    EOF
    truncate -s 32M esp.img
    mkfs.vfat -n OZ64ESP esp.img
    mcopy -s -i esp.img esp/* ::/
    fsck.vfat -vn esp.img > /dev/null
    mkdir -p "$out"
    cp esp.img "$out/esp.img"
  '';

  oz64VendorBootScr = pkgs.runCommand "oz64-vendor-boot.scr" {
    nativeBuildInputs = [ pkgs.ubootTools ];
  } ''
    mkdir -p "$out"
    mkimage -A arm64 -T script -C none -n "Oz64 vendor EFI boot" \
      -d ${./oz64/vendor/boot.cmd} "$out/boot.scr"
  '';

  # A board's `recovery` build: same defconfig/toolchain/env as the normal
  # image, but configured to boot into a UMS session instead of booting the
  # OS.  Only the bootloader image that is flashed in place of the normal one
  # (board.recovery.payload) is produced.
  mkRecovery = name: board:
    let buildPkgs = if board ? crossSystem
                    then mkCrossPkgs board.crossSystem
                    else pkgs;
        recovery = board.recovery;
    in buildPkgs.buildUBoot ({
      src = ubootSrc;
      version = "2026.10";
      defconfig = board.defconfig;
      extraMeta.platforms = board.platforms;
      extraConfig = mkConfig {
        inherit (board) soc;
        role = "recovery";
        extra = recovery.config or "";
      } + mkUmsBootCmd recovery.scan;
      patches = [ ];
      extraPatches = [ ];
      filesToInstall = [ recovery.payload ] ++ (recovery.extraFilesToInstall or [ ]);
    } // optionalAttrs (board ? env) {
      env = board.env buildPkgs;
    });

  # The files that go in a board's release tarball: the normal build's output
  # plus, for boards that have a recovery image, that image renamed to make
  # its purpose obvious.
  mkFirmwareDir = name: board:
    pkgs.runCommand "${name}-firmware" { } (
      if board ? vendorFip then ''
        mkdir -p "$out"
        cp -a ${fips.${name}}/. "$out"/
        chmod -R u+w "$out"
        mkdir -p "$out/efi"
        cp ${./oz64/efi/helloworld.efi} "$out/efi/helloworld.efi"
        cp ${./oz64/efi/systemd-bootaa64.efi} "$out/efi/systemd-bootaa64.efi"
        cp ${./oz64/efi/SOURCE.md} "$out/efi/SOURCE.md"
        cp ${oz64VendorEsp}/esp.img "$out/esp.img"
        cp ${oz64VendorBootScr}/boot.scr "$out/boot.scr"
        cp ${./oz64/vendor/boot.cmd} "$out/boot.cmd"
        cp ${./oz64/vendor/README.md} "$out/README.md"
      '' else if board ? recovery then ''
        mkdir -p "$out"
        cp -a ${mkUBoot name board}/. "$out"/
        chmod -R u+w "$out"
        cp -a ${mkRecovery name board}/${board.recovery.payload} \
          "$out/${name}-boot-to-ums-${board.recovery.payload}"
      '' else if board ? fip then ''
        mkdir -p "$out"
        cp -a ${mkUBoot name board}/. "$out"/
        chmod -R u+w "$out"
        cp -a ${fips.${name}}/fip.oz64 "$out/fip.oz64"
        cp -a ${./oz64/rom-usb} "$out/rom-usb"
        chmod -R u+w "$out/rom-usb"
        mkdir -p "$out/fallback"
        cp ${./oz64/fip/armbian-duos-arm64.fip} \
          "$out/fallback/armbian-duos-arm64.fip"
      '' else ''
        ln -s ${mkUBoot name board} "$out"
      ''
    );

  mkTarball = name: board:
    pkgs.runCommand "${name}-firmware.tar.gz" {
      nativeBuildInputs = [ pkgs.gnutar ];
    } ''
      tar -chzf "$out" -C "${mkFirmwareDir name board}" .
    '';

  # Boards that publish the new split artifacts (see README "Ideal path"):
  # the early stage for SPI NOR and the FIT payloads separately.
  splitBoards = pkgs.lib.filterAttrs (name: board: board ? split) boards;
  nonSplitBoards = pkgs.lib.filterAttrs (name: board: !(board ? split)) boards;

  # Publish a subset of a u-boot build's installed files as an artifact
  # directory.  buildUBoot installs files flat (by basename), so each file is
  # picked by basename from the build output.
  mkArtifact = name: kind: build: files:
    pkgs.runCommand "${name}-${kind}" { } ''
      mkdir -p "$out"
      ${pkgs.lib.concatMapStringsSep "" (file: ''
        cp "${build}/${baseNameOf file}" "$out/"
      '') files}
    '';

  # - spi: what the SoC BootROM loads from SPI NOR (TPL+SPL and the board DT)
  # - payload: the FIT the SPL loads from the eMMC boot partition
  # - payloadRecovery: the FIT the SPL loads from an SD card (recovery only)
  spi = builtins.mapAttrs (name: board:
    mkArtifact name "spi" (mkUBoot name board) board.split.spi) splitBoards;
  payload = builtins.mapAttrs (name: board:
    mkArtifact name "payload" (mkUBoot name board) [ board.split.payload ]) splitBoards;
  payloadRecovery = builtins.mapAttrs (name: board:
    mkArtifact name "payload-recovery" (mkRecovery name board)
      [ board.recovery.payload ]) splitBoards;

  firmware = builtins.mapAttrs (name: board:
    if board ? vendorFip then mkFirmwareDir name board
    else mkUBoot name board) nonSplitBoards;
  recoveryBoards = pkgs.lib.filterAttrs (name: board: board ? recovery) nonSplitBoards;
  recovery = builtins.mapAttrs mkRecovery recoveryBoards;

  # A split board's release tarball holds the three artifact classes.
  tarballs = pkgs.linkFarm "tarballs" (
    mapAttrsToList (name: board:
      let
        path = if board ? split then let
          spiDir = spi.${name};
          payloadDir = payload.${name};
          recoveryDir = payloadRecovery.${name};
        in pkgs.runCommand "${name}-firmware.tar.gz" {
          nativeBuildInputs = [ pkgs.gnutar ];
        } ''
          mkdir -p root/spi root/payload root/recovery
          cp -a ${spiDir}/. root/spi/
          cp -a ${payloadDir}/. root/payload/
          cp -a ${recoveryDir}/. root/recovery/
          tar -chzf "$out" -C root .
        '' else mkTarball name board;
      in {
        name = "${name}-firmware.tar.gz";
        inherit path;
      }) boards);
  checks = {
    qemu-boot = (import ./tests/qemu-boot.nix { inherit pkgs; }).qemuBoot;
    systemd-boot = (import ./tests/systemd-boot.nix { inherit pkgs; }).ubootSystemdBoot;
    optee = (import ./tests/optee.nix { inherit pkgs; }).opteeTest;
    oz64-fip = (import ./tests/oz64-fip.nix { inherit pkgs; }).oz64Fip;
    oz64-vendor-fip =
      (import ./tests/oz64-vendor-fip.nix { inherit pkgs; }).oz64VendorFip;
    quartz64-zero =
      (import ./tests/quartz64-zero.nix { inherit pkgs; }).quartz64Zero;
  };
in
  { inherit firmware recovery fips spi payload payloadRecovery tarballs checks opteeOSRK3399; }
