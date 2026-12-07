use std::collections::{BTreeMap, BTreeSet};

use openfood_types::{
    DataProfile, Food, FoodDetails, FoodField, FoodIdentity, FoodProjection, FoodType,
    LanguageFallback, Localization, LocalizedFood, ModelError, Provenance, RawData, Serving,
    ServingDetails, StandardNutrient, Timestamp, Unit,
};
use serde_json::{Value, json};

const FOOD: &str = include_str!("../../../tests/fixtures/common/food.json");

#[test]
fn round_trip_preserves_food_semantics_and_original_payload() {
    let food: Food = serde_json::from_str(FOOD).unwrap();
    assert_eq!(food.name(), "Example oat drink");
    assert_eq!(food.identity().provider_id(), "fixture");
    assert_eq!(food.identity().external_id(), "000123");
    assert_eq!(food.gtin().unwrap().as_str(), "00036000291452");
    assert_eq!(food.brands().unwrap(), ["Example"]);
    let serving = &food.servings().unwrap()[0];
    assert_eq!(serving.id(), "glass");
    assert_eq!(serving.amount(), 1.0);
    assert_eq!(serving.unit().as_str(), "glass");
    assert_eq!(serving.details().volume_ml, Some(250.0));
    assert_eq!(serving.details().weight_g, None);
    assert_eq!(food.details().food_type, Some(FoodType::Branded));
    assert_eq!(
        food.details().raw_data.as_ref().unwrap().as_str(),
        " {\"upstream\": true, \"number\": 0.00}\n"
    );
    let serialized = serde_json::to_value(&food).unwrap();
    assert_eq!(
        serialized["provenance"]["retrieved_at"],
        "2026-01-02T03:04:05.125Z"
    );
    assert_eq!(
        serialized["nutrition"]["sets"][0]["nutrients"]["protein"]["value"].as_f64(),
        Some(0.0)
    );
    assert!(
        serialized["nutrition"]["sets"][1]["nutrients"]
            .get("calcium")
            .is_none()
    );
    assert!(serialized.get("future_field").is_none());
    assert_eq!(serde_json::from_value::<Food>(serialized).unwrap(), food);
    let encoded = serde_json::to_string(&food).unwrap();
    let decoded: Food = serde_json::from_str(&encoded).unwrap();
    let protein = decoded
        .nutrition()
        .unwrap()
        .per_100ml()
        .unwrap()
        .protein()
        .unwrap();
    assert_eq!(protein.value().to_bits(), 51.248178375505404_f64.to_bits());
    assert_eq!(decoded, food);
    let debug = format!("{food:?}");
    assert!(!debug.contains("source_grade"));
    assert!(!debug.contains("upstream"));
    assert_eq!(RawData::new("x").as_str(), "x");
}

#[test]
fn required_fields_and_units_are_validated_on_import() {
    let mut minimal = json!({
        "identity": {"provider_id": "fixture", "external_id": "00-unknown"},
        "name": "An apple",
        "provenance": {"retrieved_at": "2026-01-02T04:04:05.125+01:00"},
        "food_type": "future_category"
    });
    let food = serde_json::from_value::<Food>(minimal.clone()).unwrap();
    assert_eq!(
        food.provenance().retrieved_at.to_string(),
        "2026-01-02T03:04:05.125Z"
    );
    assert_eq!(food.details().food_type, Some(FoodType::Unknown));
    assert!(food.gtin().is_none());
    assert!(food.details().allergens.is_none());
    assert!(food.nutrition().is_none());
    minimal["servings"] = json!([{"id": "piece", "amount": 0, "unit": "slice"}]);
    assert!(serde_json::from_value::<Food>(minimal.clone()).is_err());
    minimal.as_object_mut().unwrap().remove("servings");
    minimal["name"] = json!(" ");
    assert!(serde_json::from_value::<Food>(minimal.clone()).is_err());
    minimal["name"] = json!("An apple");
    minimal["provenance"] = json!({"retrieved_at": "2026-01-02"});
    assert!(serde_json::from_value::<Food>(minimal.clone()).is_err());
    minimal.as_object_mut().unwrap().remove("provenance");
    assert!(serde_json::from_value::<Food>(minimal).is_err());

    for (amount, details, expected) in [
        (f64::NAN, ServingDetails::default(), "serving amount"),
        (
            1.0,
            ServingDetails {
                weight_g: Some(-1.0),
                ..ServingDetails::default()
            },
            "serving weight",
        ),
        (
            1.0,
            ServingDetails {
                volume_ml: Some(f64::INFINITY),
                ..ServingDetails::default()
            },
            "serving volume",
        ),
    ] {
        assert_eq!(
            Serving::new("piece", amount, Unit::GRAM, details),
            Err(ModelError::InvalidQuantity(expected))
        );
    }
    assert!(Serving::new("", 1.0, Unit::GRAM, ServingDetails::default()).is_err());
}

