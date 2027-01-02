{
  nixpkgs,
  system,
}:
let
  pkgs = import nixpkgs { inherit system; };
  inherit (pkgs.lib) filterAttrs mapAttrs mapAttrsToList;

  inherit (import ./modules/eval.nix { inherit nixpkgs system; }) evalBoard;

  # Board modules: one file per target board under ci/modules/boards/.
  boardModules = {
    qemu-aarch64 = ./modules/boards/qemu-aarch64.nix;
    qemu-x86_64 = ./modules/boards/qemu-x86_64.nix;
    oz64 = ./modules/boards/oz64.nix;
    rockpro64 = ./modules/boards/rockpro64.nix;
    pinebook-pro = ./modules/boards/pinebook-pro.nix;
    pinephone-pro = ./modules/boards/pinephone-pro.nix;
    quartzpro64 = ./modules/boards/quartzpro64.nix;
    quartz64-zero = ./modules/boards/quartz64-zero.nix;
    pinephone = ./modules/boards/pinephone.nix;
    rpi1 = ./modules/boards/rpi1.nix;
    rpi4 = ./modules/boards/rpi4.nix;
    anbernic-rg40xx-h = ./modules/boards/anbernic-rg40xx-h.nix;
    rn102 = ./modules/boards/rn102.nix;
  };

  # Evaluate each board for role = "efi" and (when supported) role = "fastboot".
  efiEvals = mapAttrs (_: board: evalBoard { inherit board; role = "efi"; }) boardModules;
  fastbootEvals = mapAttrs
    (name: _: evalBoard { board = boardModules.${name}; role = "fastboot"; })
    (filterAttrs (_: e: e.config.fastboot.supported) efiEvals);

  # Expose opteeOSRK3399 for tests/optee.nix compatibility.
  opteeOSRK3399 =
    let
      aarch64Pkgs = import nixpkgs {
        localSystem = system;
        crossSystem.config = "aarch64-unknown-linux-gnu";
        config.allowUnfree = true;
      };
    in
    aarch64Pkgs.buildOptee {
      platform = "rockchip-rk3399";
      extraMeta.platforms = [ "aarch64-linux" ];
    };

  # Wrap Oz64's U-Boot as LOADER_2ND in the working Armbian ARM64 FIP.
  mkFip = name: uboot:
    pkgs.runCommand "${name}-fip" {
      nativeBuildInputs = [ pkgs.python3 ];
    } ''
      mkdir -p "$out" work
      cp ${../oz64/fip/armbian-duos-arm64.fip} work/base.fip
      cp ${uboot}/u-boot-dtb.bin work/u-boot-dtb.bin
      cp ${../oz64/fip/make_fip.py} work/make_fip.py
      cp ${../oz64/fip/fiptool.py} work/fiptool.py
      chmod u+w work/*
      (cd work && python3 make_fip.py base.fip u-boot-dtb.bin fip.oz64 lzma)
      cp work/fip.oz64 "$out/fip.oz64"
    '';

  mkVendorFip = name:
    pkgs.runCommand "${name}-fip" { } ''
      mkdir -p "$out"
      cp ${../oz64/fip/armbian-duos-arm64.fip} "$out/fip.${name}"
      (cd "$out" && sha256sum "fip.${name}" > "fip.${name}.sha256")
      cp -a ${../oz64/rom-usb} "$out/rom-usb"
      chmod -R u+w "$out/rom-usb"
    '';

  fips = {
    oz64 = mkFip "oz64" efiEvals.oz64.config.build.uboot;
    oz64-vendor = mkVendorFip "oz64-vendor";
  };

  oz64VendorEsp = pkgs.runCommand "oz64-vendor-esp" {
    nativeBuildInputs = with pkgs; [ dosfstools mtools ];
  } ''
    mkdir -p esp/EFI/BOOT esp/loader
    cp ${../oz64/efi/systemd-bootaa64.efi} esp/EFI/BOOT/BOOTAA64.EFI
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
      -d ${../oz64/vendor/boot.cmd} "$out/boot.scr"
  '';

  mkArtifact = name: kind: build: files:
    pkgs.runCommand "${name}-${kind}" { } ''
      mkdir -p "$out"
      ${pkgs.lib.concatMapStringsSep "" (file: ''
        cp "${build}/${baseNameOf file}" "$out/"
      '') files}
    '';

  splitEvals = filterAttrs (_: e: e.config.spiBoot.enable) efiEvals;
  nonSplitEvals = filterAttrs (_: e: !e.config.spiBoot.enable) efiEvals;

  spi = mapAttrs (name: e:
    mkArtifact name "spi" e.config.build.uboot e.config.spiBoot.spiFiles) splitEvals;
  payload = mapAttrs (name: e:
    mkArtifact name "payload-efi" e.config.build.uboot [ e.config.spiBoot.payloadFile ]) splitEvals;
  payloadFastboot = mapAttrs (name: e:
    mkArtifact name "payload-fastboot" fastbootEvals.${name}.config.build.uboot
      [ fastbootEvals.${name}.config.fastboot.payload ]) splitEvals;

  oz64VendorEfi = pkgs.runCommand "oz64-vendor-efi" { } ''
    mkdir -p "$out"
    cp -a ${fips.oz64-vendor}/. "$out"/
    chmod -R u+w "$out"
    mkdir -p "$out/efi"
    cp ${../oz64/efi/helloworld.efi} "$out/efi/helloworld.efi"
    cp ${../oz64/efi/systemd-bootaa64.efi} "$out/efi/systemd-bootaa64.efi"
    cp ${../oz64/efi/SOURCE.md} "$out/efi/SOURCE.md"
    cp ${oz64VendorEsp}/esp.img "$out/esp.img"
    cp ${oz64VendorBootScr}/boot.scr "$out/boot.scr"
    cp ${../oz64/vendor/boot.cmd} "$out/boot.cmd"
    cp ${../oz64/vendor/README.md} "$out/README.md"
  '';

  efi =
    mapAttrs (_: e: e.config.build.uboot) nonSplitEvals
    // { oz64-vendor = oz64VendorEfi; };

  fastboot = mapAttrs (_: e: e.config.build.uboot) fastbootEvals;

  mkBoardDir = name: e:
    pkgs.runCommand "${name}-images" { } (
      if name == "oz64" then ''
        mkdir -p "$out"
        cp -a ${e.config.build.uboot}/. "$out"/
        chmod -R u+w "$out"
        cp -a ${fips.oz64}/fip.oz64 "$out/fip.oz64"
        cp -a ${../oz64/rom-usb} "$out/rom-usb"
        chmod -R u+w "$out/rom-usb"
        mkdir -p "$out/fallback"
        cp ${../oz64/fip/armbian-duos-arm64.fip} "$out/fallback/armbian-duos-arm64.fip"
      '' else if e.config.fastboot.supported then ''
        mkdir -p "$out"
        cp -a ${e.config.build.uboot}/. "$out"/
        chmod -R u+w "$out"
        cp -a ${fastbootEvals.${name}.config.build.uboot}/${fastbootEvals.${name}.config.fastboot.payload} \
          "$out/${name}-fastboot-${fastbootEvals.${name}.config.fastboot.payload}"
      '' else ''
        ln -s ${e.config.build.uboot} "$out"
      ''
    );

  mkTarball = name: dir:
    pkgs.runCommand "${name}-firmware.tar.gz" {
      nativeBuildInputs = [ pkgs.gnutar ];
    } ''
      tar -chzf "$out" -C "${dir}" .
    '';

  tarballs = pkgs.linkFarm "tarballs" (
    mapAttrsToList (name: e: {
      name = "${name}-firmware.tar.gz";
      path =
        if e.config.spiBoot.enable then
          pkgs.runCommand "${name}-firmware.tar.gz" {
            nativeBuildInputs = [ pkgs.gnutar ];
          } ''
            mkdir -p root/spi root/efi root/fastboot
            cp -a ${spi.${name}}/. root/spi/
            cp -a ${payload.${name}}/. root/efi/
            cp -a ${payloadFastboot.${name}}/. root/fastboot/
            tar -chzf "$out" -C root .
          ''
        else
          mkTarball name (mkBoardDir name e);
    }) efiEvals
    ++ [
      {
        name = "oz64-vendor-firmware.tar.gz";
        path = mkTarball "oz64-vendor" oz64VendorEfi;
      }
    ]
  );

  # Auto-generated documentation from the module system.
  optionsDoc = pkgs.nixosOptionsDoc {
    options =
      (pkgs.lib.evalModules {
        modules = [ ./modules/default.nix ];
        specialArgs = { inherit pkgs; };
      }).options;
  };

  boardsMd =
    let
      yn = b: if b then "yes" else "no";
      rows = mapAttrsToList (
        name: e:
        let
          c = e.config;
        in
        "| `${name}` | `${c.build.defconfig}` | `${c.env.storage}` | ${yn c.watchdog.enable} | ${yn c.optee.enable} | ${yn c.spiBoot.enable} | ${yn c.fastboot.supported} | ${c.fastboot.recoveryMethod} |"
      ) efiEvals;
    in
    pkgs.writeText "BOARDS.md" ''
      # Boards

      Generated from `ci/modules/boards/*.nix`.

      | Board | Defconfig | Env | Watchdog | OP-TEE | SPI Boot | Fastboot | Recovery / Fastboot Entry |
      |---|---|---|---|---|---|---|---|
      ${pkgs.lib.concatStringsSep "\n" rows}
    '';

  docs = pkgs.runCommand "uboot-docs" { } ''
    mkdir -p "$out"
    cp ${optionsDoc.optionsCommonMark} "$out/OPTIONS.md"
    cp ${boardsMd} "$out/BOARDS.md"
  '';

  selfAttrs = {
    inherit efi fastboot fips spi payload payloadFastboot tarballs docs opteeOSRK3399;
    inherit efiEvals fastbootEvals evalBoard;
  };

  checks = {
    qemu-boot = (import ../tests/qemu-boot.nix { inherit pkgs; row-boot = selfAttrs; }).qemuBoot;
    systemd-boot = (import ../tests/systemd-boot.nix { inherit pkgs; row-boot = selfAttrs; }).ubootSystemdBoot;
    optee = (import ../tests/optee.nix { inherit pkgs; row-boot = selfAttrs; }).opteeTest;
    oz64-fip = (import ../tests/oz64-fip.nix { inherit pkgs; row-boot = selfAttrs; }).oz64Fip;
    oz64-vendor-fip =
      (import ../tests/oz64-vendor-fip.nix { inherit pkgs; row-boot = selfAttrs; }).oz64VendorFip;
    quartz64-zero =
      (import ../tests/quartz64-zero.nix { inherit pkgs; row-boot = selfAttrs; }).quartz64Zero;
  };
in
selfAttrs // { inherit checks; }
