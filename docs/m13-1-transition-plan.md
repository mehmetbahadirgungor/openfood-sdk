# M13.1 Pre-Publication Transition Plan (`v0.1.0-beta.1`)

- **Status:** Dry-run verified and ready for explicit maintainer authorization (no destructive or irreversible remote operations executed).
- **Preparation date:** 2026-12-15 (USD 0 actual expenditure; zero hosted workflow dispatches).
- **Pre-rewrite branch & tip audited:** `implementation/mvp` @ `5abf6002bfa065cd43dd88d4da7704b1b1ab7959` (`origin/main` remains untouched at `cf3e356cda25ac7ef949c8ac1ace7ed6df1aa013`).
- **Pre-rewrite production candidate:** `889102a62f838f32af3b6c6c3d2f483ca69e2be6` (cryptographically source-equivalent post-rewrite candidate: `5458febf9c23e1cdc131ea50bf8ea491446a0340`).
- **Milestone boundary:** This plan executes **M13.1 (Public Beta Release `v0.1.0-beta.1`)** via GitHub Prerelease only. Package registry publication (`crates.io`, `npm`, `PyPI`, `pub.dev`, `Maven Central`, `NuGet`, `SwiftPM` release registry) is deferred until dedicated prerelease or full `0.1.0` multi-platform builds are verified. Every original full-release requirement remains open under **M12.2** and **M13.2**.

---

## 1. Verified Private Pre-Rewrite Backup

A complete, read-only private backup was created outside the tracked Git tree under git-ignored `m13-transition-backup/backup/` (directory mode `0700`, files mode `0400`, ignored via `/m13-transition-backup/` in `.gitignore`):

| File | Size | SHA-256 | Verification |
| --- | ---: | --- | --- |
| `openfood-sdk-pre-rewrite.bundle` | 1,990,357 B | `a0e11694a5132bf8c0b020add67ab6ffe9f626853e360c8ff7966daeaef90eed` | `git bundle verify` PASS (`--all` refs, 3,877 objects) |
| `local-refs-snapshot.txt` | 1,675 B | `a63ae3f5288b88c37f7a56ff060e51ea828ea611e2fcddc4b02276ba4b9daec8` | `BACKUP-SHA256SUMS` OK |
| `remote-refs-snapshot.txt` | 779 B | `88d54e43837e0d3370ae21db4cd5f60098dd7acd2f85e70f4e074599e9742644` | `BACKUP-SHA256SUMS` OK |
| `actions-runs-inventory.json` | 558,885 B | `aa11027b1df510ddde531262704b2bcd4981758152a2d328fee8827a8a8f829a` | All 40 historical GitHub Actions runs |
| `actions-artifacts-inventory.json` | 2,353 B | `1b8c6283815fb017a971e22756395f68f03bc5a9bff76c492997f2658f6b3c09` | All 3 unexpired artifacts |
| `repo-metadata-snapshot.json` | 6,347 B | `4350abd883fd8363e578138252095b1ed0aa3d3321b66ad5166ca096fe376330` | Repository settings snapshot |

Additional read-only audit/dry-run artifacts stored under git-ignored `m13-transition-backup/`:

- `issues-audit-snapshot.json` (`0400`, SHA-256 `736765eba16f077200e253b4e4f193bcfcd04ceffc635b78914103d463099eca`): snapshot of all 20 GitHub issues and 5 comments.
- `dry-run-commit-map.txt` (`0400`, SHA-256 `061bee27e637cd38b9964842b2697c5c4b894802aff197d94c238e44e9f0cc9b`): exact 230-entry old-to-new SHA mapping from the isolated dry run.
- `dry-run-mailmap.txt` and `dry-run-replace.txt` (`0600`): isolated filter rules kept strictly outside Git.

> **Maintainer recommendation before live rewrite:** Copy `m13-transition-backup/backup/` to an offline encrypted backup location before executing any remote branch deletion or force-push.

---

## 2. Isolated History Rewrite Dry Run

An isolated offline dry run was executed in `m13-transition-backup/dry-run-clone/` using `git-filter-repo 2.47.0` (`a40bce548d2c`, installed in `target/openfood-tools/filter-repo-venv/`), initialized solely from `openfood-sdk-pre-rewrite.bundle` with zero configured Git remotes (`git remote` count = `0`).

### Rewrite rules tested

