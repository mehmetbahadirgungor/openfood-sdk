# M13.2 Full `v0.1.0` Registry Publication Plan & Completion Record

> **Execution Status: COMPLETED & VERIFIED ACROSS ALL SEVEN ECOSYSTEMS (2026-12-23 / 2026-12-24).**
> Annotated tag `v0.1.0`, full GitHub Release `v0.1.0` (`94/94` checksummed assets), all seven ecosystems (`crates.io`, `PyPI`, `npm`, `pub.dev`, `NuGet.org`, `Maven Central`, `SwiftPM`), clean-room live registry smoke tests (`7/7` PASS), OIDC Trusted Publishing migration, and temporary credential revocation are complete at **USD 0.00** expenditure.

This plan governs **M13.2 (`v0.1.0`)** publication of accepted production candidate `b75a98ca416cdd6f2a08734ccca20b966de5b7c2` (source-equivalent across all production paths to immutable pre-rewrite evidence SHA `889102a62f838f32af3b6c6c3d2f483ca69e2be6`) across all seven ecosystems and GitHub Releases, preserving strict **USD 0.00** cost and dependency-safe publication ordering.

---

## 1. Approved Publication Decisions & Cost Summary (USD 0.00 Total)

- **Decision A = A1 (Approved):** Maven Central `groupId` updated to **`io.github.mehmetbahadirgungor`** (free GitHub-verified Central Portal namespace, USD 0.00) with Central Portal-compliant POM `<scm><developerConnection>`. JVM and Android artifacts regenerated, revalidated across all 6 desktop platforms and Android dual-ABI offline Gradle consumers, and resealed on invariant candidate `b75a98ca`.
- **Decision B = B2 (Approved):** Full remote SwiftPM distribution via three independent repositories (`openfood-swift`, `openfood-off-swift`, `openfood-usda-swift`) tagged `0.1.0`, referencing immutable GitHub Release `v0.1.0` `.xcframework.zip` assets with `swift package compute-checksum`-verified SHA-256 checksums.

