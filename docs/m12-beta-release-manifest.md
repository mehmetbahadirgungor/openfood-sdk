# OpenFood SDK — M12.1 Public Beta Release Manifest (`0.1.0-beta.1`)

**Status:** M12.1 Public Beta Readiness candidate — **NOT YET PUBLIC AND NOT YET PUBLISHED**.
Requires explicit maintainer approval before repository visibility change, tag creation, or any publication under **M13.1**.

- **Production candidate SHA (`main`):** `b75a98ca416cdd6f2a08734ccca20b966de5b7c2` (100% production tree-hash equivalent to immutable pre-rewrite evidence SHA `889102a62f838f32af3b6c6c3d2f483ca69e2be6`; see [M13.1 Transition Plan](m13-1-transition-plan.md))
- **Immutable pre-rewrite evidence SHA (in sealed `M12-PROVENANCE.json`):** `889102a62f838f32af3b6c6c3d2f483ca69e2be6`
- **Cargo.lock SHA-256:** `2c4f8876b405db0e6d3af35d1843efbf3d2f1d6a79a0cbe09d64c2ca452cf2f5`
- **SDK License:** `MIT OR Apache-2.0` (`LICENSE-MIT`, `LICENSE-APACHE`, `THIRD_PARTY_NOTICES.txt` verified across root + 3 Python mirrors)
- **Dependency security (`2026-12-15`):** `cargo audit --deny warnings` PASS (`1,650` advisories, `328` crates, `0` vulnerabilities); `cargo deny --locked check` PASS (`advisories ok, bans ok, licenses ok, sources ok`); `gitleaks git --redact --log-opts="--all"` PASS (`226` commits, `0` leaks).

---

## 1. Beta Versioning Resolution Across All 7 Ecosystems (Zero Artifact Misrepresentation)

Every sealed artifact currently archived on candidate `889102a` embeds version **`0.1.0`** in its immutable package metadata (`Cargo.toml`, `pubspec.yaml`, `package.json`, `METADATA`, `.pom`, `MANIFEST.MF`, `.nuspec`, `.pc`).

