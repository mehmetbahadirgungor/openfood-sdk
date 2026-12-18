# M13.2 Full `v0.1.0` Registry Publication Plan

> **Execution Status: PLAN ONLY — DO NOT EXECUTE WITHOUT EXPLICIT MAINTAINER PUBLICATION AUTHORIZATION.**
> No packages have been published to any registry and no `v0.1.0` Git tag or GitHub Release has been created.

This plan governs **M13.2 (`v0.1.0`)** publication of accepted production candidate `b75a98ca416cdd6f2a08734ccca20b966de5b7c2` (source-equivalent to immutable pre-rewrite evidence SHA `889102a62f838f32af3b6c6c3d2f483ca69e2be6`) across all seven supported ecosystems and GitHub Releases, preserving strict **USD 0.00** cost and dependency-safe publication ordering.

---

## 1. Cost Summary (USD 0.00 Total)

| Target Registry / Channel | Open-Source Publishing Cost | Size Limits vs Actual `0.1.0` Artifacts | Notes |
| --- | ---: | --- | --- |
| **GitHub Releases (`v0.1.0`)** | **USD 0.00** | 2 GiB/file vs max `60.17 MiB` (`openfood-swift`) | Public repository (`mehmetbahadirgungor/openfood-sdk`) |
| **crates.io (Rust)** | **USD 0.00** | 10 MiB/crate vs `16.6–71.0 KiB` (6 crates, `178.2 KiB` total) | All 6 crate names verified **AVAILABLE** (HTTP 404, 2026-12-18) |
| **PyPI (Python)** | **USD 0.00** | 100 MiB/file, 10 GiB/project vs max `3.60 MiB`/wheel (`105.75 MiB` total across 41 wheels) | All 3 names (`openfood`, `openfood-off`, `openfood-usda`) verified **AVAILABLE** |
| **npm (JavaScript / TypeScript)** | **USD 0.00** | 500 MiB/pkg vs `20 MiB`, `5.2 MiB`, `5.2 MiB` | All 3 names (`openfood`, `openfood-off`, `openfood-usda`) verified **AVAILABLE** |
| **pub.dev (Dart / Flutter)** | **USD 0.00** | 100 MiB/pkg vs `20 MiB`, `5.1 MiB`, `5.1 MiB` | All 3 names (`openfood`, `openfood_off`, `openfood_usda`) verified **AVAILABLE** |
| **NuGet.org (C# / .NET)** | **USD 0.00** | 250 MiB/pkg vs `19 MiB`, `4.9 MiB`, `4.9 MiB` | All 3 IDs (`OpenFood`, `OpenFood.Off`, `OpenFood.Usda`) verified **AVAILABLE** |
| **Maven Central Portal (JVM & Android)** | **USD 0.00** *(under `io.github.mehmetbahadirgungor`)* | No hard size block (`20 MiB` JVM, `7.5 MiB` AAR) | **Namespace prerequisite below:** `io.github.mehmetbahadirgungor` is USD 0 via GitHub OAuth; `org.openfood` requires owning `openfood.org` DNS |
| **SwiftPM (GitHub Release XCFrameworks)** | **USD 0.00** | 2 GiB/asset vs `60.17 MiB`, `3.98 MiB`, `3.98 MiB` | **SwiftPM distribution prerequisite below** |
| **Total Expected Expenditure** | **USD 0.00** | — | Zero paid plans, domains, or signing certificates required |

---

## 2. Two Concrete Pre-Publication Decisions Required Before Executing Maven Central & SwiftPM

All five other registries (`crates.io`, `PyPI`, `npm`, `pub.dev`, `NuGet`) are **immediately publishable** with our existing verified `0.1.0` coordinates and sealed artifacts (`m12-evidence-archive/sealed/`). Two registries require an explicit maintainer decision before Step 7 & Step 8:

### Decision A — Maven Central `groupId` (`org.openfood` vs `io.github.mehmetbahadirgungor`)

- **Current state:** `scripts/package/jvm.sh` and Android AAR POMs emit `<groupId>org.openfood</groupId>` (`openfood-jvm`, `openfood-off-jvm`, `openfood-usda-jvm`, `openfood-android`, `openfood-off-android`, `openfood-usda-android`).
- **Registry rule:** Sonatype Central Portal (`central.sonatype.com`) requires verified reverse-DNS domain ownership of `openfood.org` to publish under `org.openfood`.
- **Options:**
  - **Option A1 (Recommended, USD 0):** Claim the free GitHub-verified namespace **`io.github.mehmetbahadirgungor`** on Central Portal (instant via GitHub login), make a targeted coordinate-only packaging update (`org.openfood` -> `io.github.mehmetbahadirgungor` in JVM/Android POM generation), re-seal & smoke-test the JVM/Android archives, GPG-sign (`*.asc`), and upload the Central Portal bundle.
  - **Option A2 (If maintainer owns `openfood.org`):** Verify DNS TXT record for `openfood.org` on Central Portal and publish existing `org.openfood` coordinates directly after GPG signing.
  - **Option A3 (Defer Central Portal only):** Publish JVM JARs & Android AARs on GitHub Release `v0.1.0` immediately and follow up with Central Portal once namespace verification completes.

### Decision B — SwiftPM Distribution Mode (Tarball Release vs Remote Git `.binaryTarget`)

- **Current state:** Sealed archives (`openfood-swift-0.1.0.tar.gz`, `openfood-off-swift-0.1.0.tar.gz`, `openfood-usda-swift-0.1.0.tar.gz`) contain local `path: "Native/*.xcframework"` manifests for offline/archive installation and Linux `pkgConfig` tarballs.
- **Options:**
  - **Option B1 (Immediate, USD 0, zero candidate change):** Publish the verified Swift tarballs + zipped `.xcframework.zip` bundles (`OpenFoodBridgeFFI.xcframework.zip`, `OpenFoodOffNative.xcframework.zip`, `OpenFoodUsdaNative.xcframework.zip`) with `swift package compute-checksum` SHA-256 values on GitHub Release `v0.1.0`.
  - **Option B2 (Full `Package.swift` remote URL resolution, USD 0):** In addition to Option B1, publish three lightweight SwiftPM distribution repos (or tags) whose `Package.swift` updates both `.binaryTarget(url: ..., checksum: ...)` to the immutable GitHub Release `v0.1.0` `.xcframework.zip` URLs and provider `.package(path: "../openfood")` dependencies to `.package(url: ..., from: "0.1.0")` so Xcode / `swift package` resolves remotely.

---

## 3. Required Accounts, Authentication & Credentials

Never commit credentials to Git, print tokens in logs, or share keys across registries. Prefer **OIDC Trusted Publishing** or **short-lived, single-package scoped tokens** stored locally (or in protected GitHub release environments with manual maintainer approval):

| Registry | Account & Verification Needed | Recommended Auth / Signing Method | 2FA Required |
| --- | --- | --- | --- |
| **GitHub** | Maintainer GitHub account (`mehmetbahadirgungor`) | Existing `gh` CLI OAuth (or signed Git tag `v0.1.0`) | Yes |
| **crates.io** | `crates.io` account (linked to GitHub) | Short-lived API token with `publish-new` + `publish-update` scope (or crates.io Trusted Publishing via GitHub Actions OIDC) | Recommended |
| **PyPI** | `pypi.org` account | **PyPI Trusted Publishing (OIDC)** via a manual `workflow_dispatch` release workflow, or scoped upload token with `twine` | Mandatory |
| **npm** | `npmjs.com` account | Granular Access Token (publish-only, 7-day expiry) or npm OIDC Provenance (`npm publish --provenance`) | Mandatory |
| **pub.dev** | Google account (verified publisher optional) | Interactive `dart pub login` (or pub.dev Automated Publishing via GitHub Actions OIDC) | Mandatory |
| **NuGet.org** | Microsoft account on `nuget.org` | Scoped API key (`Push new packages and package versions`, glob `OpenFood*`, short expiry) | Mandatory |
| **Maven Central Portal** | `central.sonatype.com` account (GitHub sign-in) | Central Portal User Token + **Ed25519/RSA-4096 GPG signing key** (public key uploaded to `keys.openpgp.org` / `keyserver.ubuntu.com`) for `*.asc` signatures + `.md5`/`.sha1` | Mandatory |

---

## 4. Exact Sealed Artifact Inventory (`m12-evidence-archive/sealed/`)

All `0.1.0` release artifacts are already built, verified, and preserved read-only on candidate `b75a98ca416cdd6f2a08734ccca20b966de5b7c2`:

| Ecosystem | Durable Archive Source | Exact Files to Publish |
| --- | --- | --- |
| **Rust (6 crates)** | `m12-evidence-archive/sealed/m12-linux-x86_64-b75a98c/packages/cargo/` (or fresh `cargo publish --locked` from tag `v0.1.0`) | `openfood-types`, `openfood-provider`, `openfood-core`, `openfood`, `openfood-off`, `openfood-usda` (`0.1.0`) |
| **Python (41 wheels)** | `m12-evidence-archive/sealed/m12-python-matrix-{linux-x64,linux-arm64,win-x64,win-arm64,osx-x64,osx-arm64}-49590983810/packages/python/` | `29` `openfood-0.1.0-cp31{0..4}-*.whl` + `12` `openfood_{off,usda}-0.1.0-py3-none-*.whl` (plus optional source sdist only if verified) |
| **JavaScript / TypeScript (3 combined 6-ABI + WASM tarballs)** | `m12-evidence-archive/sealed/m12-combined-multiarch-49614867645/javascript/` | `openfood-0.1.0.tgz`, `openfood-off-0.1.0.tgz`, `openfood-usda-0.1.0.tgz` |
| **Dart / Flutter (3 combined 6-ABI + WASM archives)** | `m12-evidence-archive/sealed/m12-combined-multiarch-49614867645/dart/` | `openfood-0.1.0.tar.gz`, `openfood_off-0.1.0.tar.gz`, `openfood_usda-0.1.0.tar.gz` |
| **C# / .NET (3 combined 6-RID NuGet packages)** | `m12-evidence-archive/sealed/m12-combined-multiarch-49614867645/dotnet/` | `OpenFood.0.1.0.nupkg`, `OpenFood.Off.0.1.0.nupkg`, `OpenFood.Usda.0.1.0.nupkg` |
| **Kotlin / Java JVM (3 combined 6-ABI JARs + sources + javadoc + POM)** | `m12-evidence-archive/sealed/m12-combined-multiarch-49614867645/jvm/` | `openfood-jvm-0.1.0.*`, `openfood-off-jvm-0.1.0.*`, `openfood-usda-jvm-0.1.0.*` |
| **Android (3 dual-ABI AARs + sources + javadoc + POM)** | `m12-evidence-archive/sealed/m12-android-889102a/aar/` | `openfood-android-0.1.0.*`, `openfood-off-android-0.1.0.*`, `openfood-usda-android-0.1.0.*` |
| **Swift (3 Apple 5-slice XCFramework + Linux tarballs)** | `m12-evidence-archive/sealed/m12-macos-arm64-49505385199/packages/swift/` & `m12-linux-{x86_64-b75a98c,arm64-swift-49306942106}/packages/swift/` | `openfood-swift-0.1.0.tar.gz`, `openfood-off-swift-0.1.0.tar.gz`, `openfood-usda-swift-0.1.0.tar.gz` |

---

## 5. Step-by-Step Dependency-Safe Publication Order

Execute strictly in dependency order (**core before providers** in every ecosystem), running a dry-run check before each live push and waiting for registry index propagation between core and provider uploads:

### Step 0 — Pre-Publication Final Integrity Gate (Local, 0 external mutations)
1. Confirm clean `main` checkout, `b75a98ca` production invariance (`0` diffs), `python3 scripts/package/m12-preserve-evidence.py verify` (`25/25` stages PASS), `cargo audit --deny warnings`, `cargo deny --locked check`, `python3 scripts/package/third-party-notices.py --check`, and `gitleaks git --redact --log-opts="--all"`.
2. Stage all verified distributable archives into a clean temporary `target/m13-2-release-bundle/` directory (excluding raw logs, debug-signed APKs, and private backups), generate unified `OPENFOOD-0.1.0-SHA256SUMS.txt`, and run a recursive privacy scan (`0` hits).

### Step 1 — Annotated Tag & GitHub Release `v0.1.0`
1. Create annotated tag `v0.1.0` on the approved `main` commit (`git tag -a v0.1.0 -m "OpenFood SDK v0.1.0"`) and push tag `v0.1.0`.
2. Publish GitHub Release `v0.1.0` (full release, not prerelease) with `CHANGELOG.md` `0.1.0` release notes (explicitly including the `Known 0.1.0 Limitations` & tested-vs-declared matrix), attaching the audited combined archives, 41 Python wheels (or bundle), Swift XCFramework zips + checksums, Android AARs, and `OPENFOOD-0.1.0-SHA256SUMS.txt`.

### Step 2 — Rust (`crates.io`) — Strict Topological Order
Dry-run (`--dry-run --locked`), then publish in exact crate dependency order (waiting ~30–60s for index visibility after each tier):
1. `cargo publish --locked -p openfood-types`
2. `cargo publish --locked -p openfood-provider`
3. `cargo publish --locked -p openfood-core`
4. `cargo publish --locked -p openfood`
5. `cargo publish --locked -p openfood-off` and `cargo publish --locked -p openfood-usda`

### Step 3 — Python (`PyPI`)
1. Run `twine check` across all 41 verified `.whl` files.
2. Upload the `29` `openfood-0.1.0-*.whl` wheels first (`twine upload` or PyPI Trusted Publishing), verify `openfood==0.1.0` resolves on PyPI.
3. Upload the `6` `openfood_off-0.1.0-*.whl` and `6` `openfood_usda-0.1.0-*.whl` wheels.

### Step 4 — JavaScript / TypeScript (`npm`)
1. Verify `npm publish --dry-run` on each sealed combined `.tgz`.
2. Publish `openfood-0.1.0.tgz` (`npm publish --access public`), wait for registry resolution.
3. Publish `openfood-off-0.1.0.tgz` and `openfood-usda-0.1.0.tgz` (`npm publish --access public`).

### Step 5 — Dart / Flutter (`pub.dev`)
1. Extract each combined archive (`openfood-0.1.0.tar.gz`, `openfood_off-0.1.0.tar.gz`, `openfood_usda-0.1.0.tar.gz`) into clean temporary directories and run `dart pub publish --dry-run` (note: combined archives embed all 6 desktop ABIs + Web WASM and pass under the 100 MB limit).
2. Publish `openfood` first; wait for `pub.dev` index resolution (`openfood: ^0.1.0`).
3. Publish `openfood_off` and `openfood_usda`.

### Step 6 — C# / .NET (`NuGet.org`)
1. Push `OpenFood.0.1.0.nupkg` (`dotnet nuget push ... --source https://api.nuget.org/v3/index.json`), wait for NuGet indexing (~5–15 min).
2. Push `OpenFood.Off.0.1.0.nupkg` and `OpenFood.Usda.0.1.0.nupkg`.

### Step 7 — Kotlin / Java JVM & Android (`Maven Central Portal`)
*(Following Decision A above)*
1. Confirm Central Portal verified namespace (`io.github.mehmetbahadirgungor` or `org.openfood`).
2. Generate GPG `.asc` signatures plus `.md5`/`.sha1` checksums for all 6 artifacts (`openfood-jvm`, `openfood-off-jvm`, `openfood-usda-jvm`, `openfood-android`, `openfood-off-android`, `openfood-usda-android` — each with `.jar`/`.aar`, `-sources.jar`, `-javadoc.jar`, `.pom`).
3. Upload deployment bundle ZIP to Central Portal (`central.sonatype.com`), confirm automated validation passes, and release to Maven Central.

### Step 8 — Swift (`SwiftPM`)
*(Following Decision B above)*
1. Confirm GitHub Release `v0.1.0` hosts the signed/checksummed Swift archives and `.xcframework.zip` files with `swift package compute-checksum` outputs published in the release notes.
2. If Option B2 is selected, publish the remote-URL `Package.swift` tags referencing those exact immutable `v0.1.0` GitHub Release URLs and checksums.

---

## 6. Post-Publication Verification & Partial-Failure Recovery

1. **Clean-room post-publish smoke tests (zero local caches, zero Rust toolchain for non-Rust SDKs):**
   - Install `openfood`, `openfood-off`, and `openfood-usda` directly from live `crates.io`, `PyPI`, `npm`, `pub.dev`, `NuGet`, and `Maven Central` in clean temporary projects (core-only Pantry + independent provider loading + version check `0.1.0`).
2. **Partial publication handling (per `docs/testing-ci-cd-design.md` §8.8):**
   - Never overwrite or reuse an already-published `0.1.0` version number on any registry.
   - If a transient upload failure occurs mid-ecosystem, retry idempotently for the remaining unpublished packages of `0.1.0`.
   - If a packaging defect is discovered after any package is live, yank/deprecate the affected `0.1.0` package where supported (`cargo yank`, `npm deprecate`, PyPI yank, NuGet unlist, `pub.dev` retract within 7 days) and release a clean `0.1.1` patch rather than mutating `0.1.0`.
3. **Credential hygiene after M13.2:**
   - Immediately revoke any temporary upload tokens created for `v0.1.0` publication and confirm `gitleaks git --redact --log-opts="--all"` reports `0` leaks.
4. **`v0.1.x` follow-up tracking:**
   - Open/keep a dedicated `v0.1.x` follow-up issue tracking physical Android ARM64 hardware (`scripts/test/m12-physical-android.sh`), physical iPhone signed Release (`scripts/test/m12-physical-ios-verify.sh`), and optional `abi3-py310` wheel consolidation.
