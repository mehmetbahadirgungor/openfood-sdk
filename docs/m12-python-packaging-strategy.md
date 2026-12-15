# M12.2 Python Multi-CPython Packaging Strategy

## Context and Problem Statement

The OpenFood Python SDK distributes three independent wheels:

| Package | Wheel Type | ABI Coupling |
| --- | --- | --- |
| `openfood` | Native PyO3 extension (`bindings/python`, `pyo3 = "=0.30.1"`, `features = ["extension-module"]`) | Version-specific CPython ABI (`cp3XX-cp3XX-<platform>`) |
| `openfood-off` | Pure Python wrapper + bundled C-ABI native shared library | CPython-version-independent (`py3-none-<platform>`) |
| `openfood-usda` | Pure Python wrapper + bundled C-ABI native shared library | CPython-version-independent (`py3-none-<platform>`) |

Because `openfood` declares `requires-python = ">=3.10"` without enabling PyO3's `abi3-py310` limited-API feature on accepted production candidate `b75a98ca416cdd6f2a08734ccca20b966de5b7c2`, a single `cp310-cp310` wheel only installs on CPython 3.10. Users on CPython 3.11, 3.12, 3.13, or 3.14 would fall back to source builds (requiring a Rust toolchain) unless matching CPython ABI wheels are published.

## Strategy for `0.1.0` (Zero Production Source Changes)

To preserve broad Python support (`>=3.10`) without mutating candidate `b75a98ca416cdd6f2a08734ccca20b966de5b7c2` or dropping older CPython versions:

1. **Dedicated Multi-CPython Matrix Workflow (`.github/workflows/m12-python-matrix.yml` + `scripts/test/m12-python-matrix.sh`):**
   - Runs on free standard public GitHub-hosted runners across all 6 desktop platforms (`linux-x64`, `linux-arm64`, `win-x64`, `win-arm64`, `osx-x64`, `osx-arm64`).
   - Builds the two CPython-version-independent provider wheels (`openfood_off-0.1.0-py3-none-<platform>.whl`, `openfood_usda-0.1.0-py3-none-<platform>.whl`) once per platform.
   - Builds and executes full clean installed-wheel consumer validation (`scripts/test/m12-installed.py python`) for every supported CPython minor version on that platform:
     - **Linux `x86_64` (`manylinux_2_34_x86_64`):** `cp310`, `cp311`, `cp312`, `cp313`, `cp314`
     - **Linux `aarch64` (`manylinux_2_34_aarch64`):** `cp310`, `cp311`, `cp312`, `cp313`, `cp314`
     - **Windows `x64` (`win_amd64`):** `cp310`, `cp311`, `cp312`, `cp313`, `cp314`
     - **Windows `ARM64` (`win_arm64`):** `cp311`, `cp312`, `cp313`, `cp314` *(upstream CPython never shipped official `win_arm64` installers for 3.10; CPython 3.10 reaches upstream EOL October 2026)*
     - **macOS `x86_64` (`macosx_13_0_x86_64`):** `cp310`, `cp311`, `cp312`, `cp313`, `cp314` (single-arch Mach-O, `minos 13.0`)
     - **macOS `arm64` (`macosx_13_0_arm64`):** `cp310`, `cp311`, `cp312`, `cp313`, `cp314` (single-arch Mach-O, `minos 13.0`)
   - Produces **29 verified `openfood` core ABI wheels + 12 verified `py3-none` provider wheels = 41 wheels**, each verified for `THIRD_PARTY_NOTICES.txt` byte-equality, exact platform tags, single-arch Mach-O `minos 13.0` on macOS, `SHA256SUMS.txt`, and `M12-PROVENANCE.json`.

2. **Verified PyO3 0.30.1 Compatibility:**
   - `pyo3-build-config 0.30.1` natively supports CPython `3.9` through `3.14` (minimum supported version `3.9`; `3.14` verified both on local workstation CPython `3.14.10` and across all 6 public CI runners).
   - No Cargo source, `Cargo.lock`, or public API changes are required to ship complete `3.10–3.14` binary coverage for `0.1.0`.

3. **Independent Provider Distribution Preserved:**
   - `openfood-off` and `openfood-usda` remain `py3-none-<platform>.whl` because they load their bundled C-ABI native libraries via `openfood`'s provider host rather than linking against `libpython`.
   - Every core CPython version (`cp310`–`cp314`) is explicitly tested against the exact `py3-none` provider wheels in clean isolated virtual environments (core-only, OFF-only, USDA-only, and combined).

## Post-`0.1.0` Optimization Option: `abi3-py310`

In a future minor release (e.g., `0.2.0`), once maintainer approval permits updating `bindings/python/Cargo.toml`:

| Dimension | `0.1.0` Multi-CPython Matrix (`cp310`–`cp314`) | Post-`0.1.0` `abi3-py310` Limited API |
| --- | --- | --- |
| Candidate `b75a98ca` invariance | **Preserved (0 source changes)** | Requires modifying `bindings/python/Cargo.toml` |
| Wheel count for `openfood` | 29 wheels (5 per platform, 4 on `win_arm64`) | 6 wheels (1 `cp310-abi3` per platform; `cp311-abi3` or `cp310-abi3` on `win_arm64`) |
| Forward compatibility (CPython 3.15+) | Requires new matrix row on new CPython releases | Automatic on future standard-GIL CPython releases |
| Free-threaded CPython (`3.13t`/`3.14t`) | Separate `cp313t`/`cp314t` wheel when desired | `abi3` does not cover free-threaded builds (`abi3t` requires Python 3.15+) |
| PyPI storage & upload size | ~100 MB total (well within PyPI 10 GB project limit) | ~20 MB total |

**Recommendation:** Ship `0.1.0` with the verified 41-wheel multi-CPython matrix on `b75a98ca` (zero code churn, full `3.10–3.14` coverage, `3.11–3.14` on Windows ARM64), and evaluate `abi3-py310` for `0.2.0` after confirming PyO3 limited-API parity across all Python tests.

## Minimum Runtime Coverage Summary

- **Linux `glibc 2.34` floor:** Verified via digest-pinned `quay.io/pypa/manylinux_2_34_{x86_64,aarch64}` containers (`37/37` tests, `0` skips) on both `x86_64` and `aarch64`.
- **macOS `13.0` deployment target:** Enforced via `MACOSX_DEPLOYMENT_TARGET=13.0`, `--plat-name=macosx_13_0_<arch>`, and `otool -l` `minos 13.0` assertions on every wheel.
- **Windows ARM64 CPython floor:** Policy Item #4 documents `>=3.11` for `win_arm64` due to upstream python.org never shipping an official Windows ARM64 CPython 3.10 installer.
