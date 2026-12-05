"""Search app-owned pantry data with an installed OpenFood wheel."""

import asyncio

from openfood import (
    Food,
    FoodIdentity,
    FoodProvider,
    OpenFoodClient,
    Provenance,
    ProviderCapabilities,
    ProviderRequestOptions,
    ProviderSearchPage,
    ProviderSearchRequest,
)


class Pantry(FoodProvider):
    id = "pantry"
    capabilities = ProviderCapabilities(text_search=True)
    foods = (
        Food(
            identity=FoodIdentity(provider_id="pantry", external_id="rolled-oats"),
            name="Rolled oats",
            provenance=Provenance(retrieved_at="2026-01-01T00:00:00Z"),
        ),
        Food(
            identity=FoodIdentity(provider_id="pantry", external_id="brown-rice"),
            name="Brown rice",
            provenance=Provenance(retrieved_at="2026-01-01T00:00:00Z"),
        ),
    )

    async def search(
        self, request: ProviderSearchRequest, options: ProviderRequestOptions
    ) -> ProviderSearchPage:
        query = request.query.casefold()
        matches = tuple(food for food in self.foods if query in food.name.casefold())
        return ProviderSearchPage(
            matches[: request.page_size], total_count=len(matches)
        )


async def main() -> None:
    async with OpenFoodClient(providers=[Pantry()]) as client:
        result = await client.search("oats")
        for group in result.items:
            print(f"{group.primary.name} ({group.primary.identity.provider_id})")


if __name__ == "__main__":
    asyncio.run(main())
