# Oz64 EFI test payloads

These are the EFI binaries produced during the earlier Oz64 bring-up.  They
are committed because the vendor 2021.10 U-Boot is the only chain that reaches
an EFI prompt on this board right now, and rebuilding them would make the
vendor fallback depend on the crashing 2026.07 U-Boot or on a full
cross-compiled systemd.

| File | Size | sha256 | Origin |
|------|------|--------|--------|
| `helloworld.efi` | 16,670 | `0f4ba4d8b54a3b94ea460a607a76264744bf7b46347a929ee4b07cdb050c50fe` | U-Boot's `lib/efi_loader/helloworld.efi` from the row-boot 2026.07 Oz64 build |
| `systemd-bootaa64.efi` | 176,640 | `5e73748b40a4650320f4808efbeccbd83dd1fdd90ad8f93bff5b6bdde23a91c5` | nixpkgs `systemd` 261.3 (`lib/systemd/boot/efi/systemd-bootaa64.efi`) |

Both are PE32+ AArch64 EFI applications (`IMAGE_FILE_MACHINE_ARM64`,
`0xaa64`).  `checks.oz64-vendor-fip` re-validates the PE header and the hashes
from the committed copies.

`helloworld.efi` is the proof payload: it prints a banner and exits back to
U-Boot.  `systemd-bootaa64.efi` is included for the eventual systemd-boot
work, but with no loader entries and no writable ESP it only shows its
fallback menu.
