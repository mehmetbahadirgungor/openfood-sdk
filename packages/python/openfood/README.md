# OpenFood SDK for Python

The Python core package exposes an asyncio client backed by the shared Rust SDK.
It provides typed food and nutrition records, search and lookup, per-client
provider management, and cooperative cancellation.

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

```python
import asyncio
from openfood import OpenFoodClient, QueryOptions, DataProfile

async def main(provider) -> None:
    async with OpenFoodClient(providers=[provider]) as client:
        page = await client.search(
            "rolled oats",
            options=QueryOptions(profile=DataProfile.NUTRITION),
        )
        for group in page.items:
            print(group.primary.name)

asyncio.run(main(provider))
```

The repository's Python checks install the compiled wheel into a fresh virtual
environment and run the standalone pantry example. See the
[implementation ledger](https://github.com/mehmetbahadirgungor/openfood-sdk/blob/main/IMPLEMENTATION_STATUS.md)
for the verified interpreter and package matrix.
