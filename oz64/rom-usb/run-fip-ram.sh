#!/usr/bin/env bash
# Load a CVITEK ARM64 FIP (vendor BL2/BL31 + our U-Boot) over the SG2000
# BootROM USB downloader and execute it entirely from RAM.
#
# This never issues CVI_USB_PROGRAM, CVI_USB_REBOOT, CVI_USB_UBREAK or any
# other storage-programming command: no eMMC, SPI flash or NAND is written.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$ROOT/cv181x_rom_usb_download_patient.py"
MAGIC="$ROOT/cv_dl_magic.bin"
FIP="${1:-fip.oz64}"

usage() {
  cat <<USAGE
Usage: $0 [FIP]

  FIP   CVITEK FIP to run from RAM (default: ./fip.oz64)

Start this before power-on/reset.  The ROM's USB window is short; if the
loader cannot catch it, hold UPDATE or pull UART0_TX low at reset.
Console: the board's UART0 USB-C port, 115200 8N1.
No storage is written.
USAGE
}

[[ "${1:-}" == "-h" || "${1:-}" == "--help" ]] && { usage; exit 0; }
[[ -f "$FIP" ]] || { echo "missing FIP: $FIP" >&2; usage >&2; exit 1; }
[[ -f "$SCRIPT" && -f "$MAGIC" ]] || { echo "missing ROM downloader files in $ROOT" >&2; exit 1; }

# The downloader is ROM-only.  Refuse to continue if that ever changes.
if grep -nE 'CVI_USB_PROGRAM|CVI_USB_REBOOT|CVI_USB_UBREAK|CVI_USB_S2D|uboot_usb_download|CviBurn' "$SCRIPT" >/dev/null; then
  echo "refusing: $SCRIPT contains storage-programming/reboot commands" >&2
  exit 1
fi

python3 - "$FIP" <<'PY'
import struct
import sys
from pathlib import Path

b = Path(sys.argv[1]).read_bytes()
if b[:8] != b"CVBL01\n\0":
    raise SystemExit("not a CVITEK FIP: bad CVBL01 magic")
param2 = struct.unpack_from("<I", b, 0xE0)[0]
if b[param2:param2 + 8] != b"CVLD02\n\0":
    raise SystemExit(f"not a CVITEK FIP: bad CVLD02 param2 at 0x{param2:x}")
print(f"FIP: {len(b)} bytes, CVBL01 at 0x0, CVLD02 param2 at 0x{param2:x}")
PY

if ! python3 -c 'import serial' >/dev/null 2>&1; then
  cat >&2 <<EOF
python3 lacks pyserial.  Run:
  nix-shell "$ROOT/shell.nix" --run 'FIP=$FIP $ROOT/run-fip-ram.sh $FIP'