### Strict Non-Misrepresentation Rule
- **Never rename or relabel existing `0.1.0` sealed archives as `0.1.0-beta.1` (or `0.1.0b1`).**
- **M13.1 GitHub Prerelease (`v0.1.0-beta.1`) — recommended beta launch scope:**
  - Publishes the public source repository and GitHub Prerelease tag `v0.1.0-beta.1` referencing the approved candidate-`889102a`-equivalent commit.
  - Any attached verified binary archives from Section 2 MUST retain their exact original filenames and embedded `0.1.0` metadata, clearly labeled as **`0.1.0` pre-release candidate archives from candidate `889102a` (`b75a98c` on `main`)** (not relabeled `0.1.0-beta.1`), and MUST bundle **only** recursively audited `packages/` (and Android `aar/`), `packages/SHA256SUMS.txt`, and clean `M12-PROVENANCE.json` — strictly excluding raw local build `logs/`, `platform-benchmark.txt`, and debug-signed `consumers/*.apk` test fixtures (see Safeguard #4 in [M13.1 Transition Plan](m13-1-transition-plan.md)).
- **M13.1 Optional Registry Beta Publication (only if separately authorized by the maintainer):**
  - Requires a dedicated M13.1 version-bump commit applying the exact table below, rebuilding every published package cleanly from source, and passing `python3 scripts/package/verify-release-candidate.py 0.1.0-beta.1 <stage>` (which enforces exact SemVer + PEP 440 `0.1.0b1` metadata consistency across all 7 ecosystems) BEFORE uploading to any package registry.

| Ecosystem | Registry | Beta Version | Core/Provider Dependency Specifier | Notes |
| --- | --- | --- | --- | --- |
| **Rust** | crates.io | `0.1.0-beta.1` | `openfood = "0.1.0-beta.1"` (workspace + internal path deps) | SemVer 2.0 prerelease |
| **Dart / Flutter** | pub.dev | `0.1.0-beta.1` | `openfood: ">=0.1.0-beta.1 <0.2.0"` | SemVer 2.0 prerelease (`pub.dev` prerelease tag) |
| **Python** | PyPI | **`0.1.0b1`** | `openfood>=0.1.0b1,<0.2` | **Canonical PEP 440** (`maturin`/`setuptools` emit `0.1.0b1`; PEP 440 `>=0.1,<0.2` excludes prereleases unless explicit) |
| **JavaScript / TypeScript** | npm | `0.1.0-beta.1` | `"peerDependencies": { "openfood": ">=0.1.0-beta.1 <0.2.0" }` | Publish with `--tag beta` (never `latest`) |
| **Swift** | SwiftPM (Git tag) | `0.1.0-beta.1` | `.package(url: ..., from: "0.1.0-beta.1")` | `.pc` `Version: 0.1.0-beta.1`; Apple `CFBundleShortVersionString` stays 3-part numeric `0.1.0` per Apple spec |
| **Kotlin / Java (JVM & Android)** | Maven Central | `0.1.0-beta.1` | `<version>0.1.0-beta.1</version>` | Provider POMs pin matching `openfood-jvm` / `openfood-android` beta coordinate |
| **C# / .NET** | NuGet | `0.1.0-beta.1` | `Version="[0.1.0-beta.1, 0.2.0)"` | SemVer 2.0 NuGet prerelease |

---

## 2. Verified Durable Artifacts Included in Beta Manifest (`13/39` Slices on `889102a`)

Only provenance-sealed artifacts stored in the durable git-ignored archive `m12-evidence-archive/sealed/` (verified via `python3 scripts/package/m12-preserve-evidence.py verify` and `python3 scripts/test/m12-evidence.py verify`, `0` secret leaks) are included below.

### Stage A — Linux `x86_64` All 7 SDKs (`sealed/m12-linux-x86_64-889102a`, 9 slices)
- **Provenance:** candidate `889102a`, validation revision `58cdd87110ed4f698cdeafa04661b30aace76f9e`, `M12-SHA256SUMS` digest `68dfaef3e54120885b197db11f5903f1125f7796bfc62fc5ded3915621e92687` (`56` sealed files, `33` artifacts, `18/18` `EM_X86_64 <= GLIBC_2.34` ELFs, 7-SDK compatibility & benchmarks PASS).

| Artifact (`packages/...`) | SHA-256 |
| --- | --- |
| `cargo/openfood-0.1.0.crate` | `d937c583fbeade816f5c3f04d6b274858947d9e7b8c32325eee5b4b33559ed3b` |
| `cargo/openfood-core-0.1.0.crate` | `414fdd1407cc7c026d5a6882a4cd636cc8ca222d72ee32b49ccac1b512143f57` |
| `cargo/openfood-off-0.1.0.crate` | `bc2d423961e67571c3d5b5081c61432162fc4756458b0db23c47cecc8d5478fb` |
| `cargo/openfood-provider-0.1.0.crate` | `2c577835e990f27e43b050882e509fd30e26949accb0d947717992203f14fb7a` |
| `cargo/openfood-types-0.1.0.crate` | `200baa589a051c9fb9378a19154570b0b90acc7423116041aab2bfa5e15d3085` |
| `cargo/openfood-usda-0.1.0.crate` | `bc495082c3a0a1eec5a1b7d81838955e03752a38fe228300af9e09d14d5aee4f` |
| `dart/openfood-0.1.0.tar.gz` (incl. `linux_x64` + `web/` WASM) | `05752efb829e59dc3b8fe966a84cb3afe8e798edd4ba26352eeb4b657346c1c6` |
| `dart/openfood_off-0.1.0.tar.gz` (incl. `linux_x64` + `web/` WASM) | `0f0715a4ef024d04c915777a0e4e53af840c8eefc09eedf2dc94c083b244b451` |
| `dart/openfood_usda-0.1.0.tar.gz` (incl. `linux_x64` + `web/` WASM) | `a187a9d828ca2f9390aa22f7360f897ad5d6924ee55fc5db1709ec4e14ca9e57` |
| `dotnet/OpenFood.0.1.0.nupkg` (`linux-x64`, exact `.NET 10.0.405`) | `3ed2586b8b680aaa1d0b7bc9fdac1a5c2f16fed8bd4debc97ba8fe7e2f22150f` |
| `dotnet/OpenFood.Off.0.1.0.nupkg` (`linux-x64`) | `92487d0d4926ba4886a9add6fcca2f7629336221d8c68c32091db2cb8c2b3a1b` |
| `dotnet/OpenFood.Usda.0.1.0.nupkg` (`linux-x64`) | `57b7bd35579924c5d1c4556b87c7612285177deb084b99fd9d37436bc1117adb` |
| `javascript/openfood-0.1.0.tgz` (incl. `linux-x64` + `wasm/`) | `8305980683bce5272ee71dc4f7160c0fc2af06d4a46af87bb8fbc3846e525024` |
| `javascript/openfood-off-0.1.0.tgz` (incl. `linux-x64` + `wasm/`) | `a5fe6ea356c7dac222b2b512e9ce761960dbba49cddcf809dfd75b463026c35d` |
| `javascript/openfood-usda-0.1.0.tgz` (incl. `linux-x64` + `wasm/`) | `ee2af003f9e3af6924f207e28e60d97173ae2fea98067ad199c2e0d853b03d2a` |
| `jvm/openfood-jvm-0.1.0.jar` (`linux-x86-64`) + `.pom` / `-sources` / `-javadoc` | `4eff06d0eab7060892eb44b6cbb1deeb4154a650e27ce9d10cce756c04cbde9b` |
| `jvm/openfood-off-jvm-0.1.0.jar` (`linux-x86-64`) + `.pom` / `-sources` / `-javadoc` | `232c79a97bfc7c665a66e9571b4ae90a47856fe6a5ae8e5efb97147bd7b5bbf9` |
| `jvm/openfood-usda-jvm-0.1.0.jar` (`linux-x86-64`) + `.pom` / `-sources` / `-javadoc` | `3983457883fb2f2ac2ac1bda256c99f3cd4a659dbfa0bb167dcb3ecf3f689439` |
| `python/openfood-0.1.0-cp310-cp310-manylinux_2_34_x86_64.whl` | `a10872492af8d6eaf4f711b64e122267bf58bf91d355430c3a29ac4131aae1b2` |
| `python/openfood_off-0.1.0-py3-none-manylinux_2_34_x86_64.whl` | `0fc8a31ab230da95c6a493e6791aa15d01a11d56f0dc89b09e82c2213d021425` |
| `python/openfood_usda-0.1.0-py3-none-manylinux_2_34_x86_64.whl` | `5fea9d6617cf1a52fd7497f9ccaf379e372b571c84c4244ebdb1ca369d423c16` |
| `swift/openfood-swift-0.1.0.tar.gz` (`x86_64-unknown-linux-gnu`) | `306e2bb7210ebd18c7dc0770e4cb1ff5c61654d57d30228c351a615e57c96bee` |
| `swift/openfood-off-swift-0.1.0.tar.gz` (`x86_64-unknown-linux-gnu`) | `35292a736acde6ef5f785856f34542804e832e180e49b78e9fd4c2fb3ea73bdb` |
| `swift/openfood-usda-swift-0.1.0.tar.gz` (`x86_64-unknown-linux-gnu`) | `b523cc0a4a65aa74ca70072d2bc37e3395812eea479c6ab3b8f54a70948823a2` |

*(Full 33-entry checksum list including all JVM `.pom`/`-sources.jar`/`-javadoc.jar` digests is preserved in `m12-evidence-archive/sealed/m12-linux-x86_64-889102a/packages/SHA256SUMS.txt`.)*

### Stage B — Linux ARM64 `.NET SDK 10.0.405` (`sealed/m12-linux-arm64-dotnet-49298769732`, 1 slice)
- **Provenance:** candidate `889102a`, validation revision `6534a6623049ea6301314da3e73d2c6637afb1db`, `run 49298769732`, `M12-SHA256SUMS` digest `29479b98ede4704275ad1b393f74ebbca70679cd37f2e82d9bc2e59edfa914a1` (`10` sealed files, `3` `EM_AARCH64 <= GLIBC_2.34` NuGet packages).
  - `dotnet/OpenFood.0.1.0.nupkg`: `04208e2eef124c1dc59de467fd1c70ceec4dba6cab4604d489242a86c76c02b1`
  - `dotnet/OpenFood.Off.0.1.0.nupkg`: `71c7a4a4322754c7c999d8e2ca16a8424ce253c3db2d4ce35d42d8c973d9deb7`
  - `dotnet/OpenFood.Usda.0.1.0.nupkg`: `b5b0924b26e5aff113bc42b68cf26dabf66befda304b905e8582c1ebc0c5fb4b`

### Stage C — Linux ARM64 Swift `6.0.3` (`sealed/m12-linux-arm64-swift-49306942106`, 1 slice)
- **Provenance:** candidate `889102a`, validation revision `289067f11acd9b24726cd852b7edd9013d068d6c`, `run 49306942106`, `M12-SHA256SUMS` digest `270993026d9ee4b6530833beb4f0fb00990814bb87a7cea10f2285b44eca5c7a` (`10` sealed files, `3` `EM_AARCH64 <= GLIBC_2.34` SwiftPM archives, GPG-verified Swift `6.0.3`).
  - `swift/openfood-swift-0.1.0.tar.gz`: `1e8dd25b65148f1d6a3cc9f898ff19cb4655f755785045ca9edf2296a9f4d52a`
  - `swift/openfood-off-swift-0.1.0.tar.gz`: `ed74afab863ff6bf6bbbd2f67e9bbb17f0af04a860b4e82785d9acc4f58c7ab5`
  - `swift/openfood-usda-swift-0.1.0.tar.gz`: `c4e54cbec13bf078ddb3002c8dc49e36b4cd902dfa4e0a110105449eb9a8ae8f`

### Stage D — Android API `24+` (`sealed/m12-android-889102a`, 2 slices)
- **Provenance:** candidate `889102a`, validation revision `358b29ac11c96e283b6c1e52da22fb681149b2c2`, `M12-SHA256SUMS` digest `360497ef4123e62bb3d79f3e38a66920dd5fe8b7beecd550a8c2e95ece143a44` (`17` sealed files; `53/53` 16 KiB ELF alignment, `23/23` `DF_1_NODELETE`, `5/5` APK signatures & `zipalign -c -P 16 4`; original API 24 `5/5` & API 36 `4/4` emulator runtime records preserved in `IMPLEMENTATION_STATUS.md`).
  - `aar/openfood-android-0.1.0.aar`: `42855e2042ac75bce3f6a2fcd851020c601dace341535b976c381a6551dd6cee`
  - `aar/openfood-off-android-0.1.0.aar`: `66ad49f8c07bdfe74a97b58bc70177f5c7826ee49ab05b71e03d79129ab526cd`
  - `aar/openfood-usda-android-0.1.0.aar`: `5ce150ea78663727f4034baaa7919a7d44004932cfc529889221e6b8df4e5360`
  - `consumers/openfood-pantry-android-arm64.apk`: `43b772e8c3ceeb19feae5183350999ec62d83b8c1ddff711a75fc680e516844b`

### Explicitly Excluded from Beta Binary Manifest (Preserved as Supporting / Deferred Evidence Only)
- `m12-evidence-archive/diagnostics/m12-intel-continuation-49314527530-diag/`: Failed-run diagnostic logs only (`15` files); confirms Intel `x86_64` 7-SDK compatibility/benchmarks/integrity diagnostically, **not** a sealed package artifact.
- Historical candidate `77a7600` runtime passes (Linux ARM64 6-SDK, Windows `x64`, Windows ARM64, macOS ARM64, ARM64 iOS Simulators, Safari 26.5): Engineering-equivalent validation records only; never relabeled as `889102a` artifacts.

---

## 3. Documented Beta Limitations & Deferred M12.2 Gates

Every deferred requirement below remains **mandatory before M13.2 (`0.1.0`)**:

1. **Remaining `26/39` multi-architecture `889102a` slices:** Apple ARM64 / 5-slice XCFramework / ARM64 iOS Simulator (`7`), Intel macOS `x86_64` (`5`), remaining Linux ARM64 (`4`), Windows `x64` (`5`), and Windows ARM64 (`5`) — scheduled on free standard public GitHub-hosted runners + Codemagic M2 fallback in **M12.2**.
2. **Physical hardware & Intel simulator execution:** Physical Android ARM64 USB (`m12-physical-android.sh`), physical iPhone signed Release (`m12-physical-ios-verify.sh`) + physical iOS Safari, and `x86_64` iOS Simulator (`m12-swift-ios.sh`).
3. **Public HTTPS live browser staging:** Live OFF/USDA HTTPS relay validation across Chromium, Firefox, desktop Safari, and physical iOS Safari (local HTTPS staging passed on Chromium 159 & Firefox 162).
4. **Platform policy & packaging sign-offs (`docs/m12-platform-validation.md`):** Policy Items #2–#6, Python multi-CPython ABI wheel matrix (`cp310`/`cp311` vs `requires-python >= 3.10`), Intel macOS provider wheel tag (`macosx_15_0` vs `macosx_13_0`) once Intel Mach-O metadata is retrieved, and package README floor updates.
5. **Final `0.1.0` combined multi-arch assembly:** Assemble via `scripts/package/m12-assemble-inventory.py stage-natives`, re-run clean Rust-free consumers across all 7 ecosystems, refresh `cargo audit`/`cargo deny`, obtain independent final review, and secure explicit maintainer approval before M13.2.

---

## 4. Pre-Visibility-Flip Maintainer Approval Checklist (Required Before M13.1)

The following actions **must be explicitly approved and executed before making the repository public**:

1. **Merge `implementation/mvp` → `main`:** `main` (`cf3e356`) currently retains 189 local workstation home-directory path lines in `experiments/architecture-comparison/results/` and legacy `binding-poc-native.yml` steps without `persist-credentials: false`. Merging `implementation/mvp` into `main` resolves both cleanly.
2. **Delete 8 stale remote PoC branches on `origin`:** `binding-poc-{dart,flutter-ios,rust-ios,swift-threads,validation,windows-arm,windows-jvm}` and `codex/poc007-acceptance-gates` (0 commits ahead of `implementation/mvp`; `codex/poc007-acceptance-gates` still exposes legacy local home-directory paths; remove the local `codex/poc007-acceptance-gates` branch as well).
3. **Maintainer Git history privacy decision:** Choose explicitly between:
   - **(A)** Accept the maintainer's personal commit-author email address (188 historical commits) and local workstation home-directory paths in 2 historical PoC commits (`51535fb`, `aefbde7`) as low-risk public commit history (switching `git config user.email` to the GitHub noreply address for future commits), **OR**
   - **(B)** Rewrite history with `git filter-repo` while the repository is still private.
4. **Historical GitHub Actions runs:** Review or purge old private workflow runs whose logs will become publicly readable once repository visibility changes (currently 3 unexpired artifacts, all verified `0` leaks, expiring in <= 1 day).
5. **Enable GitHub Private Vulnerability Reporting** in repository security settings (backing `SECURITY.md`).
6. **Confirm M13.1 release scope:** GitHub Prerelease `v0.1.0-beta.1` only (source + explicitly labeled `0.1.0` candidate `889102a` archives), OR additionally authorize a dedicated `0.1.0-beta.1` / `0.1.0b1` version-bump + rebuild for prerelease registry publishing.
