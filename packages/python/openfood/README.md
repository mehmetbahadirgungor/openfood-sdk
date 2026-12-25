# OpenFood SDK for Python

The Python core package exposes an asyncio client backed by the shared Rust SDK.
It provides typed food and nutrition records, search and lookup, per-client
provider management, and cooperative cancellation.

```bash
pip install openfood openfood-off openfood-usda
```

```python
import asyncio

from openfood import DataProfile, OpenFoodClient, QueryOptions
from openfood_off import OpenFoodFactsProvider


async def main() -> None:
    provider = OpenFoodFactsProvider(user_agent="MyApp/1.0 (me@example.com)")
    async with OpenFoodClient(providers=[provider]) as client:
        result = await client.get_by_barcode(
            "3017620422003",
            options=QueryOptions(profile=DataProfile.NUTRITION),
        )
        food = result.items[0].primary
        print(food.name, food.nutrition.per_100g.energy_kcal.value, "kcal per 100 g")


asyncio.run(main())
```

The default profile returns identity, name, brands and provenance, so `nutrition`
is empty unless you request it. Select the nutrition profile as shown to include it.

Use `async with OpenFoodClient(providers=[...]) as client` to close a client
automatically. Implement `FoodProvider` to use an application-owned data source.
Provider methods receive a read-only cancellation signal for that attempt.

Pass `ClientConfig` to set client defaults, concurrency, cache, and resilience.
Pass `ProviderConfig` when registering a provider to override its defaults and
priority. Durations use `datetime.timedelta`. Native providers retain their own
source-specific restrictions.

The client writes redacted diagnostics to standard error. Set
`ClientConfig(log_level=LogLevel.DEBUG)` to include provider selection and cache
hits, or `LogLevel.NONE` to disable diagnostics for that client.

To use custom ranking, pass a synchronous or asynchronous `ranker` to the
client and select `RankingStrategy.CUSTOM` in query options. Return one signed
64-bit integer score per candidate in request order. Higher scores come first,
with ties kept in input order. The request includes a cancellation signal.

The repository's Python checks install the compiled wheel into a fresh virtual
environment and run the standalone pantry example. See the
[implementation ledger](https://github.com/mehmetbahadirgungor/openfood-sdk/blob/main/IMPLEMENTATION_STATUS.md)
for the verified interpreter and package matrix.