1. **Branch consolidation:** Fast-forwarded `main` (`cf3e356`) to `implementation/mvp` (`5abf600`, verified pure fast-forward) and deleted all 8 stale PoC branches (all verified 0 commits ahead of `implementation/mvp`).
2. **Email sanitization (`--mailmap`):** Rewrote the 189 historical commits carrying the maintainer's personal commit-author/committer email to the maintainer's GitHub noreply address (`mehmetbahadirgungor <124069095+mehmetbahadirgungor@users.noreply.github.com>`). The 40 existing GitHub-noreply commits (`Mehmet Bahadır Güngör <124069095+mehmetbahadirgungor@users.noreply.github.com>`) and 1 GitHub web committer (`GitHub <noreply@github.com>`) were preserved. *(Maintainer option: if a single uniform display name is preferred across all commits, update the single-line mailmap before live execution.)*
3. **Historical blob sanitization (`--replace-text`):** Replaced local workstation repository/home directory paths in historical PoC benchmark/script commits (`51535fb`, `aefbde7`) with `<REPO_ROOT>` / `<HOME>` (matching `1c368e4`), and replaced the private Codemagic app URL in historical PoC doc commit `305f479` with the redacted note already present at `5abf600`.
4. **Internal AI harness removal (`--invert-paths --path skills/`):** Removed `skills/system/run-workflow/SKILL.md` across all history. Commit `96189cb7a56780cfca79bd2ec6f17027da21b470` (which only added that file) became empty and was cleanly pruned by `--prune-empty=auto`.
5. **Clean ref graph (`--replace-refs delete-no-add`):** Created zero `refs/replace/*` objects.

### Dry-run verification results

| Check | Result |
| --- | --- |
| Total reachable commits | `230` -> `229` (`1` empty commit `96189cb` pruned; `29` earliest commits unchanged) |
| Reachable refs after rewrite | Only `refs/heads/main` and `refs/heads/implementation/mvp` (`8897a2d91e4deaa93c0d6d0c3aa633f399026239`) |
| Author/committer emails across all 229 commits | Authors: `188` + `41` GitHub noreply (`124069095+mehmetbahadirgungor@users.noreply.github.com`); committers: `188` + `40` GitHub noreply + `1` `GitHub <noreply@github.com>`; **0 personal emails** |
| Full-history personal email / workstation path / `/home/` / `/Users/` matches | **0 commits** |
| Full-history private Codemagic app URL / ID matches | **0 commits** |
| Full-history `skills/` path matches | **0 commits** |
| `refs/replace/*` and configured remotes in dry-run clone | `0` replace refs, `0` remotes |
| `gitleaks git --redact --log-opts="--all"` | **PASS** (`226` commits scanned, `10.66 MB`, **0 leaks**) |
| `git fsck --full --strict` | **PASS** (`229/229` commits verified) |

---

## 3. Exact Old-to-New Commit Mapping & Production Source Equivalence

Full 230-entry commit map: `m13-transition-backup/dry-run-commit-map.txt` (SHA-256 `061bee27e637cd38b9964842b2697c5c4b894802aff197d94c238e44e9f0cc9b`).

> **Determinism property:** Because all commits up through `5abf600` strictly precede any preparation commit added on top of `5abf600`, re-running the exact same `git-filter-repo` invocation on the live repository reproduces the exact rewritten SHAs below for `889102a` (`5458febf9c23e1cdc131ea50bf8ea491446a0340`) and every earlier commit.

### Key commit mapping

| Milestone / Role | Pre-Rewrite SHA | Post-Rewrite SHA (Dry Run) | Notes |
| --- | --- | --- | --- |
| Previous `origin/main` tip | `cf3e356cda25ac7ef949c8ac1ace7ed6df1aa013` | `2e658905b6d6526edede4d5569cb313e45167fc4` | Ancestor of `implementation/mvp` |
| Internal AI harness doc add | `96189cb7a56780cfca79bd2ec6f17027da21b470` | `0000000000000000000000000000000000000000` | Pruned (empty after `--invert-paths --path skills/`) |
| Previous candidate (`77a7600`) | `77a7600cec7d1f25d44202164699ccc48d418bbe` | `9a7bb641c54a9997dc043b2a11076c0844b60d02` | Historical pre-Android-fix candidate |
| **Production candidate (`889102a`)** | **`889102a62f838f32af3b6c6c3d2f483ca69e2be6`** | **`5458febf9c23e1cdc131ea50bf8ea491446a0340`** | **100% production tree-hash identical (proved below)** |
| Linux ARM64 `.NET 10.0.405` validation | `6534a6623049ea6301314da3e73d2c6637afb1db` | `f0eb78a61d2298b0f2302304fee5d12e888eb784` | Sealed stage preserved in `m12-evidence-archive/` |
| Linux ARM64 `Swift 6.0.3` validation | `289067f11acd9b24726cd852b7edd9013d068d6c` | `b03b9bdc3bdec57011d4fdb1256995d5fdc30481` | Sealed stage preserved in `m12-evidence-archive/` |
| Intel macOS continuation (diag only) | `1aa6cadd5f75a8fe2ae8c2e2f1723c22ad480380` | `7b0098074e9df1e24333004257e3f35b497db402` | Diagnostic bundle preserved in `m12-evidence-archive/` |
| Intel diagnostics & `openfood-bindgen` fix | `58cdd87110ed4f698cdeafa04661b30aace76f9e` | `e4cc12c0bed705a702736e6a1236c690b470a9db` | Local Linux `x86_64` 7-SDK rebuild source rev |
| Linux `x86_64` rebuild & workflow hardening | `358b29ac11c96e283b6c1e52da22fb681149b2c2` | `8df900c1fdd206782151745dd443b07fc29ab97e` | Regenerated Android `889102a` source rev |
| Durable archive & Android `889102a` seal | `4be6ec6900fc86266a581cb29cf705f98f6d2a17` | `73f0651b4adec2947b9b5cb8c5c8b7abb8b52360` | `13/39` durable slices verified |
| **M12.1 Public Beta Readiness tip** | **`5abf6002bfa065cd43dd88d4da7704b1b1ab7959`** | **`8897a2d91e4deaa93c0d6d0c3aa633f399026239`** | **100% root-tree identical across all 767 files** |

