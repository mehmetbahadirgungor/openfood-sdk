from __future__ import annotations

import asyncio
from datetime import timedelta
import json
import os
from pathlib import Path

from openfood import (
    ClientConfig,
    DataProfile,
    ErrorCode,
    LogLevel,
    NutritionBasis,
    OpenFoodClient,
    ProviderOutcomeStatus,
    QueryOptions,
    ResilienceConfig,
    RetryConfig,
    normalize_food_json,
)
from openfood_off import OpenFoodFactsProvider
from openfood_usda import UsdaProvider


async def main() -> None:
    base = os.environ["OPENFOOD_COMPAT_BASE_URL"]
    expected_path = Path(os.environ.get("OPENFOOD_COMPAT_EXPECTED", "tests/compatibility/expected.json"))
    exp = json.loads(expected_path.read_text(encoding="utf-8"))

    common_json = Path(exp["common_food_fixture"]).read_text(encoding="utf-8")
    common_food = normalize_food_json(common_json)
    assert common_food.name == exp["common_food_name"]
    assert common_food.gtin == exp["common_food_gtin"]

    config = ClientConfig(
        resilience=ResilienceConfig(timeout=timedelta(seconds=10), retry=RetryConfig(max_retries=0)),
        log_level=LogLevel.NONE,
    )
    async with OpenFoodClient(
        config=config,
        providers=[
            OpenFoodFactsProvider(
                user_agent="OpenFood Compatibility/0.1 (contact@example.invalid)",
                product_base=f"{base}/off",
                search_base=f"{base}/off",
            ),
            UsdaProvider.with_proxy(base_url=f"{base}/usda/fdc/v1"),
        ],
    ) as client:
        off_lookup = await client.get_by_barcode(
            exp["off_barcode"],
            options=QueryOptions(providers=("off",), profile=DataProfile.NUTRITION),
        )
        off_food = off_lookup.items[0].primary
        assert off_food.identity.provider_id == "off"
        assert off_food.name == exp["off_name"]
        assert off_food.provenance.license == exp["off_license"]
        per_100g = off_food.nutrition.per_100g
        assert per_100g is not None and per_100g.basis == NutritionBasis.STANDARD_AMOUNT
        assert per_100g.protein.value == exp["off_protein_g"]
        assert per_100g.energy_kcal.value == exp["off_energy_kcal"]
        assert per_100g.energy_kj.value == exp["off_energy_kj"]

        usda_lookup = await client.get_by_id(
            exp["usda_id"],
            provider="usda",
            options=QueryOptions(profile=DataProfile.NUTRITION),
        )
        usda_food = usda_lookup.items[0].primary
        assert usda_food.identity.provider_id == "usda"
        assert usda_food.name == exp["usda_name"]
        assert usda_food.provenance.license == exp["usda_license"]
        usda_set = usda_food.nutrition.per_100g
        assert usda_set is not None
        assert usda_set.protein.value == exp["usda_protein_g"]
        assert usda_set.fat is None and usda_set.energy_kcal is None
        assert usda_set.energy_atwater_general.value == exp["usda_energy_atwater_general"]
        assert usda_set.energy_atwater_specific.value == exp["usda_energy_atwater_specific"]

        batch = await client.get_batch((exp["usda_batch_id"],), provider="usda")
        assert batch.items[0].outcome.food is not None
        assert batch.items[0].outcome.food.name == exp["usda_batch_name"]

        page = await client.search(exp["search_query"], options=QueryOptions(page_size=5))
        assert len(page.items) >= 2
        assert all(r.outcome.status != ProviderOutcomeStatus.FAILED for r in page.provider_results)
        providers_seen = {g.primary.identity.provider_id for g in page.items}
        assert {"off", "usda"} <= providers_seen

    for prefix, expected_code, expected_retry in (
        ("err-429", ErrorCode.RATE_LIMIT, 5000),
        ("err-503", ErrorCode.PROVIDER_UNAVAILABLE, None),
        ("err-parse", ErrorCode.PARSE, None),
    ):
        async with OpenFoodClient(
            config=config,
            providers=[
                OpenFoodFactsProvider(
                    user_agent="OpenFood Compatibility/0.1 (contact@example.invalid)",
                    product_base=f"{base}/{prefix}",
                    search_base=f"{base}/{prefix}",
                )
            ],
        ) as err_client:
            res = await err_client.get_by_barcode(exp["off_barcode"])
            err = res.provider_results[0].outcome.error
            assert err is not None and err.code == expected_code
            actual_retry = err.details.retry_after_millis if err.details is not None else None
            assert actual_retry == expected_retry

    print("PASS Python compatibility runner")


if __name__ == "__main__":
    asyncio.run(main())