#[test]
fn normalizes_null_nutrients_and_rejects_ambiguous_serving_links() {
    let mut food: Value = serde_json::from_str(FOOD).unwrap();
    food["nutrition"]["sets"][0]["nutrients"]["calcium"] = Value::Null;
    let normalized: Food = serde_json::from_value(food.clone()).unwrap();
    let per_100g = normalized.nutrition().unwrap().per_100g().unwrap();
    assert!(per_100g.calcium().is_none());
    assert_eq!(per_100g.protein().unwrap().value(), 0.0);
    food["servings"]
        .as_array_mut()
        .unwrap()
        .push(json!({"id": "glass", "amount": 2, "unit": "glass"}));
    let error = serde_json::from_value::<Food>(food).unwrap_err();
    assert!(error.to_string().contains("serving IDs must be unique"));

    for nutrients in [
        r#"{"protein":null,"protein":{"value":0,"unit":"g"}}"#,
        r#"{"protein":{"value":0,"unit":"g"},"protein":null}"#,
        r#"{"protein":null,"protein":null}"#,
    ] {
        let input = format!(r#"{{"nutrients": {nutrients}}}"#);
        let error = serde_json::from_str::<openfood_types::NutritionSet>(&input).unwrap_err();
        assert!(error.to_string().contains("duplicate nutrient"));
    }
}

#[test]
fn projects_profiles_and_preserves_required_fields() {
    let food: Food = serde_json::from_str(FOOD).unwrap();
    for (projection, expected) in [
        (FoodProjection::default(), vec!["brands"]),
        (
            FoodProjection::new(DataProfile::Nutrition, None, None, false, false),
            vec!["brands", "nutrition", "servings"],
        ),
        (
            FoodProjection::new(DataProfile::Product, None, None, false, false),
            vec!["allergens", "brands", "ingredients", "media"],
        ),
        (
            FoodProjection::new(DataProfile::Full, None, None, false, false),
            vec![
                "additives",
                "allergens",
                "brands",
                "categories",
                "description",
                "food_type",
                "ingredients",
                "localization",
                "manufacturer",
                "media",
                "nutrition",
                "packaging",
                "servings",
                "tags",
            ],
        ),
        (
            FoodProjection::new(DataProfile::Custom, None, None, false, false),
            vec![],
        ),
    ] {
        let mut selected = food.clone();
        projection.apply(&mut selected);
        assert_eq!(selected.identity(), food.identity());
        assert_eq!(selected.provenance(), food.provenance());
        assert_eq!(selected.name(), food.name());
        let value = serde_json::to_value(selected).unwrap();
        let keys = value.as_object().unwrap().keys().map(String::as_str);
        assert_eq!(
            keys.filter(|key| !matches!(*key, "identity" | "provenance" | "name"))
                .collect::<Vec<_>>(),
            expected
        );
    }
}

#[test]
fn explicit_fields_and_nutrients_replace_profile_and_opt_ins_are_independent() {
    let food: Food = serde_json::from_str(FOOD).unwrap();
    for (include_extensions, include_raw_data) in [(true, false), (false, true)] {
        let nutrient_ids = BTreeSet::from([StandardNutrient::Protein.into()]);
        let projection = FoodProjection::new(
            DataProfile::Full,
            Some(BTreeSet::from([FoodField::Tags])),
            Some(nutrient_ids.clone()),
            include_extensions,
            include_raw_data,
        );
        assert_eq!(projection.nutrients(), Some(&nutrient_ids));
        assert_eq!(projection.includes_extensions(), include_extensions);
        assert_eq!(projection.includes_raw_data(), include_raw_data);
        let mut selected = food.clone();
        projection.apply(&mut selected);
        assert!(selected.brands().is_none());
        assert!(selected.servings().is_none());
        assert!(selected.details().tags.is_some());
        assert_eq!(selected.details().extensions.is_some(), include_extensions);
        assert_eq!(selected.details().raw_data.is_some(), include_raw_data);
        let selected = serde_json::to_value(selected).unwrap();
        let sets = selected["nutrition"]["sets"].as_array().unwrap();
        assert_eq!(sets.len(), 3);
        assert_eq!(
            sets[0]["nutrients"]
                .as_object()
                .unwrap()
                .keys()
                .collect::<Vec<_>>(),
            [&"protein".to_owned()]
        );
        assert_eq!(sets[0]["nutrients"]["protein"]["value"].as_f64(), Some(0.0));
        assert_eq!(sets[2]["nutrients"], Value::Object(serde_json::Map::new()));
    }
}

#[test]
fn language_selection_preserves_unlocalized_fields_on_original_fallback_and_matches_bcp47() {
    let mut food: Food = serde_json::from_str(FOOD).unwrap();
    assert!(food.select_language("fr", &[], LanguageFallback::Original));
    assert_eq!(food.name(), "Boisson à l’avoine");
    assert_eq!(
        food.details().description.as_deref(),
        Some("A synthetic fixture for model compatibility")
    );
    assert_eq!(
        food.details()
            .ingredients
            .as_ref()
            .unwrap()
            .items
            .as_deref(),
        Some(&["Water".to_owned(), "oats".to_owned()][..])
    );

    let mut strict_food: Food = serde_json::from_str(FOOD).unwrap();
    assert!(strict_food.select_language("fr", &[], LanguageFallback::None));
    assert_eq!(strict_food.name(), "Boisson à l’avoine");
    assert_eq!(strict_food.details().description, None);
    assert_eq!(strict_food.details().ingredients, None);

    let mut regional = Food::new(
        FoodIdentity::new("fixture", "001", None).unwrap(),
        "Oat drink",
        Provenance::new(Timestamp::UNIX_EPOCH),
        FoodDetails {
            localization: Some(Localization {
                language: Some("fr-FR".into()),
                variants: BTreeMap::from([
                    (
                        "en-US".into(),
                        LocalizedFood {
                            name: Some("American oat drink".into()),
                            ..LocalizedFood::default()
                        },
                    ),
                    (
                        "zh-Hant".into(),
                        LocalizedFood {
                            name: Some("燕麥飲".into()),
                            ..LocalizedFood::default()
                        },
                    ),
                ]),
            }),
            ..FoodDetails::default()
        },
    )
    .unwrap();
    assert!(regional.select_language("en", &[], LanguageFallback::None));
    assert_eq!(regional.name(), "American oat drink");

    assert!(regional.select_language("zh-Hant-TW", &[], LanguageFallback::None));
    assert_eq!(regional.name(), "燕麥飲");

    // FR-038 / FR-041: An exact language variant wins over a regional original language tag.
    let mut regional_original = Food::new(
        FoodIdentity::new("fixture", "002", None).unwrap(),
        "American oats",
        Provenance::new(Timestamp::UNIX_EPOCH),
        FoodDetails {
            description: Some("US desc".into()),
            ingredients: Some(openfood_types::Ingredients {
                text: Some("US ingredients".into()),
                items: None,
            }),
            localization: Some(Localization {
                language: Some("en-US".into()),
                variants: BTreeMap::from([(
                    "en".into(),
                    LocalizedFood {
                        name: Some("Generic oats".into()),
                        description: Some("Generic desc".into()),
                        ingredients_text: Some("Generic ingredients".into()),
                    },
                )]),
            }),
            ..FoodDetails::default()
        },
    )
    .unwrap();
    assert!(regional_original.select_language("en", &[], LanguageFallback::None));
    assert_eq!(regional_original.name(), "Generic oats");
    assert_eq!(
        regional_original.details().description.as_deref(),
        Some("Generic desc")
    );
    assert_eq!(
        regional_original
            .details()
            .localization
            .as_ref()
            .unwrap()
            .language
            .as_deref(),
        Some("en")
    );
    assert!(
        regional_original
            .details()
            .localization
            .as_ref()
            .unwrap()
            .variants
            .contains_key("en-US")
    );

    // Without an exact "en" variant, original "en-US" satisfies "en" via prefix match.
    let mut prefix_only = Food::new(
        FoodIdentity::new("fixture", "003", None).unwrap(),
        "American oats",
        Provenance::new(Timestamp::UNIX_EPOCH),
        FoodDetails {
            localization: Some(Localization {
                language: Some("en-US".into()),
                variants: BTreeMap::new(),
            }),
            ..FoodDetails::default()
        },
    )
    .unwrap();
    assert!(prefix_only.select_language("en", &[], LanguageFallback::None));
    assert_eq!(prefix_only.name(), "American oats");
}