### Cryptographic production source equivalence proof

Comparing exact Git object hashes between pre-rewrite `889102a62f838f32af3b6c6c3d2f483ca69e2be6` and rewritten `5458febf9c23e1cdc131ea50bf8ea491446a0340` (and between `5abf600` and `8897a2d9`):

| Path | Original Git Object Hash (`889102a` & `5abf600`) | Rewritten Git Object Hash (`5458feb` & `8897a2d9`) | Equivalence |
| --- | --- | --- | --- |
| `Cargo.toml` | `2f9d827688d2fb988c481826b6822fbde8619f0d` | `2f9d827688d2fb988c481826b6822fbde8619f0d` | **EXACT MATCH** |
| `Cargo.lock` | `9e783c6d2bfa2015f9c14d1f4684c041867fc3f3` | `9e783c6d2bfa2015f9c14d1f4684c041867fc3f3` | **EXACT MATCH** |
| `rust-toolchain.toml` | `e3b40113e65befef4d5d198284b99c78c27136f0` | `e3b40113e65befef4d5d198284b99c78c27136f0` | **EXACT MATCH** |
| `LICENSE-MIT` | `67ee273872227edc4455df0ce9a4a25e9c5e4c19` | `67ee273872227edc4455df0ce9a4a25e9c5e4c19` | **EXACT MATCH** |
| `LICENSE-APACHE` | `d645695673349e3947e8e5ae42332d0ac3164cd7` | `d645695673349e3947e8e5ae42332d0ac3164cd7` | **EXACT MATCH** |
| `THIRD_PARTY_NOTICES.txt` | `bb203283752d6a5a9458c149a3a4775857e202ff` | `bb203283752d6a5a9458c149a3a4775857e202ff` | **EXACT MATCH** |
| `crates/` | `4c2eb5c485d2cdfccde2b44c354d1640fe71da5b` | `4c2eb5c485d2cdfccde2b44c354d1640fe71da5b` | **EXACT MATCH** |
| `bindings/` | `f6c3c6baf1b72642e6d804dc94ae146f495a0c98` | `f6c3c6baf1b72642e6d804dc94ae146f495a0c98` | **EXACT MATCH** |
| `packages/` | `c7fbfb5e487a152bbaea977f432e3685d4c15f41` | `c7fbfb5e487a152bbaea977f432e3685d4c15f41` | **EXACT MATCH** |

- **Complete non-production delta at `889102a` vs `5458feb`:** Only 2 files across the entire tree changed: `docs/binding-packaging-poc.md` (private Codemagic app URL redacted) and `skills/system/run-workflow/SKILL.md` (removed).
- **Complete root-tree comparison at `5abf600` vs `8897a2d9`:** `3c191708647328df02fad71c0de3ccf098ac1e88` == `3c191708647328df02fad71c0de3ccf098ac1e88` (**0 byte differences across all 767 tracked files**).

---

## 4. Immutable Artifact Provenance Preservation & Post-Rewrite Crosswalk

1. **Zero mutation of historical evidence:** `m12-evidence-archive/` MUST remain completely untouched. Verified intact via `python3 scripts/package/m12-preserve-evidence.py verify`: **4 sealed stages** (`13/39` slices: `m12-linux-x86_64-889102a`, `m12-android-889102a`, `m12-linux-arm64-dotnet-49298769732`, `m12-linux-arm64-swift-49306942106`), **1 segregated diagnostic bundle** (`m12-intel-continuation-49314527530-diag`), and **120 checksummed files** (117 read-only). Their original `M12-PROVENANCE.json` files continue to record `candidate: "889102a62f838f32af3b6c6c3d2f483ca69e2be6"` verbatim alongside unmodified `M12-SHA256SUMS`.
2. **Post-rewrite provenance-crosswalk commit on `main` (executed ONLY after live rewrite completes):** Because `git merge-base --is-ancestor` and `workflow_dispatch` branch guards require reachable SHAs and branch names on public `main`, a single clean commit on rewritten `main` will update ONLY the following infrastructure and documentation references (zero production source changes):
   - `.github/workflows/binding-poc-native.yml`: update `M12_CANDIDATE` from `889102a62f838f32af3b6c6c3d2f483ca69e2be6` to `5458febf9c23e1cdc131ea50bf8ea491446a0340` and update `github.ref` guards from `refs/heads/implementation/mvp` to `refs/heads/main`.
   - `scripts/package/m12-assemble-inventory.py` and `scripts/test/m12-assemble-inventory-test.py`: default target candidate `5458febf9c23e1cdc131ea50bf8ea491446a0340` with an explicit verified provenance-alias mapping (`889102a62f838f32af3b6c6c3d2f483ca69e2be6 -> 5458febf9c23e1cdc131ea50bf8ea491446a0340`) so untouched pre-rewrite `m12-evidence-archive/sealed/` stages assemble seamlessly alongside new post-rewrite M12.2 stages without mutating historical manifests.
   - `scripts/test/m12-apple-runner.sh`, `scripts/test/m12-apple-test.sh`, `scripts/test/m12-linux-arm64-dotnet.sh`, `scripts/test/m12-linux-arm64-swift.sh`, `scripts/test/m12-manylinux-floor.sh`, `scripts/test/m12-physical-android.sh`, `scripts/test/m12-physical-ios-verify.sh`: update default candidate SHA to `5458febf9c23e1cdc131ea50bf8ea491446a0340`.
   - `README.md`, `CHANGELOG.md`, `docs/m12-beta-release-manifest.md`, `IMPLEMENTATION_STATUS.md`: cross-reference both rewritten `5458febf9c23e1cdc131ea50bf8ea491446a0340` (reachable on public `main`) and immutable pre-rewrite `889102a62f838f32af3b6c6c3d2f483ca69e2be6` (recorded in pre-rewrite sealed provenance files).

