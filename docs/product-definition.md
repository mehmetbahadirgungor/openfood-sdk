# OpenFood SDK — Product Definition

Status: Approved product direction, 2026-11-24.

## 1.1 Problem Definition
Food data is distributed across providers with different APIs, schemas, query capabilities and access constraints. Applications integrating multiple providers must implement and maintain each integration and normalize its results independently.

## 1.2 Product Vision
An open-source, provider-agnostic, extensible, cross-language SDK for unified access to food and nutrition data. Retrieve and normalize data at query time rather than replicating complete source databases.

- Project: OpenFood SDK
- Repository: `openfood-sdk`
- Intended package name: `openfood` (publication availability is not guaranteed)
- Slogan: One interface. Every food data source.
- Independent of any specific consumer application; external application integrations are separate projects and are not MVP prerequisites.
- Architecture direction: shared Rust core and separately distributable, idiomatic language SDKs.

## 1.3 Target Audience
Developers of fitness, nutrition, health, grocery, recipe and food research software, and other consumers of food data.

## 1.4 Core Principles
- Open source; no proprietary SDK dependency required. Approved source code license: MIT OR Apache-2.0.
- Independence from individual applications and providers.
- No mandatory project-operated central server; consumers may use their own backend.
- Live access to source APIs and developer-provided data sources.
- Extensible provider interfaces; support open and proprietary, free and paid providers.
- Cross-language interoperability through shared core and bindings.
- Preserve data provenance and semantics.
- Resource efficiency and sensible zero-configuration defaults with developer overrides.
- Support provider-specific technical requirements and document applicable usage constraints. Consumers are responsible for their credentials, subscriptions, permissions and downstream use. SDK integrations must respect applicable provider conditions.
- No centralized telemetry.

## 1.5 Out of Scope
- Creating a centralized food database or copying entire upstream databases.
- Building a consumer nutrition app.
- Mandatory AI, accounts, subscriptions or project-operated server.
- Tracking global quota consumption across devices or instances.

## 1.6 Repository Visibility & Open-source Release
The repository will remain private until the MVP is complete, then be made public. Develop from the outset as an open-source project, including public-ready documentation, code quality, and repository hygiene. Include the approved MIT OR Apache-2.0 license texts before public release. Do not commit credentials or other secrets, including during private development.

## Analysis roadmap
1. Product Definition — complete
2. Functional Requirements — complete
3. Non-functional Requirements — complete
4. Common Data Model — complete
5. Provider Architecture — complete
6. Multi-language SDK Architecture — complete
7. Security & License Compliance — complete
8. MVP Scope — complete
9. Testing & Distribution — complete

Approved MVP scope: Rust core, Open Food Facts, USDA FoodData Central, and SDKs for Rust, Dart/Flutter, Python, JavaScript/TypeScript, Swift, Kotlin/Java and C#. See docs/mvp-scope.md. Validate asynchronous Dart-to-Rust custom provider callbacks in a proof of concept before promising equivalent support across bindings.
