"""Deterministic checks of the public Python models against the shared schema."""

from dataclasses import FrozenInstanceError
import asyncio
import json
import math
from pathlib import Path
import unittest

from openfood import calculate_nutrition, normalize_food_json
from openfood._models import (
    BatchItemStatus,
    BatchResult,
    BatchSupport,
    DataProfile,
    ErrorCode,
    ErrorDetails,
    FallbackConfig,
    FallbackTrigger,
    FilterCapabilities,
    Food,
    FoodField,
    FoodImage,
    Gtin,
    LookupResult,
    Nutrient,
    NutrientAmount,
    NutrientValueKind,
    NutritionBasis,
    NutritionSet,
    NutritionSource,
    Provenance,
    ProviderCapabilities,
    ProviderInfo,
    ProviderOutcomeStatus,
    ProviderStatus,
    QueryOptions,
    SdkError,
    SearchResult,
    Unit,
)


_FIXTURE = Path(__file__).resolve().parents[4] / "tests/fixtures/common/food.json"
_U64_MAX = (1 << 64) - 1


def _food() -> dict:
    return json.loads(_FIXTURE.read_text(encoding="utf-8"))


class ModelTests(unittest.TestCase):
    def test_food_roundtrip_preserves_wire_values_and_hides_source_payload(
        self,
    ) -> None:
        data = _food()
        data["provenance"]["retrieved_at"] = "2026-01-02T03:04:05.125123456Z"
        data["extensions"]["fixture"]["metadata"] = {"values": [0, None, "µg"]}
        food = Food.from_dict(data)
        self.assertEqual(food.gtin, "00036000291452")
        self.assertEqual(food.provenance.retrieved_at, "2026-01-02T03:04:05.125123456Z")
        self.assertEqual(food.nutrition.per_100g.protein.value, 0)
        self.assertIsNone(food.nutrition.per_100g.fat)
        self.assertEqual(food.nutrition.per_100ml.protein.value, 51.248178375505404)
        self.assertEqual(
            food.nutrition.serving("glass").get("fixture:unmapped").unit,
            Unit.INTERNATIONAL_UNIT,
        )
        self.assertEqual(food.allergens.traces, ())
        self.assertIsNone(food.allergens.__class__().traces)
        self.assertEqual(food.localization.variants["fr"].name, "Boisson à l’avoine")
        self.assertEqual(food.raw_data, data["raw_data"])
        self.assertNotIn("upstream", repr(food))
        self.assertNotIn("source_grade", repr(food))
        self.assertNotIn("future_field", food.to_dict())
        self.assertEqual(Food.from_dict(json.loads(json.dumps(food.to_dict()))), food)

        data["extensions"]["fixture"]["metadata"]["values"][0] = 9
        encoded = food.to_dict()
        self.assertEqual(encoded["extensions"]["fixture"]["metadata"]["values"][0], 0)
        encoded["extensions"]["fixture"]["metadata"]["values"][0] = 8
        self.assertEqual(food.extensions["fixture"]["metadata"]["values"][0], 0)
        with self.assertRaises(TypeError):
            food.extensions["fixture"]["metadata"]["values"][0] = 9
        with self.assertRaises(FrozenInstanceError):
            food.name = "changed"

    def test_gtin_unit_and_food_validation(self) -> None:
        self.assertEqual(Gtin("036000291452"), "00036000291452")
        self.assertEqual(Unit("provider:fl oz").code, "provider:fl oz")
        self.assertEqual(Unit("\ufeffg"), "\ufeffg")
        for value in ("036000291453", "00000000", "０３６０００２９１４５２"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                Gtin(value)
        for value in ("", "\u00a0g", "g\x85", "g\x00"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                Unit(value)
        data = _food()
        data["servings"].append(data["servings"][0])
        with self.assertRaisesRegex(ValueError, "unique"):
            Food.from_dict(data)

    def test_nutrition_tags_granular_sources_and_full_unsigned_range(self) -> None:
        data = {
            "amount": 0,
            "basis": "custom",
            "preparation": {"other": "soaked"},
            "source": {"index": _U64_MAX},
            "nutrients": {
                "fixture:compound": {
                    "value": 0,
                    "unit": "fixture:unit",
                    "kind": "sdk_calculated",
                    "original_kind": "estimated",
                    "source": {"index": _U64_MAX},
                    "qualifier": {"other": "trace"},
                },
                "fiber": None,
            },
        }
        nutrition = NutritionSet.from_dict(data)
        self.assertEqual(nutrition.source.index, _U64_MAX)
        self.assertEqual(nutrition.amount, 0)
        self.assertIsNone(nutrition.fiber)
        output = json.loads(json.dumps(nutrition.to_dict()))
        self.assertEqual(output["preparation"], {"other": "soaked"})
        self.assertEqual(
            output["nutrients"]["fixture:compound"],
            data["nutrients"]["fixture:compound"],
        )
        self.assertNotIn("fiber", output["nutrients"])
        for value in (-1, _U64_MAX + 1, True, 1.0, "1"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                NutritionSource.from_dict({"index": value})
        with self.assertRaises(ValueError):
            NutrientAmount(float("inf"), Unit.GRAM)

    def test_standard_getters_and_preferred_reference_follow_registry(self) -> None:
        values = {
            nutrient.value: NutrientAmount(idx, Unit.GRAM)
            for idx, nutrient in enumerate(Nutrient)
        }
        nutrition = NutritionSet(values)
        for nutrient in Nutrient:
            with self.subTest(nutrient=nutrient):
                self.assertIs(
                    getattr(nutrition, nutrient.value), values[nutrient.value]
                )
        data = _food()
        alternate = dict(data["nutrition"]["sets"][0], provider_recommended=False)
        alternate["nutrients"] = {"protein": {"value": 99, "unit": "g"}}
        data["nutrition"]["sets"].insert(0, alternate)
        self.assertEqual(Food.from_dict(data).nutrition.per_100g.protein.value, 0)

    def test_query_settings_retain_explicit_empty_false_and_priority(self) -> None:
        data = {
            "providers": ["fixture"],
            "profile": "nutrition",
            "fields": ["nutrition"],
            "nutrients": ["protein", "fixture:special"],
            "include_extensions": False,
            "filters": {"brand": "Example"},
            "fallback_languages": [],
            "provider_priorities": {"fixture": -1},
            "deduplicate": False,
        }
        options = QueryOptions.from_dict(data)
        self.assertIs(options.profile, DataProfile.NUTRITION)
        self.assertEqual(options.fields, (FoodField.NUTRITION,))
        self.assertEqual(options.to_dict(), data)
        data["providers"].append("other")
        data["provider_priorities"]["fixture"] = 4
        self.assertEqual(options.providers, ("fixture",))
        self.assertEqual(options.provider_priorities["fixture"], -1)
        self.assertEqual(QueryOptions().to_dict(), {})

    def test_provider_and_batch_descriptors_keep_typed_errors(self) -> None:
        failure = SdkError(
            ErrorCode.RATE_LIMIT,
            ErrorDetails(http_status=429, retry_after_millis=_U64_MAX),
        )
        error = failure.to_dict()
        self.assertEqual(SdkError.from_dict(error).details.retry_after_millis, _U64_MAX)
        self.assertEqual(str(failure), "rate_limit")
        descriptor = {
            "provider_id": "fixture",
            "outcome": {"status": "failed", "error": error},
        }
        success = {
            "provider_id": "empty",
            "outcome": {"status": "success", "retrieved_count": 0},
        }
        failed = LookupResult.from_dict({"items": [], "provider_results": [descriptor]})
        self.assertFalse(failed.is_partial)
        mixed = LookupResult.from_dict(
            {"items": [], "provider_results": [success, descriptor]}
        )
        self.assertTrue(mixed.is_partial)
        self.assertEqual(mixed.provider_results[0].outcome.retrieved_count, 0)
        self.assertIs(
            mixed.provider_results[0].outcome.status, ProviderOutcomeStatus.SUCCESS
        )
        self.assertEqual(
            json.loads(json.dumps(mixed.to_dict()))["provider_results"][1], descriptor
        )
        batch = BatchResult.from_dict(
            {
                "provider_id": "fixture",
                "items": [
                    {"external_id": "001", "outcome": {"status": "not_found"}},
                    {
                        "external_id": "002",
                        "outcome": {"status": "failed", "error": error},
                    },
                    {"external_id": "001", "outcome": {"status": "not_found"}},
                ],
            }
        )
        self.assertTrue(batch.is_partial)
        self.assertEqual(
            [item.external_id for item in batch.items], ["001", "002", "001"]
        )
        self.assertIs(batch.items[0].outcome.status, BatchItemStatus.NOT_FOUND)
        self.assertIs(failure.code, batch.items[1].outcome.error.code)
        self.assertEqual(batch.items[1].to_dict()["outcome"]["error"], error)

    def test_provider_info_parses_wire_capabilities(self) -> None:
        info = ProviderInfo.from_dict(
            {
                "id": "fixture",
                "enabled": True,
                "priority": -3,
                "capabilities": {"id_lookup": True, "filters": {"brand": True}},
                "status": "rate_limited",
            }
        )
        self.assertIs(info.status, ProviderStatus.RATE_LIMITED)
        self.assertTrue(info.capabilities.filters.brand)
        self.assertIs(info.capabilities.batch_support, BatchSupport.SDK_EMULATED)
        self.assertIs(
            ProviderCapabilities(batch_lookup=True).batch_support, BatchSupport.NATIVE
        )
        self.assertEqual(info.to_dict()["priority"], -3)

    def test_search_page_carries_a_single_continuation_and_exact_total(self) -> None:
        calls = 0
        terminal = SearchResult.from_dict(
            {
                "items": [],
                "total_count": None,
                "has_next_page": False,
                "provider_results": [],
            }
        )

        async def next_page() -> SearchResult:
            nonlocal calls
            calls += 1
            return terminal

        initial = SearchResult.from_dict(
            {
                "items": [],
                "total_count": _U64_MAX,
                "has_next_page": True,
                "provider_results": [],
            },
            next_page=next_page,
        )
        self.assertEqual(
            json.loads(json.dumps(initial.to_dict()))["total_count"], _U64_MAX
        )
        self.assertIs(asyncio.run(initial.next_page()), terminal)
        self.assertEqual(calls, 1)
        self.assertIsNone(asyncio.run(terminal.next_page()))
        self.assertNotIn("_next_page", initial.to_dict())

    def test_validation_collections_equality_and_fallback_models(self) -> None:
        # M-14: SdkError equality & hashability
        a = SdkError(ErrorCode.RATE_LIMIT, ErrorDetails(http_status=429))
        b = SdkError(ErrorCode.RATE_LIMIT, ErrorDetails(http_status=429))
        c = SdkError(ErrorCode.TIMEOUT)
        self.assertEqual(a, b)
        self.assertNotEqual(a, c)
        self.assertEqual(len({a, b, c}), 2)
        self.assertIn("RATE_LIMIT", repr(a))

        # M-14 + H-01: Iterable collections (set) for fields/nutrients/triggers and FallbackConfig
        opts = QueryOptions(
            fields={FoodField.NUTRITION},
            nutrients={Nutrient.PROTEIN},
            fallback=FallbackConfig(
                enabled=True,
                providers=("usda",),
                triggers={FallbackTrigger.PROVIDER_UNAVAILABLE, FallbackTrigger.PARSE},
                max_attempts=2,
            ),
        )
        wire = opts.to_dict()
        decoded = QueryOptions.from_dict(wire)
        self.assertEqual(decoded.fields, (FoodField.NUTRITION,))
        self.assertEqual(decoded.fallback.enabled, True)
        self.assertEqual(decoded.fallback.providers, ("usda",))
        self.assertEqual(decoded.fallback.max_attempts, 2)
        with self.assertRaises(TypeError):
            QueryOptions(nutrients="protein")

        # M-14 + M-01 + O-01 + O-05: validation and unknown enums
        with self.assertRaises(ValueError):
            NutrientAmount(-1.0, Unit.GRAM)
        neg_zero = NutrientAmount(-0.0, Unit.GRAM)
        self.assertFalse(math.copysign(1.0, neg_zero.value) < 0)
        self.assertIs(NutritionBasis("future_basis"), NutritionBasis.UNKNOWN)
        self.assertIs(NutrientValueKind("future_kind"), NutrientValueKind.UNKNOWN)

        with self.assertRaises(ValueError):
            FoodImage("")
        with self.assertRaises(TypeError):
            FilterCapabilities(brand=1)
        with self.assertRaises(TypeError):
            QueryOptions(deduplicate=1)
        with self.assertRaises(ValueError):
            Provenance(retrieved_at="2026-01-01T00:00:00")
        with self.assertRaises(ValueError):
            Provenance(retrieved_at="2026-02-31T00:00:00Z")
        p = Provenance(
            retrieved_at="2026-01-02T03:04:05.123456789Z",
            updated_at="2026-11-30T15:00:00+03:00",
        )
        self.assertEqual(p.retrieved_at, "2026-01-02T03:04:05.123456789Z")

        # Timestamp acceptance parity with Rust jiff::Timestamp::from_str.
        timestamp_cases = [
            "2026-01-01T00:00:00Z",
            "２０２６-01-01T00Z",
            "2026-01-01T00:00:00.１２３Z",
            "2026-01-01T00:00:00Z[UTC]",
            "2026-01-01T00:00:00Z[u-ca=iso8601]",
            "2026-01-01 00:00:00z",
            "20260101T000000Z",
            "2026-01-01T12:30Z",
            "2026-01-01T12Z",
            "2026-01-01T23:59:60,123456789+02:00",
            "2026-01-01T00:00:00+02",
            "2026-01-01T00:00:00+0200",
            "2026-01-01T00:00:00+02:00:30.5",
            "+002026-01-01T00:00:00Z",
            "-000100-02-29T00:00:00Z",
            "+000000-02-29T00:00:00Z",
            "1900-02-29T00:00:00Z",
            "2000-02-29T00:00:00Z",
            "-000000-01-01T00:00:00Z",
            "+2026-01-01T00:00:00Z",
            "12345-01-01T00:00:00Z",
            "+010000-01-01T00:00:00Z",
            "2026-01-01T00:00:00.1234567890Z",
            "2026-01-01T00:00:00+26:00",
            "2026-01-01T00:00:00+25:59:59.5",
            "9999-12-31T23:59:59-00:00",
            "9999-12-31T00:00:00-25:00",
            "-009999-01-01T00:00:00+25:00",
            "2026-01-01T00:00:00",
        ]
        base_food = _food()
        for ts in timestamp_cases:
            with self.subTest(timestamp=ts):
                payload = json.loads(json.dumps(base_food))
                payload["provenance"]["retrieved_at"] = ts
                try:
                    normalize_food_json(json.dumps(payload))
                    rust_ok = True
                except SdkError:
                    rust_ok = False
                try:
                    Provenance(retrieved_at=ts)
                    py_ok = True
                except ValueError:
                    py_ok = False
                self.assertEqual(py_ok, rust_ok, f"Timestamp parity mismatch for {ts!r}")
                if rust_ok:
                    self.assertEqual(
                        Provenance(retrieved_at=p.retrieved_at, updated_at=ts).updated_at, ts
                    )
                else:
                    with self.assertRaises(ValueError):
                        Provenance(retrieved_at=p.retrieved_at, updated_at=ts)

    def test_normalize_food_json_and_calculate_nutrition_helpers(self) -> None:
        fixture = Path(__file__).resolve().parents[4] / "tests/fixtures/common/food.json"
        food = normalize_food_json(fixture.read_text(encoding="utf-8"))
        self.assertEqual(food.name, "Example oat drink")
        self.assertEqual(food.nutrition.per_100g.calcium.value, 8.0)

        scaled = calculate_nutrition(food.nutrition, 200, Unit.GRAM)
        self.assertEqual(scaled.amount, 200.0)
        self.assertEqual(scaled.unit, Unit.GRAM)
        self.assertEqual(scaled.calcium.value, 16.0)
        self.assertEqual(scaled.protein.value, 0.0)

        with self.assertRaises(SdkError) as bad_json:
            normalize_food_json("{invalid")
        self.assertEqual(bad_json.exception.code, ErrorCode.INVALID_REQUEST)

        with self.assertRaises(SdkError) as incompatible:
            calculate_nutrition(food.nutrition, 100, Unit.KILOCALORIE)
        self.assertEqual(incompatible.exception.code, ErrorCode.UNSUPPORTED_OPERATION)