---

## 5. Comprehensive Pre-Publication Audit

### Reachable Git refs (`origin`)

- **Branches (10 total):** `main` (`cf3e356`), `implementation/mvp` (`5abf600`), plus **8 stale PoC branches** (`binding-poc-dart`, `binding-poc-flutter-ios`, `binding-poc-rust-ios`, `binding-poc-swift-threads`, `binding-poc-validation`, `binding-poc-windows-arm`, `binding-poc-windows-jvm`, `codex/poc007-acceptance-gates` — all `0` commits ahead of `implementation/mvp`, all unprotected). Local clone also has `codex/poc007-acceptance-gates`.
- **Tags & Releases:** `0` tags, `0` releases.
- **Branch recommendation:** Fast-forward `main` to `implementation/mvp`, delete all 8 stale PoC branches, and delete `origin/implementation/mvp` once `binding-poc-native.yml` targets `main` so public contributors see a single canonical `main` branch.

### Historical GitHub Actions runs & artifacts

- **40 total runs:** `15` on `implementation/mvp`, `1` on `main`, `24` on `binding-poc-*` (`16` success, `19` failure, `5` cancelled).
- **Critical privacy finding:** **`40/40` historical GitHub Actions run metadata payloads expose the maintainer's personal commit-author email** (`head_commit.author.email`) and reference pre-rewrite SHAs / deleted PoC branch names. Leaving these private runs in place when flipping visibility to public would expose that email on the public Actions tab.
- **Zero evidence loss upon purge:**
  - All **3 unexpired artifacts** (`16759740007` Linux ARM64 `.NET`, `16763225429` Linux ARM64 `Swift`, `16772202477` Intel continuation diagnostics) are already verified and preserved in `m12-evidence-archive/`.
  - All 40 run metadata records are backed up in `m13-transition-backup/backup/actions-runs-inventory.json`.
  - All historical validation summaries and SHA-256 digests are recorded in `IMPLEMENTATION_STATUS.md` and `docs/binding-packaging-poc.md`.
- **Required action before visibility flip:** Delete all 40 private workflow runs via `gh api -X DELETE repos/mehmetbahadirgungor/openfood-sdk/actions/runs/<id>` while the repository is still private.

### Repository metadata, security settings & GitHub Issues

| Item | Current State | Required Action Before / At M13.1 |
| --- | --- | --- |
| Visibility | `private` | Keep private until Steps 1–7 below pass; flip to `public` only at Step 8 |
| Default branch | `main` (`protected: false`) | Enable branch protection / ruleset on `main` after rewrite force-push |
| Actions default permissions | `read`, `can_approve_pull_request_reviews: false` | Compliant (preserve) |
| Secrets / Variables / Environments / Deploy keys / Webhooks / PRs | `0` each | Clean |
| Private Vulnerability Reporting (PVR) | HTTP `404` while private (GitHub restricts PVR to public repos) | Enable **immediately after** switching visibility to `public` (Step 9) |
| Unused tabs (`has_wiki: true`, `has_projects: true`) | Enabled | Recommend disabling Wiki and Projects to reduce public spam surface |
| Detected GitHub license | `null` (stale `main` lacks `LICENSE-*`) | Resolves automatically once `implementation/mvp` merges into `main` |
| GitHub Issues (`20` total: `#1`–`#5` closed, `#6`–`#20` open; `5` comments) | **0 sensitive matches** (0 personal emails, 0 local paths, 0 private URLs, 0 credentials) | Safe for public visibility. *(Optional hygiene: close completed milestone issues `#6`–`#19` and note M12.1/M12.2 status on `#20`; comments on `#1`–`#5` cite pre-rewrite short SHAs, benign.)* |
| Local Git identity (`~/.gitconfig`) | Still configured with personal email | Switch to `124069095+mehmetbahadirgungor@users.noreply.github.com` before creating any post-rewrite commits (Step 0) |

### Public-facing documentation audit

