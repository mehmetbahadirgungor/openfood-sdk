# Open Food Facts for Python

Install the `openfood-off` wheel to use Open Food Facts with the OpenFood SDK.
Identify your application with its name, version, and contact address or URL.

```python
from openfood import OpenFoodClient
from openfood_off import OpenFoodFactsProvider


async def search_oats():
    provider = OpenFoodFactsProvider(
        user_agent="ExamplePantry/1.0 (pantry@example.invalid)",
    )
    async with OpenFoodClient(providers=[provider]) as client:
        return await client.search("rolled oats")
```

The default endpoints are Product Opener and Search-a-licious. For compatible
HTTPS endpoints, pass both `product_base` and `search_base`.

Preserve source attribution and follow the ODbL for the database. Images and
other assets can carry separate licenses. Consult the
[Open Food Facts terms of use](https://world.openfoodfacts.org/terms-of-use)
when using or redistributing the data.
