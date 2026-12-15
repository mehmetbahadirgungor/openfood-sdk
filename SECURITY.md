# Security Policy

## Supported Versions

OpenFood SDK is currently preparing its first public beta release
(`0.1.0-beta.1`, milestone M12.1 → M13.1). Security fixes are delivered on the
active release line until `0.1.0` (M13.2) is published:

| Version / Branch | Supported |
| --- | --- |
| `0.1.0-beta.x` (upcoming public beta) | Yes |
| Earlier pre-release development commits | No |

## Reporting a Vulnerability

Please report suspected security vulnerabilities **privately** rather than opening
a public GitHub issue or pull request:

- **Primary channel (GitHub Security Advisories):**
  [Report a vulnerability privately](https://github.com/mehmetbahadirgungor/openfood-sdk/security/advisories/new)

Include as much of the following as possible:

- Affected SDK ecosystem(s) and package version (or commit SHA)
- Native library version, target OS/architecture, and host language runtime
- Affected operation and expected vs. observed behavior
- A minimal, sanitized reproduction

**Do not include real provider API keys, personal account data, device
identifiers, or confidential third-party payloads in reports or attachments.**

## Response Targets

- **Initial acknowledgement:** within 3 business days
- **Severity assessment and remediation plan:** within 7 business days once reproduced
- **Coordinated disclosure:** fixes are verified and released before public advisory details are published

## Security Architecture & Credential Guidance

- OpenFood SDK has **no mandatory central server and zero telemetry**.
- Consumers supply their own provider credentials; keep confidential API keys
  (such as USDA FoodData Central keys) on a trusted server or consumer-managed
  HTTPS relay rather than embedding them in client-side browser bundles.
- Upstream provider responses are treated as untrusted input with bounded wire
  framing, HTTPS/TLS defaults, and credential redaction in logs/errors.
- Dependency security (`cargo audit`, `cargo deny`), FFI safety (`Miri`, fuzzing,
  native ABI tests), and release security gates are documented in
  [Testing and CI/CD Design](docs/testing-ci-cd-design.md) and
  [Security and License Compliance](docs/security-license-compliance.md).