- Checked `README.md`, `SECURITY.md`, `CONTRIBUTING.md`, `CHANGELOG.md`, `docs/m12-beta-release-manifest.md`, `docs/release-validation.md`, `docs/m12-platform-validation.md`, `docs/m12-apple-validation.md`, `docs/implementation-roadmap.md`, `docs/mvp-scope.md`: **0 broken relative markdown links**.
- Checked `README.md`, `SECURITY.md`, `CONTRIBUTING.md`, `CHANGELOG.md`, `docs/m12-beta-release-manifest.md`, `AGENTS.md`, `AUDIT_REMEDIATION.md`: **0 sensitive string matches**.

---

## 6. Final M13.1 Publication Checklist & Ordered Execution Runbook

> **STOP GATE:** Do NOT execute Steps 0–11 below until the maintainer explicitly approves this transition plan. Steps 0–7 execute while the repository is **still private** (reversible via `m13-transition-backup/backup/openfood-sdk-pre-rewrite.bundle`). Step 8 (`visibility: public`) is the public-exposure boundary.

- [ ] **Step 0 — Maintainer sign-off & offline backup copy:** Confirm explicit approval of this plan (including whether to keep `mehmetbahadirgungor` vs unify display names in the mailmap, and whether to disable Wiki/Projects and close issues `#6`–`#19`). Optionally copy `m13-transition-backup/backup/` to offline encrypted storage. Switch isolated local Git author email to `124069095+mehmetbahadirgungor@users.noreply.github.com`.
- [ ] **Step 1 — Refresh private bundle backup (capture latest prep commit):** Regenerate a final pre-rewrite bundle snapshot after this prep commit lands on `implementation/mvp` and verify `git bundle verify` + SHA-256.
- [ ] **Step 2 — Fast-forward `main` & prune stale branches locally:** In an isolated working clone (preserving `m12-evidence-archive/` and `m13-transition-backup/` untouched), fast-forward `main` to `implementation/mvp` and remove the 8 stale PoC branches locally.
- [ ] **Step 3 — Execute `git-filter-repo` rewrite locally & re-verify gates:** Run the exact dry-run-verified `git-filter-repo` command (`--replace-refs delete-no-add`, `--mailmap`, `--replace-text`, `--invert-paths --path skills/`). Verify: `0` personal emails, `0` workstation paths, `0` Codemagic app IDs, `0` `skills/` commits, `gitleaks git --redact --log-opts="--all"` = `0` leaks, `git fsck --full --strict` PASS, and exact `5458febf9c23e1cdc131ea50bf8ea491446a0340` production tree-hash match against `889102a`. Save final `commit-map` read-only in `m13-transition-backup/`.
- [ ] **Step 4 — Force-push rewritten `main` & delete stale remote branches (still private):** Force-push rewritten `main` (`git push --force origin main`), delete all 8 remote PoC branches (`binding-poc-*`, `codex/poc007-acceptance-gates`), and delete `origin/implementation/mvp` (after verifying `origin/main` matches rewritten `HEAD`).
- [ ] **Step 5 — Commit & push post-rewrite provenance crosswalk on `main` (still private):** Apply the exact Section 4 updates (`M12_CANDIDATE` -> `5458febf9c23e1cdc131ea50bf8ea491446a0340`, `binding-poc-native.yml` ref guard -> `refs/heads/main`, provenance-alias support in `m12-assemble-inventory.py`, doc cross-references). Run local regressions (`m12-assemble-inventory-test.py`, `m12-preserve-evidence.py verify`, `actionlint`, `gitleaks`), commit with GitHub noreply email, and fast-forward push to `origin/main`.
- [ ] **Step 6 — Purge all 40 private GitHub Actions runs (still private):** Delete all 40 historical workflow runs via `gh api -X DELETE` and verify `gh api repos/mehmetbahadirgungor/openfood-sdk/actions/runs` returns `total_count: 0` and `artifacts` returns `total_count: 0`.
- [ ] **Step 7 — Configure repository hygiene & pre-visibility verification (still private):** Disable unused Wiki/Projects (if approved), verify fresh `git clone` of `origin` passes `gitleaks git --redact --log-opts="--all"` (`0` leaks), verify `0` personal emails across `git log --all`, verify `0` stale remote branches, and confirm `m12-evidence-archive/` remains untouched (`m12-preserve-evidence.py verify`).
- [ ] **Step 8 — Switch repository visibility to `public`:** Change `mehmetbahadirgungor/openfood-sdk` from `private` to `public`.
- [ ] **Step 9 — Immediately enable GitHub Private Vulnerability Reporting & `main` branch protection:** Enable PVR (`gh api -X PUT repos/mehmetbahadirgungor/openfood-sdk/private-vulnerability-reporting`) and verify `204` / enabled status; configure branch protection / ruleset on `main` (block force-pushes and branch deletion; require pull requests for external contributions).
- [ ] **Step 10 — Create annotated tag `v0.1.0-beta.1` & publish GitHub Prerelease `v0.1.0-beta.1`:**
  - Tag `v0.1.0-beta.1` on rewritten `main` (using GitHub noreply tagger email) and create a **GitHub Prerelease** (`--prerelease`) with release notes sourced from `CHANGELOG.md` and `docs/m12-beta-release-manifest.md`.
  - **Exact verified assets to attach (ONLY the 4 sealed stages from `m12-evidence-archive/sealed/`, ~163 MB total; bundled as verified tarballs with unmodified `M12-SHA256SUMS` + `M12-PROVENANCE.json`):**
    1. `openfood-sdk-v0.1.0-beta.1-linux-x86_64-candidate-889102a.tar.gz` + `.sha256` (`m12-linux-x86_64-889102a`, 38 MB — 9 slices: Cargo, all 7 SDKs on Linux `x86_64`, JS WASM, Dart Web)
    2. `openfood-sdk-v0.1.0-beta.1-android-candidate-889102a.tar.gz` + `.sha256` (`m12-android-889102a`, 114 MB — 2 slices: Android AARs `arm64-v8a`/`x86_64`, Flutter Android ARM64 APK)
    3. `openfood-sdk-v0.1.0-beta.1-linux-arm64-dotnet-candidate-889102a.tar.gz` + `.sha256` (`m12-linux-arm64-dotnet-49298769732`, 5.6 MB — 1 slice: `.NET 10.0.405` Linux ARM64)
    4. `openfood-sdk-v0.1.0-beta.1-linux-arm64-swift-candidate-889102a.tar.gz` + `.sha256` (`m12-linux-arm64-swift-49306942106`, 5.3 MB — 1 slice: `Swift 6.0.3` Linux ARM64)
    5. `BETA-RELEASE-SHA256SUMS.txt` (combined checksums of the attached prerelease tarballs)
  - **Explicit exclusions & labeling:** Do **NOT** attach `m12-evidence-archive/diagnostics/m12-intel-continuation-49314527530-diag` (diagnostic-only). Release notes MUST explicitly state that the attached archives carry internal `0.1.0` candidate package metadata from `889102a` (source-equivalent to `5458feb` on `main`), that registry publishing is deferred, and that all **26/39** remaining platform slices plus physical hardware and public HTTPS staging checks remain open under **M12.2**.
