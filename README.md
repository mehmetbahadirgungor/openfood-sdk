# OpenFood SDK

**One typed API for food and nutrition data from different sources.**

Every food database has its own structure, field names, units and gaps. If your
app needs more than one of them, you end up writing and maintaining the code that
reconciles them. OpenFood does that part for you: it queries several providers at
once and returns every record in the same model, with its source still attached.

It includes providers for **Open Food Facts** and **USDA FoodData Central**, and
you can add your own. The core is written in Rust, with native packages for
Python, JavaScript/TypeScript, Dart/Flutter, Kotlin/Java, Swift, C# and Rust.

[![crates.io](https://img.shields.io/crates/v/openfood)](https://crates.io/crates/openfood)
[![PyPI](https://img.shields.io/pypi/v/openfood)](https://pypi.org/project/openfood/)
[![npm](https://img.shields.io/npm/v/openfood)](https://www.npmjs.com/package/openfood)
[![pub.dev](https://img.shields.io/pub/v/openfood)](https://pub.dev/packages/openfood)
[![NuGet](https://img.shields.io/nuget/v/OpenFood)](https://www.nuget.org/packages/OpenFood)

**[Try the live demo](https://mehmetbahadirgungor.github.io/openfood-sdk/)**, no installation needed.

## Quick start

```bash
pip install openfood openfood-off openfood-usda
```

```python
import asyncio

from openfood import DataProfile, OpenFoodClient, QueryOptions
from openfood_off import OpenFoodFactsProvider
from openfood_usda import UsdaProvider


async def main() -> None:
    providers = [
        OpenFoodFactsProvider(user_agent="MyApp/1.0 (me@example.com)"),
        UsdaProvider(api_key="DEMO_KEY"),  # Get a free key at https://fdc.nal.usda.gov/api-key-signup
    ]
    async with OpenFoodClient(providers=providers) as client:
        result = await client.search(
            "hummus", options=QueryOptions(profile=DataProfile.NUTRITION, page_size=3)
        )
        for group in result.items:
            food = group.primary
            per_100g = food.nutrition.per_100g if food.nutrition else None
            energy = per_100g.energy_kcal if per_100g else None
            if energy:
                print(
                    f"{food.identity.provider_id:5}{energy.value:6.0f} kcal"
                    f"  {energy.kind.value:16}{food.provenance.license:10}{food.name}"
                )


asyncio.run(main())
```

Output on 2026-12-25 (live data changes over time):

```text
usda    321 kcal  source_computed CC0-1.0   HUMMUS
usda    250 kcal  source_computed CC0-1.0   HUMMUS
usda    200 kcal  source_computed CC0-1.0   HUMMUS
off     133 kcal  reported        ODbL-1.0  Hummus Roasted Garlic
off     400 kcal  reported        ODbL-1.0  Tasty traditional hummus with crackers, olive oil & sea salt
off     250 kcal  reported        ODbL-1.0  Original Hummus With Flatbread, Original
```

Two sources, one shape. Each value says whether the source reported it, computed
it or estimated it, and each record keeps its data license.

> **Nutrition is opt-in.** The default profile returns identity, name, brands and
> provenance. Select the `NUTRITION` profile, as above, to get nutrient values.

## Install

| Language | Package | Guide |
| --- | --- | --- |
| Python 3.10+ | `pip install openfood openfood-off openfood-usda` | [Guide](packages/python/openfood/README.md) |
| Node.js 22+ and browsers | `npm install openfood openfood-off openfood-usda` | [Guide](packages/javascript/openfood/README.md) |
| Dart 3.10+ and Flutter 3.38+ | `dart pub add openfood openfood_off openfood_usda` | [Guide](packages/dart/openfood/README.md) |
| Rust 1.91+ | `cargo add openfood openfood-off openfood-usda` | [Guide](crates/openfood/README.md) |
| Kotlin and Java 17+ | `io.github.mehmetbahadirgungor:openfood-jvm:0.1.0` | [Guide](packages/jvm/README.md) |
| Android API 24+ | `io.github.mehmetbahadirgungor:openfood-android:0.1.0` | [Guide](packages/jvm/README.md) |
| Swift 6, macOS 13+, iOS 16+ | [`openfood-swift`](https://github.com/mehmetbahadirgungor/openfood-swift) | [Guide](packages/swift/openfood/README.md) |
| .NET 10 | `dotnet add package OpenFood` | [Guide](packages/dotnet/OpenFood/README.md) |

The core works without any provider. Install only the ones you need.

## What it handles for you

- **One data model.** Foods, servings, nutrients, units and reference amounts look
  the same whichever source they come from.
- **Honest values.** Missing is never turned into zero. Conflicting values from
  different sources stay separate and are never averaged or silently merged.
- **Provenance.** Records carry their source URL, retrieval time and license.
- **Several sources at once.** Concurrent queries, deduplication, ranking and
  fallback. If one provider fails, you still get the results of the others.
- **Network behavior.** Timeouts, retries, rate limits, a circuit breaker, caching
  and cancellation.
- **Your own data.** Implement `FoodProvider` in your language to plug in a local
  database or another API. See the [examples](examples).
- **No middleman.** Requests go directly from your app to the source. There is no
  OpenFood server and no telemetry.

## When to use something else

If you only need Open Food Facts, their official
[Python](https://github.com/openfoodfacts/openfoodfacts-python),
[Dart](https://github.com/openfoodfacts/openfoodfacts-dart) and
[JavaScript](https://github.com/openfoodfacts/openfoodfacts-js) SDKs expose more of
that API, including contributing products. OpenFood is read-only and is meant for
apps that combine sources or want the same API in several languages.

## Try it in a browser

The [live demo](https://mehmetbahadirgungor.github.io/openfood-sdk/) ([source](examples/web-demo/README.md)) searches live Open Food Facts data
next to a small USDA dataset, entirely client-side with WebAssembly.

## Status and limitations

`v0.1.0` is the first full release. The API can still change before `1.0`.

- Android and iOS builds are tested on emulators and simulators, not yet on
  physical devices.
- Linux builds need glibc 2.34 or newer. Alpine (musl) is not supported.
- Windows needs the Microsoft Visual C++ v14 Redistributable.
- In a browser, USDA requests must go through your own HTTPS proxy, because an API
  key in client code is public.

See [Platform support and validation](docs/platform-support.md) for the tested
versions of each platform.

## Contributing

Bug reports, questions and ideas for new providers are welcome in
[Issues](https://github.com/mehmetbahadirgungor/openfood-sdk/issues). To build
the project, install Rust with [rustup](https://rustup.rs/) and run:

```bash
bash scripts/test/rust.sh
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for the test commands of each language,
[SECURITY.md](SECURITY.md) for reporting vulnerabilities and
[CHANGELOG.md](CHANGELOG.md) for release notes.

## License and data terms

- **SDK source code:** Dual-licensed under [MIT](LICENSE-MIT) or
  [Apache-2.0](LICENSE-APACHE) (`MIT OR Apache-2.0`). Third-party dependency
  notices are tracked in [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt).
- **Provider data:** The SDK license does not override upstream food-database
  terms (for example, Open Food Facts database content under ODbL and product
  images under separate terms, or USDA FoodData Central under CC0 1.0). See
  [Security and License Compliance](docs/security-license-compliance.md).

OpenFood SDK is an independent project. It is not affiliated with or endorsed by
Open Food Facts or the U.S. Department of Agriculture.
