use std::{borrow::Cow, collections::BTreeMap, num::NonZeroU64};

use openfood_types::{
    ErrorCode, Extensions, Food, FoodDetails, FoodIdentity, FoodProjection, FoodType, Gtin,
    Ingredients, NutrientAmount, NutrientId, NutrientQualifier, NutrientValueKind, Nutrition,
    NutritionBasis, NutritionSet, NutritionSource, PreparationState, Provenance, RawData, SdkError,
    Serving, ServingDetails, StandardNutrient, Timestamp, Unit,
};
use serde::Deserialize;
use serde_json::{Value, value::RawValue};
use web_time::{SystemTime, UNIX_EPOCH};

use crate::{ID, decode};

pub(crate) struct ResponseContext {
    retrieved_at: Timestamp,
    raw: Option<RawData>,
    include_extensions: bool,
}

impl ResponseContext {
    pub(crate) fn new(bytes: &[u8], projection: &FoodProjection) -> Result<Self, SdkError> {
        let current = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_err(|_| SdkError::new(ErrorCode::ProviderUnavailable))?;
        let seconds = i64::try_from(current.as_secs())
            .map_err(|_| SdkError::new(ErrorCode::ProviderUnavailable))?;
        let retrieved_at = Timestamp::new(seconds, current.subsec_nanos() as i32)
            .map_err(|_| SdkError::new(ErrorCode::ProviderUnavailable))?;
        let raw = if projection.includes_raw_data() {
            Some(RawData::new(
                std::str::from_utf8(bytes).map_err(|_| parse_error())?,
            ))
        } else {
            None
        };
        Ok(Self {
            retrieved_at,
            raw,
            include_extensions: projection.includes_extensions(),
        })
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct SourceIdentity {
    pub(crate) fdc_id: NonZeroU64,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct SourceFood<'a> {
    pub(crate) fdc_id: NonZeroU64,
    description: String,
    #[serde(alias = "datatype")]
    data_type: Option<String>,
    gtin_upc: Option<String>,
    brand_name: Option<String>,
    brand_owner: Option<String>,
    additional_descriptions: Option<String>,
    branded_food_category: Option<String>,
    food_category: Option<Category>,
    wweia_food_category: Option<Category>,
    modified_date: Option<String>,
    publication_date: Option<String>,
    ingredients: Option<String>,
    household_serving_full_text: Option<String>,
    serving_size: Option<f64>,
    serving_size_unit: Option<String>,
    preparation_state_code: Option<String>,
    #[serde(borrow)]
    food_nutrients: Option<Vec<&'a RawValue>>,
    food_portions: Option<Vec<Portion>>,
    label_nutrients: Option<BTreeMap<String, LabelAmount>>,
    market_country: Option<String>,
    scientific_name: Option<String>,
    data_source: Option<String>,
}

#[derive(Deserialize)]
#[serde(untagged)]
enum Category {
    Text(String),
    Record {
        #[serde(alias = "wweiaFoodCategoryDescription")]
        description: Option<String>,
    },
}

impl Category {
    fn as_text(&self) -> Option<&str> {
        nonblank(match self {
            Self::Text(value) => Some(value),
            Self::Record { description } => description.as_deref(),
        })
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Portion {
    id: Option<NonZeroU64>,
    amount: Option<f64>,
    gram_weight: Option<f64>,
    measure_unit: Option<MeasureUnit>,
    modifier: Option<String>,
    portion_description: Option<String>,
}

#[derive(Deserialize)]
struct MeasureUnit {
    name: Option<String>,
    abbreviation: Option<String>,
}

#[derive(Deserialize)]
struct LabelAmount {
    value: Option<f64>,
}

impl SourceFood<'_> {
    pub(crate) fn gtin(&self) -> Option<Gtin> {
        self.gtin_upc
            .as_deref()
            .and_then(|value| Gtin::parse(value).ok())
    }

    pub(crate) fn normalize(self, context: &ResponseContext) -> Result<Food, SdkError> {
        let identity = FoodIdentity::new(ID, self.fdc_id.to_string(), self.gtin())
            .map_err(|_| parse_error())?;
        let mut provenance = Provenance::new(context.retrieved_at);
        provenance.source_url = Some(format!(
            "https://fdc.nal.usda.gov/food-details/{}/nutrients",
            self.fdc_id
        ));
        provenance.license = Some("CC0-1.0".into());
        provenance.updated_at = self
            .modified_date
            .as_deref()
            .and_then(|value| value.parse().ok());

        let serving = self.label_serving();
        let nutrition = self.nutrition(serving.as_ref());
        let extensions = context
            .include_extensions
            .then(|| self.extensions())
            .flatten();
        let food_type = match self.data_type.as_deref() {
            Some("Branded") => FoodType::Branded,
            Some("Foundation") if nonblank(self.brand_name.as_deref()).is_none() => {
                FoodType::Generic
            }
            _ => FoodType::Unknown,
        };
        let category = nonblank(self.branded_food_category.as_deref())
            .or_else(|| self.food_category.as_ref().and_then(Category::as_text))
            .or_else(|| {
                self.wweia_food_category
                    .as_ref()
                    .and_then(Category::as_text)
            });
        let mut servings: Vec<_> = serving.into_iter().collect();
        servings.extend(
            self.food_portions
                .as_deref()
                .unwrap_or_default()
                .iter()
                .enumerate()
                .filter_map(|(index, portion)| portion.normalize(index)),
        );
        let mut seen = std::collections::HashSet::new();
        servings.retain(|serving| seen.insert(serving.id().to_owned()));

        let details = FoodDetails {
            brands: nonblank(self.brand_name.as_deref()).map(|value| vec![value.to_owned()]),
            categories: category.map(|value| vec![value.to_owned()]),
            description: nonblank(self.additional_descriptions.as_deref()).map(str::to_owned),
            manufacturer: nonblank(self.brand_owner.as_deref()).map(str::to_owned),
            food_type: Some(food_type),
            ingredients: nonblank(self.ingredients.as_deref()).map(|value| Ingredients {
                text: Some(value.to_owned()),
                items: None,
            }),
            nutrition,
            servings: (!servings.is_empty()).then_some(servings),
            raw_data: context.raw.clone(),
            extensions,
            ..FoodDetails::default()
        };
        Food::new(identity, self.description, provenance, details).map_err(|_| parse_error())
    }

    fn label_serving(&self) -> Option<Serving> {
        let amount = self.serving_size?;
        let unit = unit(self.serving_size_unit.as_deref()?)?;
        let details = ServingDetails {
            weight_g: unit.convert(amount, &Unit::GRAM).ok(),
            volume_ml: unit.convert(amount, &Unit::MILLILITER).ok(),
            description: nonblank(self.household_serving_full_text.as_deref()).map(str::to_owned),
        };
        Serving::new("label", amount, unit, details).ok()
    }

    fn nutrition(&self, serving: Option<&Serving>) -> Option<Nutrition> {
        let dataset = self.data_type.as_deref().unwrap_or("Unknown");
        let preparation = match self.preparation_state_code.as_deref() {
            Some("UNPREPARED") => PreparationState::AsSold,
            Some("PREPARED") => PreparationState::Prepared,
            Some(unknown) => PreparationState::Other(unknown.into()),
            None => PreparationState::Unknown,
        };
        let mut primary = BTreeMap::new();
        let mut alternates = Vec::new();
        for row in self.food_nutrients.as_deref().unwrap_or_default() {
            if let Some((id, amount)) = decode::<SourceAmount>(row.get().as_bytes())
                .ok()
                .and_then(|row| row.normalize(dataset))
            {
                use std::collections::btree_map::Entry;
                match primary.entry(id) {
                    Entry::Vacant(entry) => {
                        entry.insert(amount);
                    }
                    Entry::Occupied(entry) => alternates.push((entry.key().clone(), amount)),
                }
            }
        }
        let (basis, reference_amount, reference_unit) = match dataset {
            "Foundation" | "SR Legacy" | "Survey (FNDDS)" => (
                NutritionBasis::StandardAmount,
                Some(100.0),
                Some(Unit::GRAM),
            ),
            "Branded" => {
                let unit = self.serving_size_unit.as_deref().and_then(unit);
                // USDA standardizes Branded amounts to 100 units using the source's mass or volume measure.
                let reference = unit.and_then(|unit| {
                    if unit.can_convert_to(&Unit::GRAM) {
                        Some(Unit::GRAM)
                    } else if unit.can_convert_to(&Unit::MILLILITER) {
                        Some(Unit::MILLILITER)
                    } else {
                        None
                    }
                });
                (NutritionBasis::StandardAmount, Some(100.0), reference)
            }
            _ => (NutritionBasis::Unknown, None, None),
        };
        let mut sets = Vec::new();
        let source = NutritionSource::new("USDA FoodData Central").with_reference(dataset);
        if !primary.is_empty() {
            sets.push(
                NutritionSet::new(reference_amount, reference_unit.clone(), basis, primary)
                    .ok()?
                    .with_source(source.clone())
                    .with_preparation(preparation.clone())
                    .with_provider_recommendation(true),
            );
            for alternate in alternates {
                sets.push(
                    NutritionSet::new(reference_amount, reference_unit.clone(), basis, [alternate])
                        .ok()?
                        .with_source(source.clone())
                        .with_preparation(preparation.clone()),
                );
            }
        }
        if dataset == "Branded"
            && let Some(labels) = &self.label_nutrients
        {
            let values: BTreeMap<_, _> = labels
                .iter()
                .filter_map(|(name, label)| {
                    let (id, unit) = label_nutrient(name)?;
                    let amount = NutrientAmount::new(label.value?, unit)
                        .ok()?
                        .with_kind(NutrientValueKind::Reported);
                    Some((id, amount))
                })
                .collect();
            if !values.is_empty() {
                let amount = self
                    .serving_size
                    .filter(|size| size.is_finite() && *size > 0.0);
                let reference = self.serving_size_unit.as_deref().and_then(unit);
                let mut set = NutritionSet::new(amount, reference, NutritionBasis::Serving, values)
                    .ok()?
                    .with_source(NutritionSource::new("USDA FoodData Central labelNutrients"))
                    .with_preparation(preparation);
                if let Some(serving) = serving {
                    set = set.with_serving_id(serving.id()).ok()?;
                }
                sets.push(set);
            }
        }
        (!sets.is_empty()).then(|| Nutrition::new(sets))
    }

    fn extensions(&self) -> Option<Extensions> {
        let fields: BTreeMap<_, _> = [
            ("data_type", self.data_type.as_deref()),
            ("brand_owner", self.brand_owner.as_deref()),
            ("market_country", self.market_country.as_deref()),
            ("scientific_name", self.scientific_name.as_deref()),
            ("data_source", self.data_source.as_deref()),
            ("modified_date", self.modified_date.as_deref()),
            ("publication_date", self.publication_date.as_deref()),
        ]
        .into_iter()
        .filter_map(|(key, source)| {
            nonblank(source).map(|text| (key.into(), Value::String(text.into())))
        })
        .collect();
        (!fields.is_empty()).then(|| Extensions(BTreeMap::from([(ID.into(), fields)])))
    }
}

impl Portion {
    fn normalize(&self, index: usize) -> Option<Serving> {
        let id = self
            .id
            .map_or_else(|| format!("portion-{index}"), |id| format!("portion-{id}"));
        let weight_g = self
            .gram_weight
            .filter(|amount| amount.is_finite() && *amount > 0.0);
        let measure = self
            .measure_unit
            .as_ref()
            .and_then(|source| {
                nonblank(source.abbreviation.as_deref())
                    .or_else(|| nonblank(source.name.as_deref()))
            })
            .filter(|value| !value.eq_ignore_ascii_case("undetermined"));
        let quantity = self
            .amount
            .filter(|amount| amount.is_finite() && *amount > 0.0)
            .zip(measure.and_then(unit))
            .or_else(|| weight_g.map(|weight| (weight, Unit::GRAM)))?;
        let details = ServingDetails {
            description: nonblank(self.portion_description.as_deref())
                .or_else(|| nonblank(self.modifier.as_deref()))
                .map(str::to_owned),
            weight_g,
            volume_ml: quantity.1.convert(quantity.0, &Unit::MILLILITER).ok(),
        };
        Serving::new(id, quantity.0, quantity.1, details).ok()
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct SourceAmount {
    nutrient: Option<Nutrient>,
    nutrient_id: Option<NonZeroU64>,
    nutrient_number: Option<SourceNumber>,
    number: Option<SourceNumber>,
    nutrient_name: Option<String>,
    name: Option<String>,
    unit_name: Option<String>,
    amount: Option<f64>,
    value: Option<f64>,
    loq: Option<f64>,
    derivation_code: Option<String>,
    derivation_description: Option<String>,
    food_nutrient_derivation: Option<Derivation>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Nutrient {
    id: Option<NonZeroU64>,
    number: Option<SourceNumber>,
    name: Option<String>,
    unit_name: Option<String>,
}

#[derive(Deserialize)]
#[serde(untagged)]
enum SourceNumber {
    Text(String),
    Integer(u64),
}

impl SourceNumber {
    fn as_text(&self) -> Cow<'_, str> {
        match self {
            Self::Text(value) => Cow::Borrowed(value),
            Self::Integer(value) => Cow::Owned(value.to_string()),
        }
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Derivation {
    code: Option<String>,
    description: Option<String>,
    food_nutrient_source: Option<DerivationSource>,
}

#[derive(Deserialize)]
struct DerivationSource {
    id: Option<u64>,
    description: Option<String>,
}

impl SourceAmount {
    fn normalize(self, dataset: &str) -> Option<(NutrientId, NutrientAmount)> {
        let nutrient = self.nutrient.as_ref();
        let source_id = nutrient
            .and_then(|value| value.id)
            .or(self.nutrient_id)
            .map(NonZeroU64::get);
        let number = nutrient
            .and_then(|value| value.number.as_ref())
            .or(self.nutrient_number.as_ref())
            .or(self.number.as_ref())
            .map(SourceNumber::as_text);
        let name = nutrient
            .and_then(|value| value.name.as_deref())
            .or(self.nutrient_name.as_deref())
            .or(self.name.as_deref());
        let source_unit = nutrient
            .and_then(|value| value.unit_name.as_deref())
            .or(self.unit_name.as_deref())
            .and_then(unit)?;
        let original_amount = self.amount.or(self.value)?;
        // Foundation serializes a below-quantification measurement as a zero plus its positive limit.
        let limit = self.loq.filter(|value| {
            value.is_finite() && *value > 0.0 && original_amount == 0.0 && dataset == "Foundation"
        });
        let mut amount = NutrientAmount::new(limit.unwrap_or(original_amount), source_unit).ok()?;
        if limit.is_some() {
            amount = amount.with_qualifier(NutrientQualifier::LessThan);
        }

        let numeric = source_id.or_else(|| number.as_deref().and_then(legacy_id));
        let standard = numeric.and_then(|id| standard_nutrient(id, dataset));
        let derivation = self.food_nutrient_derivation.as_ref();
        let code = derivation
            .and_then(|entry| entry.code.as_deref())
            .or(self.derivation_code.as_deref());
        let description = derivation
            .and_then(|entry| entry.description.as_deref())
            .or(self.derivation_description.as_deref());
        let derived_source = derivation.and_then(|entry| entry.food_nutrient_source.as_ref());
        let source_name = derived_source
            .and_then(|source| source.description.as_deref())
            .unwrap_or("USDA FoodData Central");
        let mut reference = Vec::new();
        let source_key = if let Some(id) = source_id {
            Some(id.to_string())
        } else {
            number
                .as_deref()
                .and_then(|number| nonblank(Some(number)))
                .map(|number| format!("number:{number}"))
        };
        if let Some(key) = &source_key {
            reference.push(format!("FDC nutrient {key}"));
        }
        if let Some(name) = nonblank(name) {
            reference.push(name.to_owned());
        }
        if let Some(code) = nonblank(code) {
            reference.push(code.to_owned());
        }
        if let Some(description) = nonblank(description) {
            reference.push(description.to_owned());
        }
        let mut source = NutritionSource::new(source_name).with_reference(reference.join(" · "));
        if let Some(index) = derived_source.and_then(|source| source.id) {
            source = source.with_index(index);
        }
        amount = amount
            .with_source(source)
            .with_kind(derivation_kind(code, numeric));

        if let Some(standard) = standard
            && let Ok(converted) = amount.converted_to(standard.canonical_unit())
        {
            return Some((standard.id(), converted));
        }
        let id = NutrientId::provider_specific(ID, &source_key?).ok()?;
        Some((id, amount))
    }
}

fn standard_nutrient(id: u64, dataset: &str) -> Option<StandardNutrient> {
    use StandardNutrient::*;
    Some(match id {
        1003 => Protein,
        1004 => Fat,
        1005 if matches!(dataset, "Foundation" | "SR Legacy" | "Survey (FNDDS)") => {
            CarbohydrateByDifference
        }
        1008 if matches!(dataset, "Branded" | "SR Legacy" | "Survey (FNDDS)") => EnergyKcal,
        1018 => Alcohol,
        1062 if matches!(dataset, "Branded" | "SR Legacy" | "Survey (FNDDS)") => EnergyKj,
        1063 | 2000 => Sugars,
        1079 => Fiber,
        1087 => Calcium,
        1089 => Iron,
        1090 => Magnesium,
        1091 => Phosphorus,
        1092 => Potassium,
        1093 => Sodium,
        1162 => VitaminC,
        1178 => VitaminB12,
        1253 => Cholesterol,
        1258 => SaturatedFat,
        2047 => EnergyAtwaterGeneral,
        2048 => EnergyAtwaterSpecific,
        _ => return None,
    })
}

fn legacy_id(number: &str) -> Option<u64> {
    Some(match number {
        "203" => 1003,
        "204" => 1004,
        "205" => 1005,
        "208" => 1008,
        "221" => 1018,
        "268" => 1062,
        "269" => 2000,
        "269.3" => 1063,
        "291" => 1079,
        "301" => 1087,
        "303" => 1089,
        "304" => 1090,
        "305" => 1091,
        "306" => 1092,
        "307" => 1093,
        "401" => 1162,
        "418" => 1178,
        "601" => 1253,
        "606" => 1258,
        "957" => 2047,
        "958" => 2048,
        _ => return None,
    })
}

fn label_nutrient(key: &str) -> Option<(NutrientId, Unit)> {
    use StandardNutrient::*;
    let standard = match key {
        "calories" => EnergyKcal,
        "fat" => Fat,
        "saturatedFat" => SaturatedFat,
        "cholesterol" => Cholesterol,
        "carbohydrates" | "transFat" | "addedSugar" => {
            let source = match key {
                "transFat" => "label:trans_fat",
                "addedSugar" => "label:added_sugar",
                _ => "label:carbohydrates",
            };
            return Some((NutrientId::provider_specific(ID, source).ok()?, Unit::GRAM));
        }
        "fiber" => Fiber,
        "sugars" => Sugars,
        "protein" => Protein,
        "sodium" => Sodium,
        "calcium" => Calcium,
        "iron" => Iron,
        "potassium" => Potassium,
        _ => return None,
    };
    Some((standard.id(), standard.canonical_unit()))
}

fn derivation_kind(code: Option<&str>, nutrient_id: Option<u64>) -> NutrientValueKind {
    use NutrientValueKind::*;
    match code {
        Some("A" | "AI" | "MA" | "ML") => Reported,
        Some("AS" | "DA" | "LC" | "LCCS" | "LCCD" | "NC" | "NP") => SourceComputed,
        Some("AR" | "DI" | "FLA" | "FLC" | "FLM" | "O" | "PAE" | "PIE" | "PIK" | "Z") => Estimated,
        _ if matches!(nutrient_id, Some(2047 | 2048)) => SourceComputed,
        _ => Unknown,
    }
}

fn nonblank(value: Option<&str>) -> Option<&str> {
    value.filter(|value| !value.trim().is_empty())
}

fn unit(value: &str) -> Option<Unit> {
    let value = value.trim();
    Some(match value.to_ascii_lowercase().as_str() {
        "kg" => Unit::KILOGRAM,
        "g" | "gram" | "grams" | "grm" => Unit::GRAM,
        "mg" => Unit::MILLIGRAM,
        "ug" | "mcg" | "µg" | "μg" => Unit::MICROGRAM,
        "l" | "ltr" => Unit::LITER,
        "ml" | "mlt" => Unit::MILLILITER,
        "kcal" => Unit::KILOCALORIE,
        "kj" => Unit::KILOJOULE,
        "iu" => Unit::INTERNATIONAL_UNIT,
        _ => Unit::new(value).ok()?,
    })
}

fn parse_error() -> SdkError {
    SdkError::new(ErrorCode::Parse)
}