- [ ] **Step 11 — Post-publication verification & M12.2 handoff:** Verify public anonymous clone, public Actions tab (`0` legacy runs), Security tab (PVR active), Prerelease `v0.1.0-beta.1` checksums, and begin **M12.2** native platform validation batches on free public standard GitHub-hosted runners (`ubuntu-24.04-arm`, `windows-2025`, `windows-11-arm`, `macos-15`, `macos-15-intel`) + Codemagic M2 fallback + physical Android/iOS hardware.

---

## 7. Live M13.1 Execution Record & Safeguard #5 Stop Gate (2026-12-15)

**Status:** **STOPPED BEFORE PUBLIC EXPOSURE (`private: true`, 0 tags, 0 releases, 0 registry uploads).** All private-phase cleanup and unified-name history rewriting completed cleanly, but **Safeguard #5 failed**: GitHub's backend object store still serves `7/7` probed pre-rewrite unsanitized commits (`HTTP 200`) via `/commits/<sha>` and `/git/commits/<sha>` after force-push, branch deletion, and Actions run deletion.

### Completed Private-Phase Safeguards & Actions

| Gate / Step | Result | Observed Evidence |
| --- | --- | --- |
| **Safeguard #1 — Refreshed private backup** | **PASS** | `m13-transition-backup/backup-final-291d5fa/` (`51/51` `BACKUP-SHA256SUMS` OK, `0400` read-only, `4.0 MB`): `openfood-sdk-pre-rewrite-final.bundle` (`git bundle verify` PASS, 18 refs, 3,883 objects), **`40/40`** historical CI log ZIPs, metadata/issues/comments/Actions JSON, `m12-evidence-archive` manifest/checksum copies. |
| **Safeguard #2 — Unified-name history rewrite** | **PASS** | Unified author display name `Mehmet Bahadır Güngör <124069095+mehmetbahadirgungor@users.noreply.github.com>` across all `230/230` commits (`229` matching committers + `1` `GitHub <noreply@github.com>`). Recomputed commit map saved read-only at `m13-transition-backup/unified-commit-map.txt` (SHA-256 `16d5d4011d968545d9657fa49e20059a9604b19bd588f759ce3c85c1ccc47ff7`). |
| **Safeguard #3 — Equivalence & independent review** | **PASS** | Production candidate `889102a62f838f32af3b6c6c3d2f483ca69e2be6` maps to **`b75a98ca416cdd6f2a08734ccca20b966de5b7c2`** with **9/9 exact Git object hash matches** (`Cargo.toml`, `Cargo.lock`, `rust-toolchain.toml`, `LICENSE-MIT`, `LICENSE-APACHE`, `THIRD_PARTY_NOTICES.txt`, `crates`, `bindings`, `packages`). `291d5fa` -> `f489ae30f0ccd3b464dd0380ff69f7f8ed618d60` matches **100%** on root tree `8e11369391d1092d16bdb78ed02873bfb85c5859`. Independent read-only audit (`Independent Mapping & Bundle Reviewer`): **PASS**. |
| **Safeguard #4 — Recursive release-bundle audit** | **PASS (with mandatory exclusions)** | Recursively unpacked & scanned all distributable archives (`42` files / `836` nested members / `36` binaries under Linux `packages/`, `12` files / `500` members / `6` binaries under Android `aar/`, plus `4/4` `M12-PROVENANCE.json`): **0 leaks**. Caught local workstation/AI-harness paths inside `m12-linux-x86_64-889102a/logs/*.txt` (`12/20` files) and `platform-benchmark.txt`, and confirmed `5/5` `consumers/*.apk` are Android Debug-signed (`CN=Android Debug`, `4/5` also carrying upstream JNA build paths). **Public prerelease assets MUST include ONLY audited `packages/` (+ Android `aar/`), `packages/SHA256SUMS.txt`, and clean `M12-PROVENANCE.json` — strictly excluding raw `logs/`, `platform-benchmark.txt`, and `consumers/*.apk`.** |
| **Safeguard #6 — Immutable provenance preserved** | **PASS** | `m12-evidence-archive/` untouched (`m12-preserve-evidence.py verify`: `4` sealed stages, `1` diagnostic bundle, `120` checksummed files, read-only). `m12-assemble-inventory.py` updated with explicit `889102a -> b75a98ca` alias without relabeling. |
| **Safeguard #7 — CAS remote rewrite & repo cleanup** | **PASS** | Local Git identity switched to `Mehmet Bahadır Güngör <124069095+mehmetbahadirgungor@users.noreply.github.com>`. Pushed `main` (`f489ae30...`) using `--force-with-lease=refs/heads/main:cf3e356...` and deleted all 8 PoC branches + `implementation/mvp` using explicit expected remote SHAs. Only `refs/heads/main` remains on `origin`. Purged **40/40** private GitHub Actions runs (`0` runs, `0` artifacts remaining). Disabled Wiki (`has_wiki: false`) and Projects (`has_projects: false`). Closed completed issues `#6`–`#19` and updated `#20`. |
| **Safeguard #5 — GitHub commit URL/API unreachability** | **FAIL (HARD STOP)** | Probed `7/7` pre-rewrite unsanitized SHAs (`51535fb`, `aefbde7`, `305f479`, `96189cb`, `889102a`, `5abf600`, `291d5fa`) via `gh api repos/mehmetbahadirgungor/openfood-sdk/commits/<sha>` and `.../git/commits/<sha>` after force-push, branch deletion, and Actions purge: **all 7/7 still returned `HTTP 200`** with the unsanitized personal author email and historical diffs accessible. **Stopped before changing visibility or publishing `v0.1.0-beta.1`.** |

