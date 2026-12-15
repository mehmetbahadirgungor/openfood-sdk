# OpenFood SDK — Security & License Compliance

Status: Approved, 2026-11-24.

## 7.1 Security
- Credentials are supplied by consumers; the project does not provide shared provider API keys or a mandatory central service.
- Use HTTPS by default. Keep credentials scoped to their intended provider and authorization context; never log or commit secrets.
- Consumers must keep confidential API keys on their own trusted backend when the provider requires secrecy. Document client-side credential exposure risks; direct access remains available where permitted.
- Validate untrusted upstream responses and safely handle malformed data.
- No centralized telemetry or usage tracking.
- Automate dependency vulnerability checks and test security-sensitive FFI and provider lifecycle boundaries.

## 7.2 SDK Source Code License
The approved license is `MIT OR Apache-2.0` (SPDX expression). Recipients may choose either license. This permissive dual licensing model supports use in open-source and proprietary software.

Before public release:
- Include the full license texts in LICENSE-MIT and LICENSE-APACHE.
- Declare the SPDX expression in package metadata wherever supported.
- Document dual-licensed contributions in CONTRIBUTING.md, preserving applicable third-party notices.
- Check dependencies and distributed assets for license compatibility.

The repository remains private until M12.1 Public Beta Readiness and explicit maintainer approval for a visibility change; public release does not occur automatically.

Reference: https://doc.rust-lang.org/cargo/reference/manifest.html#the-license-and-license-file-fields

## 7.3 Provider Data Licensing
The SDK source code license does not grant rights to provider data or override provider terms.

| Source | Data license |
|---|---|
| Open Food Facts | ODbL for database; other assets may carry separate licenses |
| USDA FoodData Central | CC0 1.0 |
| Commercial or custom providers | Provider-specific terms |

Preserve source attribution and available license metadata. Document provider-specific authentication, attribution, caching and redistribution requirements; consumers are responsible for their downstream use. Do not implement centralized enforcement or surveillance of consumer applications.

Review ODbL implications for live aggregation, caching and downstream distribution before public release. Do not assume that live access or temporary caching automatically eliminates obligations. Verify commercial provider terms before adding integrations.

### 7.3.1 ODbL Compliance Review

The SDK architecture and default runtime policies apply the following technical safeguards to preserve Open Food Facts ODbL obligations without redistributing bundled provider datasets:

- **Zero bundled databases:** Neither the core crates nor `openfood-off` bundle Open Food Facts data dumps or pre-populated databases; records are retrieved live on behalf of the consuming application under its own `User-Agent`.
- **Bounded, short-lived in-memory caching only:** `openfood-core`'s default cache is a bounded, in-memory LRU cache (`CachePolicy` TTL and per-source caps) with no persistent disk redistribution or external cache synchronization service. Applications that persist, re-publish, or construct derived databases from OFF outputs assume direct ODbL Produced Work / Derivative Database obligations under Open Food Facts' terms.
- **Provenance and media license separation:** Normalized records retain `Provenance.license` (`Some("ODbL-1.0")` for OFF database facts), `Provenance.source_url`, and `Provenance.retrieved_at`. Hosted product images are segregated onto dedicated media structures whose upstream CC BY-SA terms remain distinct from ODbL database facts.
- **Silently-merged conflicts prohibited:** `AggregationPolicy` preserves individual `Food` source attribution instead of silently overwriting values across ODbL, CC0, and custom providers.

References:
- https://world.openfoodfacts.org/terms-of-use
- https://fdc.nal.usda.gov/api-guide/

## Implementation & Remaining Pre-Release Gates

Root `LICENSE-MIT` and `LICENSE-APACHE` files (plus per-package copies in Rust crates, Python wheels, Dart archives, npm tarballs, SwiftPM archives, JVM JARs/Android AARs, and NuGet packages), `THIRD_PARTY_NOTICES.txt`, `deny.toml`, `.cargo/audit.toml`, `SECURITY.md`, and SPDX `MIT OR Apache-2.0` package metadata are installed and verified in M12.1 (`cargo audit --deny warnings`, `cargo deny --locked check`, `third-party-notices.py --check`, full-history `gitleaks`). Under the approved staged release strategy, M12.1 verifies pre-publication security, privacy, and licensing readiness for the `0.1.0-beta.1` public beta (M13.1), while final full-`0.1.0` ODbL legal sign-off (if external counsel is desired), physical-device/multi-OS validation, and public HTTPS live staging remain mandatory M12.2 gates before M13.2 (`0.1.0`).
