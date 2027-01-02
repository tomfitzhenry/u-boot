# Host-side check for the Oz64 vendor fallback: confirm the packaged FIP is
# the known-good Armbian 2021.10 image (CVITEK headers, sha256, LZMA
# LOADER_2ND) and that it really carries the EFI-capable vendor U-Boot.  Also
# verify the committed EFI proof payloads are AArch64 PE32+ applications.
{ pkgs
, row-boot ? import ../.
}:

{
  oz64VendorFip = pkgs.runCommand "oz64-vendor-fip-check" {
    nativeBuildInputs = [ pkgs.python3 ];
  } ''
    cp ${row-boot.firmware.oz64-vendor}/fip.oz64-vendor .
    cp ${row-boot.firmware.oz64-vendor}/fip.oz64-vendor.sha256 .
    cp ${row-boot.firmware.oz64-vendor}/efi/helloworld.efi helloworld.efi
    cp ${row-boot.firmware.oz64-vendor}/efi/systemd-bootaa64.efi systemd-bootaa64.efi
    python3 - <<'PY'
import hashlib
import lzma
import struct
from pathlib import Path

EXPECTED = "382296a757e14070fc956fe348d6f0e4d3efabb07208e8e56117f66dcfd01061"

b = Path("fip.oz64-vendor").read_bytes()
assert hashlib.sha256(b).hexdigest() == EXPECTED, "vendor FIP sha256 changed"
assert len(b) == 303616, f"unexpected FIP size: {len(b)}"
assert Path("fip.oz64-vendor.sha256").read_text().split()[0] == EXPECTED, \
    "fip.oz64-vendor.sha256 does not match the FIP"
assert b[:8] == b"CVBL01\n\0", "missing CVBL01"
param2 = struct.unpack_from("<I", b, 0xE0)[0]
assert b[param2:param2 + 8] == b"CVLD02\n\0", "missing CVLD02"

ld = b[0x15a00:]
assert ld[4:8] == b"B3MA", "LOADER_2ND is not LZMA"
size = struct.unpack_from("<I", ld, 12)[0]
assert struct.unpack_from("<Q", ld, 16)[0] == 0x80200000, "bad run address"
uboot = lzma.LZMADecompressor(format=lzma.FORMAT_ALONE).decompress(ld[32:size])
assert b"U-Boot 2021.10" in uboot, "not the vendor U-Boot 2021.10"
assert b"bootefi" in uboot, "vendor U-Boot lacks bootefi"
# Document the limitations the vendor fallback works around.
assert b"bootflow" not in uboot, "vendor U-Boot unexpectedly has bootflow"
assert b"wget" not in uboot, "vendor U-Boot unexpectedly has wget"

for name in ("helloworld.efi", "systemd-bootaa64.efi"):
    efi = Path(name).read_bytes()
    pe = struct.unpack_from("<I", efi, 0x3C)[0]
    assert efi[pe:pe + 4] == b"PE\0\0", f"{name}: missing PE signature"
    machine = struct.unpack_from("<H", efi, pe + 4)[0]
    assert machine == 0xAA64, f"{name}: not AArch64 (machine 0x{machine:04x})"

print("vendor FIP OK:", len(b), "bytes;", len(uboot), "bytes U-Boot 2021.10")
print("EFI apps OK: helloworld.efi, systemd-bootaa64.efi (AArch64 PE32+)")
PY
    touch $out
  '';
}