### Updated Final Unified-Name Key Commit Mapping

| Role | Pre-Rewrite SHA | Unified-Name Post-Rewrite SHA (`main`) |
| --- | --- | --- |
| Previous `origin/main` tip | `cf3e356cda25ac7ef949c8ac1ace7ed6df1aa013` | `d3e6cb218eab3c11bb8f287a72b8592812f19d5c` |
| Internal AI harness doc add | `96189cb7a56780cfca79bd2ec6f17027da21b470` | `0000000000000000000000000000000000000000` (pruned) |
| Prior candidate (`77a7600`) | `77a7600cec7d1f25d44202164699ccc48d418bbe` | `58da1f8a6a7783264dbf34372e5a6eff16f965b7` |
| **Production candidate (`889102a`)** | **`889102a62f838f32af3b6c6c3d2f483ca69e2be6`** | **`b75a98ca416cdd6f2a08734ccca20b966de5b7c2`** |
| Linux ARM64 `.NET 10.0.405` validation | `6534a6623049ea6301314da3e73d2c6637afb1db` | `4d76b3d524d3ff2fc9125c90118af322c9fa2318` |
| Linux ARM64 `Swift 6.0.3` validation | `289067f11acd9b24726cd852b7edd9013d068d6c` | `e542776bf37c398a0d0e26ae8f597b599000e6fa` |
| Intel macOS continuation (diag only) | `1aa6cadd5f75a8fe2ae8c2e2f1723c22ad480380` | `7dd4fdec877d3d81cb9201204f602a0ca45b63c6` |
| Local Linux `x86_64` rebuild source rev | `58cdd87110ed4f698cdeafa04661b30aace76f9e` | `8dd4c465be893c364ef9e65d56083207ed46fb1b` |
| Android `889102a` rebuild source rev | `358b29ac11c96e283b6c1e52da22fb681149b2c2` | `f57096e261889659964d50abe1d41c2562073019` |
| Durable archive & Android seal | `4be6ec6900fc86266a581cb29cf705f98f6d2a17` | `8b6fc0df07f1295d4eafb24d8d5740ebebb5ed0c` |
| M12.1 Public Beta Readiness tip | `5abf6002bfa065cd43dd88d4da7704b1b1ab7959` | `c84b47fdc49936a2b63f9f1f799ab564f21af460` |
| M13.1 transition prep tip | `291d5fac1da6b5c4a807687442cacd45625aaa9a` | `f489ae30f0ccd3b464dd0380ff69f7f8ed618d60` |

### Safeguard #5 Remediation Options (Awaiting Maintainer Decision)

