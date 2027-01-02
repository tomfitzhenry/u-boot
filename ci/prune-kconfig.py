#!/usr/bin/env python3
"""Systematically find superfluous Kconfig lines in a board's extraConfig.

Usage:
  ./ci/prune-kconfig.py <board> [--role efi|fastboot]

For each line in the board's evaluated extraConfig, this script tests whether
omitting that line produces an identical .config after `make <defconfig>` +
`make olddefconfig`. Any line whose removal leaves .config unchanged is
superfluous.
"""

import argparse
import json
import subprocess
import sys
import tempfile
from pathlib import Path


def eval_board(repo: Path, board: str, role: str) -> dict:
    eval_attr = "efiEvals" if role == "efi" else "fastbootEvals"
    expr = f"""
    let
      flake = builtins.getFlake (toString {repo});
      rb = flake.legacyPackages.${{builtins.currentSystem}};
      e = rb.{eval_attr}.{board};
    in {{
      defconfig = e.config.build.defconfig;
      extraConfig = e.config.build.extraConfig;
    }}
    """
    out = subprocess.check_output(
        ["nix", "eval", "--impure", "--json", "--expr", expr],
        text=True,
    )
    return json.loads(out)


def resolve_config(repo: Path, build_dir: Path, defconfig: str, lines: list[str]) -> str:
    subprocess.run(
        ["make", "-s", f"O={build_dir}", defconfig],
        cwd=repo,
        check=True,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    cfg_path = build_dir / ".config"
    with cfg_path.open("a") as f:
        f.write("\n")
        for line in lines:
            f.write(line + "\n")
    subprocess.run(
        ["make", "-s", f"O={build_dir}", "olddefconfig"],
        cwd=repo,
        check=True,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    return cfg_path.read_text()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("board", help="Board name (e.g. rpi4, rockpro64, rn102)")
    parser.add_argument("--role", choices=["efi", "fastboot"], default="efi")
    args = parser.parse_args()

    repo = Path(__file__).resolve().parent.parent
    info = eval_board(repo, args.board, args.role)
    defconfig = info["defconfig"]
    lines = [l for l in info["extraConfig"].splitlines() if l.strip()]

    print(f"Board: {args.board} ({args.role}), defconfig: {defconfig}, {len(lines)} extraConfig lines")

    with tempfile.TemporaryDirectory(prefix="uboot-kconfig-") as tmp:
        build_dir = Path(tmp)
        ref = resolve_config(repo, build_dir, defconfig, lines)

        superfluous = []
        effective = []
        for i, line in enumerate(lines):
            candidate = lines[:i] + lines[i + 1 :]
            cfg = resolve_config(repo, build_dir, defconfig, candidate)
            if cfg == ref:
                superfluous.append(line)
            else:
                effective.append(line)

    print(f"\nEffective ({len(effective)}):")
    for l in effective:
        print(f"  + {l}")

    print(f"\nSuperfluous ({len(superfluous)}):")
    for l in superfluous:
        print(f"  - {l}")

    return 0


if __name__ == "__main__":
    sys.exit(main())
