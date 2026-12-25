# USDA FoodData Central for Python

Use USDA FoodData Central with the OpenFood SDK:

```bash
pip install openfood openfood-usda
```

Supply the API key from your application's local configuration.

```python
from openfood import DataProfile, OpenFoodClient, QueryOptions
from openfood_usda import UsdaProvider


async def get_food(api_key: str):
    async with OpenFoodClient(providers=[UsdaProvider(api_key=api_key)]) as client:
        return await client.get_by_id(
            "171077",
            provider="usda",
            options=QueryOptions(profile=DataProfile.NUTRITION),
        )
```

The default profile returns identity, name, brands and provenance, so `nutrition`
is empty unless you request it. Select the nutrition profile as shown to include it.

Use `UsdaProvider.with_proxy(base_url=...)` for a compatible consumer-operated
HTTPS endpoint implementing the FoodData Central v1 API. The proxy supplies its
own upstream credentials. Use a trusted backend when distributing the client
would expose a confidential key.

FoodData Central data is available under CC0 1.0. Retain the source attribution
on results and follow the
[FoodData Central API terms and quotas](https://fdc.nal.usda.gov/api-guide/).
