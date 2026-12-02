# OpenFood SDK — Agent Instructions

## Source of truth
- Implement only the approved task and acceptance criteria. Use [implementation roadmap](docs/implementation-roadmap.md), [MVP scope](docs/mvp-scope.md), [requirements traceability](docs/requirements-traceability-matrix.md), and the relevant approved design documents under `docs/`. Read the documents relevant to the task, not the entire repository for every change.
- Preserve all seven MVP ecosystems. Do not change approved architecture, scope, public contracts or quality requirements without maintainer approval. Report material conflicts or unresolved decisions rather than guessing.
- Use [binding PoC](docs/binding-packaging-poc.md) as feasibility evidence; do not repeat completed PoCs without a concrete reason or treat experimental code as production-ready.

## Architecture and implementation
- Keep common business logic in Rust and host-language APIs idiomatic. Keep providers independently distributable; the core must not depend on concrete providers, and providers must not depend on each other.
- Follow the approved workspace/module boundaries and dependency inversion. Preserve native/browser separation and safe async, FFI ownership, cancellation and lifecycle semantics. Do not assume native threading or networking on WASM.
- Preserve source provenance, valid units/reference bases, missing-versus-zero semantics, and provider capabilities and restrictions. Never fabricate nutrition data or silently merge conflicting source values.
- Prefer simple, maintainable implementations and existing approved libraries. Avoid unnecessary abstractions, dependencies, placeholders, unrelated changes and speculative features. Keep experiments isolated from production.
- Use English for source identifiers, code comments, and repository documentation. Explain non-obvious invariants rather than restating code.

## Validation and security
- Add relevant tests with behavior changes; use deterministic fixtures and mocks by default. Apply relevant local formatting, lint, build, test and security checks. Use the approved quality gates in [Testing & CI/CD Design](docs/testing-ci-cd-design.md); do not weaken tests or claim unperformed validation.
- Private development is local-first and on-demand CI only; do not trigger GitHub Actions or Codemagic, add automatic triggers, or incur charges without explicit authorization. Avoid live provider requests unless required and authorized; respect quotas.
- Never commit/log credentials or sensitive data. Keep HTTPS, input validation, scoped credentials and provider licensing intact. No mandatory central service or telemetry.
- Preserve existing user changes; inspect git status before editing. Do not discard or overwrite unrelated changes. Do not commit, push, publish packages, change repository visibility, or alter remote settings without explicit maintainer authorization.

## Task completion
- Verify the diff against the approved task, requirements and acceptance criteria. Update relevant documentation when necessary, without marking unverified requirements complete.
- Report changed files, implementation decisions, commands and actual outcomes, skipped checks and reasons, unresolved risks, and whether acceptance criteria were met.
- Stop at the task boundary for independent review and maintainer approval. Do not proceed to the next task automatically.
