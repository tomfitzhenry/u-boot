# `tomfitzhenry/u-boot` — U-Boot Integration Tree

This repository maintains custom U-Boot patches across lab and fleet boards on
top of mainline U-Boot (`https://github.com/u-boot/u-boot`) as independent,
upstreamable feature branches integrated into `lab/integration` using
[`ci/integrate.py`](ci/integrate.py) (`git merge-tree` and `git replay`).

## Branch Taxonomy & Hygiene Rules

Branch discovery is configured in [`ci/integrate.toml`](ci/integrate.toml):

- **Upstreamable topic branches:**
  - `dts/<board>`: Device tree additions and `-u-boot.dtsi` overrides
  - `soc/<vendor>/<topic>`: SoC SPL, Kconfig, environment, and platform support
  - `drv/<subsystem>/<topic>`: Subsystem drivers (video, PHY, PMIC, DDR)
  - `fix/<subsystem>/<topic>`: Targeted driver/platform bugfixes
  - `feat/<topic>`: New features
  - `board/<vendor>/<board>`: Full board bring-up directories and defconfigs
  - `doc/<subsystem>/<topic>`: Upstream documentation improvements
  - Keep commits linear with `Signed-off-by:` trailers and avoid touching
    CI/Nix/agent files (`README.md`, `flake.nix`, `ci/`, `.github/`).
- **Non-upstream local branches:**
  - `local-<topic>`: Lab-specific policy overrides and synthetic QEMU test
    targets (`local-rk3399-sd-first-boot`, `local-qemu-arm64-spl`)
  - `local-ci` (`merge_only`): Owns `README.md`, [`ci/`](ci/),
    [`flake.nix`](flake.nix), and `.github/workflows/`. Never rebased during
    upstream rebases.
- **Integration branch:**
  - `lab/integration`: In-memory `--no-ff` merge weave of all discovered leaf
    branches plus `local-ci` on top of `upstream/base`.

## Day-to-Day Workflows

Enter the development shell (`path:./ci` evaluates quickly without copying the
U-Boot tree into `/nix/store`):

```bash
nix develop path:./ci
```

### Integrating & checking status

```bash
./ci/integrate.py status
./ci/integrate.py verify
./ci/integrate.py apply
```

### Sending a feature branch upstream with `b4`

```bash
git checkout drv/video/dw-hdmi-avi-infoframe
b4 prep --enroll-base upstream/base
b4 send
```

### Rebasing onto a newer U-Boot release

```bash
./ci/integrate.py rebase v2027.01-rc1
```

`ci/integrate.py rebase` replays all non-`merge_only` leaf branches onto the new
base with `git replay --contained`, automatically drops branches whose commits
have all landed upstream, updates `upstream/base`, and rebuilds
`lab/integration`.

### Running verification locally

- **Integrator unit tests, `mypy --strict`, and `ruff`:**
  ```bash
  nix flake check path:./ci -L
  ```
- **Multi-board cross-compile, signing, and QEMU SPL boot verification:**
  ```bash
  nix develop path:./ci --command ./ci/verify-uboot.sh
  ```
