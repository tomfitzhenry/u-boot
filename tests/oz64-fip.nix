# Host-side check for the Oz64 FIP: verify the CVITEK headers, unpack the
# LZMA LOADER_2ND and confirm it is the row-boot U-Boot for this board.
{ pkgs
, row-boot ? import ../.
}:

{
  oz64Fip = pkgs.runCommand "oz64-fip-check" {
    nativeBuildInputs = [ pkgs.python3 ];
  } ''
    cp ${row-boot.fips.oz64}/fip.oz64 .
    python3 - <<'PY'
import lzma
import struct
from pathlib import Path

b = Path("fip.oz64").read_bytes()
assert b[:8] == b"CVBL01\n\0", "missing CVBL01"
param2 = struct.unpack_from("<I", b, 0xE0)[0]
assert b[param2:param2 + 8] == b"CVLD02\n\0", "missing CVLD02"

ld = b[0x15a00:]
assert ld[4:8] == b"B3MA", "LOADER_2ND is not LZMA"
size = struct.unpack_from("<I", ld, 12)[0]
assert struct.unpack_from("<Q", ld, 16)[0] == 0x801fffe0, "bad run address"
# The 32-byte wrapper sits at 0x801fffe0 and its B (+0x20) enters 0x80200000.
assert struct.unpack_from("<I", ld, 0)[0] == 0x14000008, "wrapper does not branch to +0x20"
uboot = lzma.LZMADecompressor(format=lzma.FORMAT_ALONE).decompress(ld[32:size])
assert uboot[0:4] == b"\x0a\x00\x00\x14", "not an AArch64 U-Boot image"
# U-Boot is linked at the page-aligned 0x80200000, exactly where the wrapper
# enters; non-page-aligned text bases break adrp/add after relocation.
assert struct.unpack_from("<Q", uboot, 8)[0] == 0x80200000, "bad U-Boot text base"
for needle in (b"U-Boot 2026.07", b"bootflow", b"bootefi", b"Pine64 Oz64"):
    assert needle in uboot, needle
print("FIP OK:", len(b), "bytes;", len(uboot), "bytes U-Boot")
PY
    touch $out
  '';
}