| Target Registry / Channel | Open-Source Cost | Size Limits vs Actual `0.1.0` Artifacts | Availability & Dry-Run Status (2026-12-18) |
| --- | ---: | --- | --- |
| **GitHub Releases (`v0.1.0`)** | **USD 0.00** | 2 GiB/file vs max `60.5 MiB` (`OpenFoodBridgeFFI-0.1.0.xcframework.zip`) | Public repo `mehmetbahadirgungor/openfood-sdk` (`id=1497366709`) |
| **crates.io (Rust)** | **USD 0.00** | 10 MiB/crate vs `16.6–71.0 KiB` (`6` crates) | All 6 names **AVAILABLE**; `cargo package --list` (6/6) + `cargo publish --dry-run --locked -p openfood-types` **PASS** |
| **PyPI (Python)** | **USD 0.00** | 100 MiB/file vs max `3.60 MiB`/wheel (`41` wheels) | All 3 names **AVAILABLE**; `41/41` wheels `METADATA` (v2.4) & `RECORD` SHA-256 **PASS** |
| **npm (JavaScript / TypeScript)** | **USD 0.00** | 500 MiB/pkg vs `19.6 MiB`, `5.2 MiB`, `5.2 MiB` | All 3 names **AVAILABLE**; `3/3` combined 6-ABI + WASM tarballs **PASS** |
| **pub.dev (Dart / Flutter)** | **USD 0.00** | 100 MiB/pkg vs `20 MiB`, `5.1 MiB`, `5.1 MiB` | All 3 names **AVAILABLE**; `dart pub publish --dry-run` on `openfood` **PASS** (`0` errors; 1 expected warning on intentional exact `flutter_rust_bridge: 2.13.0` ABI pin) |
| **NuGet.org (C# / .NET)** | **USD 0.00** | 250 MiB/pkg vs `18.9 MiB`, `4.8 MiB`, `4.8 MiB` | All 3 IDs **AVAILABLE**; `3/3` combined 6-RID `.nupkg` `.nuspec` checks **PASS** |
| **Maven Central Portal (JVM & Android)** | **USD 0.00** | No hard size block (`20 MiB` JVM, `7.5 MiB` AAR) | Namespace `io.github.mehmetbahadirgungor`; `6/6` POM + MD5/SHA1 + notice bundle checks **PASS** (`openfood-maven-central-0.1.0-unsigned-dryrun.zip`) |
| **SwiftPM (Decision B2 Remote)** | **USD 0.00** | 2 GiB/asset vs `60.5 MiB`, `3.95 MiB`, `3.95 MiB` | Real Apple `macos-15` Swift 6 run [`50262953061`](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/50262953061) **PASS** (`compute-checksum`, `dump-package`, `ditto` symlinks/codesign, Rust-free `.git` `0.1.0` consumers) |
| **Total Expected Expenditure** | **USD 0.00** | — | Zero paid plans, domains, or signing certificates required |

---

## 2. Regenerated, Revalidated & Resealed M13.2 Artifacts (`m12-evidence-archive/sealed/`)

All production SDK sources remain **0 bytes diff** against accepted production candidate `b75a98ca416cdd6f2a08734ccca20b966de5b7c2`.

| Ecosystem / Stage | Sealed Archive Directory (`m12-evidence-archive/sealed/`) | Verification Evidence |
| --- | --- | --- |
| **Combined 6-ABI (Dart, JS, JVM `io.github.mehmetbahadirgungor`, .NET)** | `m13-2-combined-multiarch-50262947451` | GitHub Actions run [`50262947451`](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/50262947451) (`13/13` PASS: 6/6 native builds, `72/72` embedded binaries, POM `io.github.mehmetbahadirgungor` + `<developerConnection>`, 6/6 Rust-free desktop consumers) |
| **Android Dual-ABI AARs (`io.github.mehmetbahadirgungor`)** | `m13-2-android-io-github` | Local `m12-android-stage.sh`: 3 AARs + POMs (`io.github.mehmetbahadirgungor` + `<developerConnection>`), 4 offline Gradle consumer APKs (`core`, `off`, `usda`, `both`), Flutter ARM64 release APK, `53/53` 16 KiB ELF alignment + `DF_1_NODELETE` + `zipalign` + `apksigner` PASS |
| **SwiftPM Remote B2 (XCFramework ZIPs + Remote Repos)** | `m13-2-swiftpm-remote-50262953061` | GitHub Actions `macos-15` run [`50262953061`](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/50262953061): `swift package compute-checksum`, `swift package dump-package`, `ditto -xk` symlink & codesign checks, Mach-O 5-slice checks, and 4/4 Rust-free `.git` `0.1.0` consumers PASS |
| **Python 41-Wheel Matrix** | `m12-python-matrix-{linux-x64,linux-arm64,win-x64,win-arm64,osx-x64,osx-arm64}-49590983810` | GitHub Actions run [`49590983810`](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/49590983810) (`6/6` PASS; `29` core + `12` provider wheels; `41/41` `RECORD` SHA-256 verified) |
| **Rust Crates & Linux/Apple Swift Tarballs** | `m12-linux-x86_64-b75a98c`, `m12-linux-arm64-swift-49306942106`, `m12-macos-arm64-49505385199` | Sealed candidate archives verified read-only (`28` sealed stages, `1` diagnostic bundle, `722` checksummed files in `m12-evidence-archive/`) |

### Verified SwiftPM Decision B2 XCFramework Checksums (`m13-2-swiftpm-remote-50262953061`)

Verified byte-for-byte with real Apple `swift package compute-checksum` on `macos-15` (run `50262953061`):

| GitHub Release `v0.1.0` Asset | SHA-256 (`swift package compute-checksum`) | Target Remote Repo (`0.1.0`) |
| --- | --- | --- |
| `OpenFoodBridgeFFI-0.1.0.xcframework.zip` | `eb12f1d42904e460c10121ea5e5c89a73fcc7d3f4b88f165f63509bc8d2aa5f4` | `https://github.com/mehmetbahadirgungor/openfood-swift.git` |
| `OpenFoodOffNative-0.1.0.xcframework.zip` | `be349fd7875453b077234551cca972266e27a28e71afa6b9437d25e3d3994656` | `https://github.com/mehmetbahadirgungor/openfood-off-swift.git` |
| `OpenFoodUsdaNative-0.1.0.xcframework.zip` | `911390327434361d051575b2d2b6fb122e9fdb6fbf66fa0e8094dd3b39bb4712` | `https://github.com/mehmetbahadirgungor/openfood-usda-swift.git` |

---

## 3. Release Infrastructure & OIDC Automation Prepared

- **Local Dry-Run & Staging Scripts:**
  - `scripts/release/prepare-m13-2-bundle.py` — Stages all `123` distributable files across all 7 ecosystems from `m12-evidence-archive/sealed/`, validates 72/72 combined binaries, 41/41 Python wheel `RECORD` digests, Maven Central bundle, SwiftPM B2 manifests, recursive privacy hygiene (`595` entries scanned, `0` leaks), local registry dry-runs, and emits `OPENFOOD-0.1.0-SHA256SUMS.txt` + `RELEASE-MANIFEST-0.1.0.json`.
  - `scripts/release/prepare-maven-central.py` — Validates Central Portal POMs (`io.github.mehmetbahadirgungor`, `<developerConnection>`, dual licenses, notices), generates `.md5`/`.sha1` (and optional `--sign` GPG `.asc`), and packs the Central Portal ZIP bundle.
  - `scripts/release/prepare-swiftpm-release.py` — Builds and verifies symlink-preserving `.xcframework.zip` archives and standalone remote-URL SwiftPM repos (`openfood-swift`, `openfood-off-swift`, `openfood-usda-swift`).
  - `scripts/release/publish-swiftpm-repos.sh` — Dry-run-by-default helper to verify live GitHub Release `v0.1.0` HTTP 200 URLs and push the three remote SwiftPM repos in dependency order (`--execute` required for live push).
- **OIDC Release Workflow (`.github/workflows/release-m13-2.yml`):**
  - Strictly `workflow_dispatch`-only, `dry_run: true` by default, top-level `permissions: { contents: read }`, SHA-pinned actions (`pypa/gh-action-pypi-publish`, `NuGet/login`, `rust-lang/crates-io-auth-action`), and gated by protected GitHub Environment **`release-v0-1-0`**.
  - Verified live in dry-run preflight mode (run [`50262968235`](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/50262968235): **PASS**, zero remote mutations).

---

## 4. Manual Maintainer Onboarding Checklist (Accounts, OIDC & GPG)

All registries prioritize **keyless OIDC Trusted Publishing**. Note the documented registry-specific rule for **initial `0.1.0` creation** (where registries that do not support "pending publishers" require a one-time bootstrap token or initial interactive publish, after which OIDC is bound for all future releases):

### Step A — Protected GitHub Environments (`release-v0-1-0`, `release-v0-1-0-pypi-off`, `release-v0-1-0-pypi-usda`)
1. Configured via GitHub API with **Required reviewers** = `mehmetbahadirgungor` and **Deployment branches** restricted strictly to **`main`**:
   - `release-v0-1-0` — shared release environment (`openfood` PyPI core, `crates.io`, `npm`, `pub.dev`, `NuGet`, `Maven Central`)
   - `release-v0-1-0-pypi-off` — package-specific PyPI OIDC environment for `openfood-off` (satisfies PyPI's unique pending-publisher constraint)
   - `release-v0-1-0-pypi-usda` — package-specific PyPI OIDC environment for `openfood-usda` (satisfies PyPI's unique pending-publisher constraint)

### Step B — Pure Keyless OIDC Registries (Zero API Tokens Needed Even for `0.1.0`!)
1. **PyPI (`https://pypi.org`):**
   - Sign in (2FA enabled) -> **Your account -> Publishing -> Add a new pending publisher** (`3` entries with distinct environments):
     - `openfood`: Owner `mehmetbahadirgungor` · Repository `openfood-sdk` · Workflow `release-m13-2.yml` · Environment **`release-v0-1-0`**
     - `openfood-off`: Owner `mehmetbahadirgungor` · Repository `openfood-sdk` · Workflow `release-m13-2.yml` · Environment **`release-v0-1-0-pypi-off`**
     - `openfood-usda`: Owner `mehmetbahadirgungor` · Repository `openfood-sdk` · Workflow `release-m13-2.yml` · Environment **`release-v0-1-0-pypi-usda`**
2. **NuGet.org (`https://www.nuget.org`):**
   - Sign in with Microsoft account (2FA enabled) -> **Trusted Publishing** -> add GitHub Actions policy:
     - Owner: `mehmetbahadirgungor` · Repository: `openfood-sdk` · Workflow: `release-m13-2.yml` · Environment: `release-v0-1-0`
   - Add non-secret Environment **variable** `NUGET_USERNAME` in GitHub Environment `release-v0-1-0`.

### Step C — Registries Requiring One-Time First-Publish Bootstrap (Then OIDC for `0.1.x+`)
1. **crates.io (`https://crates.io`):**
   - Sign in with GitHub (`mehmetbahadirgungor`) and verify email.
   - Because `crates.io` Trusted Publishing binds to existing crates, create a single short-lived token (7-day expiry, scopes `publish-new` + `publish-update`) and store as Environment secret `CRATES_IO_BOOTSTRAP_TOKEN` in `release-v0-1-0` (or publish locally). Immediately after `0.1.0` is live, enable **Trusted Publishing** (`mehmetbahadirgungor/openfood-sdk`, `release-m13-2.yml`, `release-v0-1-0`) on all 6 crates and revoke the bootstrap token.
2. **npm (`https://www.npmjs.com`):**
   - Sign in (2FA enabled). Create a short-lived **Granular Access Token** (7-day expiry, publish-only, 2FA bypass for CI publish) and store as Environment secret `NPM_BOOTSTRAP_TOKEN` in `release-v0-1-0`. The workflow still publishes with `--provenance` via OIDC (`id-token: write`). Immediately after `0.1.0` is live, configure **Trusted Publisher** on `openfood`, `openfood-off`, `openfood-usda` and revoke the bootstrap token.
3. **pub.dev (`https://pub.dev`):**
   - Sign in with Google account. Per official Dart/pub.dev policy, **creating a brand-new package (`0.1.0`) must be run interactively once via `dart pub publish`** from a local machine (`openfood`, then wait ~45s, then `openfood_off` and `openfood_usda`, extracting from the audited `target/m13-2-release-bundle/dart/*.tar.gz` archives). Immediately after `0.1.0` is live, enable **Automated publishing from GitHub Actions** (`mehmetbahadirgungor/openfood-sdk`) in each package's Admin tab for `0.1.x+`.

### Step D — Maven Central Portal (`io.github.mehmetbahadirgungor`) & GPG Signing
1. Sign in to [Sonatype Central Portal](https://central.sonatype.com) via **GitHub OAuth** (`mehmetbahadirgungor`). Your namespace **`io.github.mehmetbahadirgungor`** is verified automatically at **USD 0.00**.
2. Generate a **Central Portal User Token** (Account -> View Account -> Generate User Token) and store `MAVEN_CENTRAL_USERNAME` and `MAVEN_CENTRAL_PASSWORD` in GitHub Environment `release-v0-1-0` (or upload the signed ZIP manually in Central Portal).
3. Generate an Ed25519 or RSA-4096 GPG release signing key locally (never commit private keys!), publish the **public key** to `keyserver.ubuntu.com` and `keys.openpgp.org`:
   ```bash
   gpg --full-generate-key
   gpg --keyserver keyserver.ubuntu.com --send-keys <KEY_FPR>
   gpg --keyserver keys.openpgp.org --send-keys <KEY_FPR>
   ```
   Either sign locally (`python3 scripts/release/prepare-maven-central.py build ... --sign`) or export armored private key + passphrase into protected GitHub Environment `release-v0-1-0` secrets `MAVEN_GPG_PRIVATE_KEY` and `MAVEN_GPG_PASSPHRASE`.

---

## 5. Dependency-Safe Execution Order (Upon Explicit Final Publication Authorization)

Execute strictly in order (**core before providers** in every ecosystem):

1. **Step 0 — Final Local Bundle & Integrity Gate:** Run `python3 scripts/release/prepare-m13-2-bundle.py --output target/m13-2-release-bundle-final --run-registry-dry-runs` (`0` privacy leaks, `123` files, `OPENFOOD-0.1.0-SHA256SUMS.txt`).
2. **Step 1 — Tag `v0.1.0` & GitHub Release `v0.1.0`:** Create annotated tag `v0.1.0` on `main`, publish full GitHub Release `v0.1.0` attaching all audited combined packages, 41 Python wheels, 3 Swift `.xcframework.zip` archives + `XCFRAMEWORK-SHA256SUMS.txt`, Swift platform tarballs, Android AARs + JVM JARs (`io.github.mehmetbahadirgungor`), and `OPENFOOD-0.1.0-SHA256SUMS.txt`.
3. **Step 2 — Rust (`crates.io`):** Dispatch `release-m13-2.yml` (`target=crates`, `dry_run=false`, `use_bootstrap_token=true`): `openfood-types` -> `openfood-provider` -> `openfood-core` -> `openfood` -> `openfood-off` & `openfood-usda`. Bind OIDC Trusted Publishing and revoke bootstrap token.
4. **Step 3 — Python (`PyPI`):** Dispatch `release-m13-2.yml` (`target=pypi`, `dry_run=false`) — 100% keyless OIDC (`29` core wheels, then `12` provider wheels).
5. **Step 4 — JavaScript / TypeScript (`npm`):** Dispatch `release-m13-2.yml` (`target=npm`, `dry_run=false`, `use_bootstrap_token=true`) — `openfood` -> `openfood-off`, `openfood-usda` with `--provenance`. Bind OIDC Trusted Publisher and revoke bootstrap token.
6. **Step 5 — Dart / Flutter (`pub.dev`):** Local interactive `dart pub publish` from extracted `openfood-0.1.0.tar.gz`, then `openfood_off-0.1.0.tar.gz` and `openfood_usda-0.1.0.tar.gz`. Enable GitHub Actions OIDC automated publishing in each package Admin tab.
7. **Step 6 — C# / .NET (`NuGet.org`):** Dispatch `release-m13-2.yml` (`target=nuget`, `dry_run=false`) — 100% keyless OIDC (`OpenFood` -> `OpenFood.Off`, `OpenFood.Usda`).
8. **Step 7 — Kotlin / Java JVM & Android (`Maven Central Portal`):** Dispatch `release-m13-2.yml` (`target=maven`, `dry_run=false`) (or upload GPG-signed bundle ZIP in Central Portal) for `io.github.mehmetbahadirgungor:openfood{,-off,-usda}-{jvm,android}:0.1.0`, inspect validation, and click **Publish** in Central Portal.
9. **Step 8 — Swift (`SwiftPM` Decision B2):** Run `bash scripts/release/publish-swiftpm-repos.sh --stage target/m13-2-release-bundle-final/swift --check-urls --execute` (`openfood-swift` -> `openfood-off-swift`, `openfood-usda-swift` at tag `0.1.0`).
10. **Step 9 — Post-Publication Clean-Room Smoke Tests & Token Revocation:** Verify clean installs from all 7 live registries (zero local caches, zero Rust for non-Rust SDKs), confirm every temporary bootstrap token is revoked, confirm `gitleaks` reports `0` leaks, and retain `v0.1.x` follow-up tracking for physical Android ARM64 & physical iOS native Release validation.

---

## 6. M13.2 Live Publication & Verification Record (2026-12-23 / 2026-12-24)

| Channel / Ecosystem | Live Publication Evidence | Live Clean-Room Verification (`0.1.0`) | OIDC & Credential State |
| --- | --- | --- | --- |
| **GitHub Release `v0.1.0`** | Tag `v0.1.0` on `582f5e5e53f02a9e1697f7afadc92b537f514bdb` · Release `v0.1.0` (`--latest`, `94/94` assets) | `isDraft: false`, `isPrerelease: false`, `94/94` assets live, 3 `.xcframework.zip` HTTP `200` | Built-in `GITHUB_TOKEN` / isolated `gh` OAuth |
| **Rust (`crates.io`)** | Runs `51404304035` (`5/6` crates) + `51408156510` (`openfood-usda` after 10-min 429 window) | **PASS** — `6/6` crates live at `0.1.0`; compiled & executed in fresh `CARGO_HOME` | Trusted Publishing bound on `6/6` crates; `CRATES_IO_BOOTSTRAP_TOKEN` deleted from GitHub & revoked on `crates.io` |
| **Python (`PyPI`)** | Run `51406374699` (3 package-specific OIDC environments) | **PASS** — `41/41` wheels live (`29` core, `6` off, `6` usda); fresh venv `--no-cache-dir`, zero Rust | **100% keyless OIDC** (`0` API tokens ever created) |
| **JavaScript / TS (`npm`)** | Run `51411050153` (`--access public --provenance`, Sigstore log) | **PASS** — `3/3` packages live at `latest=0.1.0` with Sigstore SLSA attestations; fresh npm cache `--ignore-scripts`, zero Rust | `NPM_BOOTSTRAP_TOKEN` deleted from GitHub & deleted on `npmjs.com`; Trusted Publisher bound *(see 48h note below)* |
| **Dart / Flutter (`pub.dev`)** | Local interactive `dart pub publish` (`openfood` -> `openfood_off`, `openfood_usda`) | **PASS** — `3/3` packages live at `0.1.0`; isolated `PUB_CACHE`, zero Rust | GitHub Actions OIDC enabled on `3/3` packages; local `dart pub logout` completed (`pub-credentials.json` removed) |
| **C# / .NET (`NuGet.org`)** | Run `51413704670` (`NuGet/login` keyless OIDC) | **PASS** — `3/3` packages HTTP `200` on v3 flatcontainer; isolated `NUGET_PACKAGES`, `.NET 10.0.405`, zero Rust | **100% keyless OIDC** (`0` API keys ever created) |
| **JVM & Android (`Maven Central`)** | Run `51416451805` (GPG `ABF4DD602B55F92D`, Portal Deployment `7121df37-ca02-403e-844e-f26bf79d4905`) + Portal Publish | **PASS** — `6/6` artifacts live on `repo1.maven.org`; fresh Maven repo Java 17 clean-room execution (zero Rust) + `3/3` Android AARs/POMs/ASCs/sources/javadoc HTTP `200` | Central Portal token + GPG signing key stored in protected `release-v0-1-0` |
| **Swift (`SwiftPM` B2)** | Repos `openfood-swift`, `openfood-off-swift`, `openfood-usda-swift` tagged `0.1.0` | **PASS** — `macos-15` run `51419276796`: live HTTPS repo & `.xcframework.zip` resolution, `codesign --verify --deep --strict`, zero Rust | Standard public GitHub repos & immutable Release `v0.1.0` URLs |

### Operational Note — npm 48-Hour Trusted Publisher Activation Window

Per official npm / GitHub documentation, **unvalidated npm Trusted Publisher configurations automatically expire 48 hours (2 days) after creation** if no OIDC-authenticated publish completes through them first (once validated by a real OIDC publish, they bind permanently to the repository's immutable identity). Because `0.1.0` was published via the now-revoked bootstrap token + `--provenance`, we intentionally **do not publish an unnecessary `0.1.1`** solely to validate them; the unvalidated entries will expire harmlessly after 48 hours. When preparing the next real release (`v0.1.x`), delete and re-add the three npm Trusted Publisher entries (`mehmetbahadirgungor/openfood-sdk`, `release-m13-2.yml`, `release-v0-1-0`) right before dispatching `publish-npm` (`use_bootstrap_token=false`), which will permanently validate them.