1. **Option A — Request GitHub Support repository garbage collection / cache purge (preserves existing repo & issues `#1`–`#20`):**
   - Contact GitHub Support (via the "Remove sensitive data / cached views" workflow) requesting immediate GC and cached-commit purge for `mehmetbahadirgungor/openfood-sdk`.
   - Once GitHub confirms GC completion, re-run the Safeguard #5 API/URL probe (`7/7` pre-rewrite SHAs must return `HTTP 404` / `422`), then resume at Step 8 (visibility flip -> PVR -> `main` branch protection -> GitHub Prerelease `v0.1.0-beta.1` with clean `packages/`-only tarballs).
2. **Option B — Recreate as a clean fresh GitHub repository (guaranteed immediate zero dangling objects; zero wait for GitHub Support):**
   - Rename the existing private repo (e.g. `openfood-sdk-private-archive`, kept permanently private so issues `#1`–`#20` remain preserved for internal reference) OR delete it after confirming the offline encrypted copy of `m13-transition-backup/backup-final-291d5fa/`.
   - Create a brand-new repository `mehmetbahadirgungor/openfood-sdk` and push ONLY the clean rewritten `main` branch (including the `b75a98ca` crosswalk commit). Because the new repository object store has never received a single pre-rewrite Git object, all `7/7` pre-rewrite SHAs are guaranteed `HTTP 404` immediately, allowing immediate completion of M13.1 (visibility -> PVR -> `main` branch protection -> Prerelease `v0.1.0-beta.1`). *(Note: existing issue history `#1`–`#20` would stay in the archived private repo; a fresh M12.2 tracking issue would be opened in the new public repo.)*

---

## 8. Option B Execution & M13.1 Public Completion Record (2026-12-15)

**Status:** **M13.1 (`v0.1.0-beta.1`) COMPLETE AND PUBLICLY VERIFIED (USD 0 spend; 0 hosted dispatches; 0 registry uploads; all M12.2 criteria preserved intact under `#1`).**

| Check / Action | Verified Result |
| --- | --- |
| **Private archive preservation** | Original repository renamed to `mehmetbahadirgungor/openfood-sdk-private-archive` (`id=1470135409`, `private: true`, NOT deleted). Anonymous API & web requests return `HTTP 404`. |
| **Fresh independent repository** | Created fresh `mehmetbahadirgungor/openfood-sdk` (`id=1497366709`, distinct from `1470135409`; `fork: false`, `parent: null`, `source: null`, `network_count: 0`, `default_branch: main`, `has_wiki: false`, `has_projects: false`, `delete_branch_on_merge: true`, `default_workflow_permissions: read`, `can_approve_pull_request_reviews: false`). |
| **Safeguard #5 on new repo (authenticated & anonymous)** | **9/9** historical unsanitized SHAs (`cf3e356`, `51535fb`, `aefbde7`, `305f479`, `96189cb`, `77a7600`, `889102a`, `5abf600`, `291d5fa`) return **`HTTP 404` (web)** and **`HTTP 404`/`422` (API)**; positive control `b75a98c` returns `HTTP 200` with GitHub noreply email. |
| **Tar-header privacy remediation (`aafec67`)** | Independent pre-public audit caught workstation username in POSIX tar headers of the 6 locally built Dart & Swift `.tar.gz` packages. Added portable `scripts/package/create-tar-gz.py` (`uid=0, gid=0, uname="", gname=""`, empty gzip `FNAME`) in `scripts/package/dart.sh` & `swift.sh` (zero change to candidate `b75a98ca`), rebuilt and sealed `m12-linux-x86_64-b75a98c` (preserving untouched `m12-linux-x86_64-889102a`), and passed independent re-audit (**PASS, 0 blockers** across `1,566` headers + `1,398` nested members). |
| **Public visibility, PVR & `main` protection** | Flipped `mehmetbahadirgungor/openfood-sdk` to `public`; enabled GitHub **Private Vulnerability Reporting** (`enabled: true`) and **`main` branch protection** (`allow_force_pushes: false`, `allow_deletions: false`, `required_approving_review_count: 1`). Opened fresh M12.2 tracking issue **`#1`**. |
| **GitHub Prerelease `v0.1.0-beta.1`** | Annotated tag `v0.1.0-beta.1` -> `aafec67816083ce2328ef82c370d573fd0cd3012`; published as GitHub Prerelease (`prerelease: true`, `draft: false`, `9` assets: `BETA-RELEASE-SHA256SUMS.txt` + 4 audited `.tar.gz` bundles + 4 `.sha256` sidecars; zero logs, zero diagnostics, zero debug APKs, zero backups). |
| **Anonymous post-publication verification** | Anonymous `git clone` (`232` commits, `gitleaks` `0` leaks) PASS; anonymous download of all 9 release assets verified `4/4 OK` against `BETA-RELEASE-SHA256SUMS.txt` and all 4 `.sha256` sidecars; `Actions runs count: 0`. |
| **Repository integrations note** | Local `origin` points solely to `https://github.com/mehmetbahadirgungor/openfood-sdk.git`. If Codemagic M2 fallback workflows are needed during M12.2, reconnect Codemagic to the new repository ID (`1497366709`) rather than `openfood-sdk-private-archive`. |
