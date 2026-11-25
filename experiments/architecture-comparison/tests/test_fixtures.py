import json
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


def read_fixture(name):
    return json.loads((ROOT / "fixtures" / name).read_text(encoding="utf-8"))


class FixtureContractTests(unittest.TestCase):
    def test_off_response_has_representative_search_fields(self):
        response = read_fixture("off-apple.json")
        self.assertEqual(response["count"], len(response["products"]))
        product = response["products"][0]
        self.assertTrue(product["code"].isdigit())
        self.assertIn("energy-kcal_100g", product["nutriments"])

    def test_usda_response_has_representative_search_fields(self):
        response = read_fixture("usda-apple.json")
        food = response["foods"][0]
        self.assertIsInstance(food["fdcId"], int)
        self.assertTrue(any(item["nutrientId"] == 1008 for item in food["foodNutrients"]))

    def test_expected_contract_groups_shared_gtin_without_merging_records(self):
        expected = read_fixture("expected-apple.json")
        gtin_group, custom_group = expected["groups"]
        self.assertEqual(gtin_group["gtin"], "00036000291452")
        self.assertEqual([f["providerId"] for f in gtin_group["foods"]], ["off", "usda"])
        self.assertEqual(len(gtin_group["foods"]), 2)
        self.assertIsNone(custom_group["gtin"])
        self.assertEqual(custom_group["foods"][0]["providerId"], "orchard")
        self.assertNotIn("fat", gtin_group["foods"][0]["nutrients"])
        self.assertIn("fat", gtin_group["foods"][1]["nutrients"])

    def test_custom_provider_contract_is_async_result_model_shape(self):
        foods = read_fixture("custom-apple.json")
        food = foods[0]
        self.assertEqual(food["providerId"], "orchard")
        self.assertIsNone(food["gtin"])
        self.assertEqual(food["nutrients"]["energy"]["basis"], "per_100g")


if __name__ == "__main__":
    unittest.main()
