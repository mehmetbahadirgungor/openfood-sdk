# Open Food Facts for Python

Use Open Food Facts with the OpenFood SDK:

```bash
pip install openfood openfood-off
```

Identify your application with its name, version, and contact address or URL.

```python
from openfood import DataProfile, OpenFoodClient, QueryOptions
from openfood_off import OpenFoodFactsProvider


async def search_oats():
    provider = OpenFoodFactsProvider(
        user_agent="ExamplePantry/1.0 (pantry@example.invalid)",
    )
    async with OpenFoodClient(providers=[provider]) as client:
        return await client.search(
            "rolled oats",
            options=QueryOptions(profile=DataProfile.NUTRITION),
        )
```

The default profile returns identity, name, brands and provenance, so `nutrition`
is empty unless you request it. Select the nutrition profile as shown to include it.

The default endpoints are Product Opener and Search-a-licious. For compatible
HTTPS endpoints, pass both `product_base` and `search_base`.

Preserve source attribution and follow the ODbL for the database. Images and
other assets can carry separate licenses. Consult the
[Open Food Facts terms of use](https://world.openfoodfacts.org/terms-of-use)
when using or redistributing the data.
