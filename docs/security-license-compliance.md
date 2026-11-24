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

The repository remains private until MVP completion; public release does not occur automatically.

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

References:
- https://world.openfoodfacts.org/terms-of-use
- https://fdc.nal.usda.gov/api-guide/

## Deferred implementation
Actual license files and package declarations will be installed during repository setup before distribution. Final provider-specific compliance review, secret handling implementation and security tests remain release prerequisites.
