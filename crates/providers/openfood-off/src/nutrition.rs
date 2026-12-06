use openfood_types::{
    NutrientAmount, NutrientId, NutrientQualifier, NutrientValueKind, Nutrition, NutritionBasis,
    NutritionSet, NutritionSource, PreparationState, SdkError, Serving, ServingDetails,
    StandardNutrient, Unit,
};
use serde_json::Value;

use crate::{ID, model::text, parse};

type Nutrients = Vec<(NutrientId, NutrientAmount)>;
type Details = (Option<Nutrition>, Option<Vec<Serving>>);

pub(crate) fn normalize(product: &Value) -> Result<Details, SdkError> {
    let mut servings = Vec::new();
    if let (Some(amount), Some(unit)) = (
        number(&product["serving_quantity"]),
        unit(&product["serving_quantity_unit"]),
    ) && amount > 0.0
    {
        servings.push(serving(
            "serving".to_owned(),
            amount,
            unit,
            text(&product["serving_size"]),
        )?);
    }
    let mut sets = Vec::new();
    let nutrition = &product["nutrition"];
    let inputs = nutrition["input_sets"]
        .as_array()
        .map_or(&[][..], Vec::as_slice);
    if nutrition["aggregated_set"].is_object() {
        rich_set(
            &nutrition["aggregated_set"],
            inputs,
            None,
            &mut servings,
            &mut sets,
        )?;
    }
    for (index, input) in inputs.iter().enumerate() {
        rich_set(input, &[], Some(index), &mut servings, &mut sets)?;
    }
    if sets.is_empty() {
        legacy(product, &servings, &mut sets)?;
    }
    Ok((
        (!sets.is_empty()).then(|| Nutrition::new(sets)),
        (!servings.is_empty()).then_some(servings),
    ))
}

#[derive(Clone)]
struct Reference {
    amount: Option<f64>,
    unit: Option<Unit>,
    basis: NutritionBasis,
    preparation: PreparationState,
    source: Option<NutritionSource>,
    serving_id: Option<String>,
}

impl Reference {
    fn set(&self, nutrients: Nutrients, recommended: bool) -> Result<NutritionSet, SdkError> {
        let mut set = NutritionSet::new(self.amount, self.unit.clone(), self.basis, nutrients)
            .map_err(|_| parse())?
            .with_preparation(self.preparation.clone())
            .with_provider_recommendation(recommended);
        if let Some(source) = &self.source {
            set = set.with_source(source.clone());
        }
        if let Some(serving_id) = &self.serving_id {
            set = set.with_serving_id(serving_id).map_err(|_| parse())?;
        }
        Ok(set)
    }
}

fn rich_set(
    value: &Value,
    inputs: &[Value],
    index: Option<usize>,
    servings: &mut Vec<Serving>,
    output: &mut Vec<NutritionSet>,
) -> Result<(), SdkError> {
    let per = text(&value["per"]);
    let state = preparation(text(&value["preparation"]));
    let (mut amount, mut reference_unit, basis) = reference_basis(per);
    let explicit_quantity = number(&value["per_quantity"]);
    if let Some(explicit) = explicit_quantity {
        amount = (explicit >= 0.0).then_some(explicit);
    }
    if let Some(explicit) = unit(&value["per_unit"]) {
        if explicit_quantity.is_none() {
            amount = amount
                .zip(reference_unit.as_ref())
                .and_then(|(amount, unit)| unit.convert(amount, &explicit).ok());
        }
        reference_unit = Some(explicit);
    }
    // A serving declared in a prepared input set does not automatically use the as-sold serving.
    if basis == NutritionBasis::Serving
        && state == PreparationState::AsSold
        && let Some(default) = servings.first().filter(|serving| serving.id() == "serving")
        && amount.is_none()
        && reference_unit.is_none()
    {
        amount = Some(default.amount());
        reference_unit = Some(default.unit().clone());
    }
    let mut serving_id = None;
    if basis == NutritionBasis::Serving
        && let (Some(amount), Some(unit)) = (amount, &reference_unit)
        && amount > 0.0
    {
        let matching = (state == PreparationState::AsSold)
            .then(|| {
                servings.first().filter(|serving| {
                    serving.id() == "serving"
                        && serving.amount() == amount
                        && serving.unit() == unit
                })
            })
            .flatten();
        let id = if let Some(matching) = matching {
            matching.id().to_owned()
        } else {
            let id = index.map_or_else(
                || "aggregate-serving".to_owned(),
                |index| format!("nutrition-serving-{index}"),
            );
            servings.push(serving(id.clone(), amount, unit.clone(), None)?);
            id
        };
        serving_id = Some(id);
    }
    let source = text(&value["source"]);
    let reference = Reference {
        amount,
        unit: reference_unit,
        basis,
        preparation: state,
        source: source_info(source, index.map(|index| index as u64), per),
        serving_id,
    };
    let Some(values) = value["nutrients"].as_object() else {
        return Ok(());
    };
    let mut nutrients = Vec::new();
    let mut alternatives = Vec::new();
    for (code, entry) in values {
        let modifier = text(&entry["modifier"]);
        if modifier == Some("-") {
            continue;
        }
        let Some(unit) = unit(&entry["unit"]) else {
            continue;
        };
        let Ok(id) = nutrient_id(code, &unit) else {
            continue;
        };
        let reported = number(&entry["value"]);
        let computed = number(&entry["value_computed"]);
        let source_index = entry["source_index"]
            .as_u64()
            .or_else(|| text(&entry["source_index"])?.parse().ok());
        let nutrient_source = text(&entry["source"]).or(source);
        let source_per = text(&entry["source_per"]);
        let changed_basis = source_per.is_some() && per.is_some() && source_per != per;
        let promoted_computed = source_index
            .and_then(|index| usize::try_from(index).ok())
            .and_then(|index| inputs.get(index))
            .and_then(|input| input["nutrients"].get(code))
            .is_some_and(|original| {
                original["value"].is_null() && number(&original["value_computed"]).is_some()
            });
        let amount = |value, kind| {
            let mut amount = NutrientAmount::new(value, unit.clone())
                .map_err(|_| parse())?
                .with_kind(kind);
            if let Some(source) = source_info(nutrient_source, source_index, source_per) {
                amount = amount.with_source(source);
            }
            if let Some(qualifier) = qualifier(modifier) {
                amount = amount.with_qualifier(qualifier);
            }
            Ok::<_, SdkError>(amount)
        };
        if let Some(value) = reported.or(computed) {
            let kind = if nutrient_source == Some("estimate") {
                NutrientValueKind::Estimated
            } else if reported.is_none() || promoted_computed || changed_basis {
                NutrientValueKind::SourceComputed
            } else {
                NutrientValueKind::Reported
            };
            let mapped = amount(value, kind)?;
            if let Some((final_id, converted)) = convert_or_demote(id.clone(), code, mapped) {
                if let Some(value) = computed.filter(|_| reported.is_some())
                    && let Some((alt_id, alt_converted)) = convert_or_demote(
                        id,
                        code,
                        amount(value, NutrientValueKind::SourceComputed)?,
                    )
                {
                    alternatives.push((alt_id, alt_converted));
                }
                nutrients.push((final_id, converted));
            }
        }
    }
    if !nutrients.is_empty() {
        output.push(reference.set(nutrients, index.is_none())?);
    }
    if !alternatives.is_empty() {
        output.push(reference.set(alternatives, false)?);
    }
    Ok(())
}

fn reference_basis(per: Option<&str>) -> (Option<f64>, Option<Unit>, NutritionBasis) {
    match per {
        Some("100g") => (
            Some(100.0),
            Some(Unit::GRAM),
            NutritionBasis::StandardAmount,
        ),
        Some("100ml") => (
            Some(100.0),
            Some(Unit::MILLILITER),
            NutritionBasis::StandardAmount,
        ),
        Some("1kg") => (
            Some(1.0),
            Some(Unit::KILOGRAM),
            NutritionBasis::StandardAmount,
        ),
        Some("1l") => (Some(1.0), Some(Unit::LITER), NutritionBasis::StandardAmount),
        Some("serving") => (None, None, NutritionBasis::Serving),
        Some(_) => (None, None, NutritionBasis::Custom),
        None => (None, None, NutritionBasis::Unknown),
    }
}

fn preparation(state: Option<&str>) -> PreparationState {
    match state {
        Some("as_sold") => PreparationState::AsSold,
        Some("prepared" | "_prepared") => PreparationState::Prepared,
        Some(state) => PreparationState::Other(state.to_owned()),
        None => PreparationState::Unknown,
    }
}

fn serving(
    id: String,
    amount: f64,
    unit: Unit,
    description: Option<&str>,
) -> Result<Serving, SdkError> {
    let weight_g = unit.convert(amount, &Unit::GRAM).ok();
    let volume_ml = unit.convert(amount, &Unit::MILLILITER).ok();
    Serving::new(
        id,
        amount,
        unit,
        ServingDetails {
            weight_g,
            volume_ml,
            description: description.map(str::to_owned),
        },
    )
    .map_err(|_| parse())
}

fn source_info(
    name: Option<&str>,
    index: Option<u64>,
    per: Option<&str>,
) -> Option<NutritionSource> {
    if name.is_none() && index.is_none() && per.is_none() {
        return None;
    }
    let mut source = name.map(NutritionSource::new).unwrap_or_default();
    if let Some(index) = index {
        source = source.with_index(index);
    }
    if let Some(per) = per {
        source = source.with_reference(per);
    }
    Some(source)
}

fn qualifier(modifier: Option<&str>) -> Option<NutrientQualifier> {
    Some(match modifier? {
        "<" => NutrientQualifier::LessThan,
        "<=" | "≤" => NutrientQualifier::LessThanOrEqual,
        ">" => NutrientQualifier::GreaterThan,
        ">=" | "≥" => NutrientQualifier::GreaterThanOrEqual,
        "~" | "≈" => NutrientQualifier::Approximate,
        "=" => return None,
        other => NutrientQualifier::Other(other.to_owned()),
    })
}

fn nutrient_id(code: &str, unit: &Unit) -> Result<NutrientId, SdkError> {
    use StandardNutrient as Standard;
    let standard = match code {
        "energy-kcal" => Some(Standard::EnergyKcal),
        "energy-kj" => Some(Standard::EnergyKj),
        "proteins" => Some(Standard::Protein),
        "fat" => Some(Standard::Fat),
        "saturated-fat" => Some(Standard::SaturatedFat),
        "cholesterol" => Some(Standard::Cholesterol),
        "carbohydrates" => Some(Standard::Carbohydrates),
        "sugars" => Some(Standard::Sugars),
        "fiber" => Some(Standard::Fiber),
        "salt" => Some(Standard::Salt),
        "sodium" => Some(Standard::Sodium),
        "alcohol" => Some(Standard::Alcohol),
        "calcium" => Some(Standard::Calcium),
        "iron" => Some(Standard::Iron),
        "magnesium" => Some(Standard::Magnesium),
        "phosphorus" => Some(Standard::Phosphorus),
        "potassium" => Some(Standard::Potassium),
        "vitamin-b12" => Some(Standard::VitaminB12),
        "vitamin-c" => Some(Standard::VitaminC),
        _ => None,
    };
    if let Some(standard) =
        standard.filter(|standard| unit.can_convert_to(&standard.canonical_unit()))
    {
        return Ok(standard.id());
    }
    NutrientId::provider_specific(ID, code).map_err(|_| parse())
}

fn convert_or_demote(
    id: NutrientId,
    code: &str,
    amount: NutrientAmount,
) -> Option<(NutrientId, NutrientAmount)> {
    if let Some(standard) = id.standard() {
        let canonical = standard.canonical_unit();
        if let Ok(converted) = amount.converted_to(canonical) {
            return Some((id, converted));
        }
        let fallback_id = NutrientId::provider_specific(ID, code).ok()?;
        return Some((fallback_id, amount));
    }
    Some((id, amount))
}

pub(crate) fn number(value: &Value) -> Option<f64> {
    value
        .as_f64()
        .or_else(|| text(value)?.parse().ok())
        .filter(|value| value.is_finite() && *value >= 0.0)
}

fn unit(value: &Value) -> Option<Unit> {
    let trimmed = text(value)?.trim();
    if trimmed.is_empty() {
        return None;
    }
    match trimmed.to_ascii_lowercase().as_str() {
        "kg" => Some(Unit::KILOGRAM),
        "g" | "gram" | "grams" => Some(Unit::GRAM),
        "mg" => Some(Unit::MILLIGRAM),
        "ug" | "µg" | "\u{03bc}g" | "mcg" => Some(Unit::MICROGRAM),
        "l" => Some(Unit::LITER),
        "ml" => Some(Unit::MILLILITER),
        "kcal" => Some(Unit::KILOCALORIE),
        "kj" => Some(Unit::KILOJOULE),
        "iu" => Some(Unit::INTERNATIONAL_UNIT),
        _ => Unit::new(trimmed).ok(),
    }
}

fn legacy(
    product: &Value,
    servings: &[Serving],
    output: &mut Vec<NutritionSet>,
) -> Result<(), SdkError> {
    let Some(fields) = product["nutriments"].as_object() else {
        return Ok(());
    };
    for (per_key, suffix, preparation) in [
        ("nutrition_data_per", "", PreparationState::AsSold),
        (
            "nutrition_data_prepared_per",
            "_prepared",
            PreparationState::Prepared,
        ),
    ] {
        let per = text(&product[per_key]);
        let (mut amount, mut reference_unit, basis) = reference_basis(per);
        let serving = servings.first().filter(|_| {
            basis == NutritionBasis::Serving && preparation == PreparationState::AsSold
        });
        if let Some(serving) = serving {
            amount = Some(serving.amount());
            reference_unit = Some(serving.unit().clone());
        }
        // The legacy 100g label is also used for liquids. Keep its reference uncertain
        // when the provider states a non-mass product unit.
        if per == Some("100g")
            && unit(&product["product_quantity_unit"])
                .is_some_and(|unit| !unit.can_convert_to(&Unit::GRAM))
        {
            reference_unit = None;
        }
        let mut values = Vec::new();
        for (key, value) in fields {
            let Some(id) = key
                .strip_suffix("_value")
                .and_then(|key| key.strip_suffix(suffix))
            else {
                continue;
            };
            if suffix.is_empty() && id.ends_with("_prepared") {
                continue;
            }
            let field = format!("{id}{suffix}");
            let modifier = text(&product["nutriments"][format!("{field}_modifier")]);
            if modifier == Some("-") {
                continue;
            }
            let (Some(value), Some(unit)) = (
                number(value),
                unit(&product["nutriments"][format!("{field}_unit")]),
            ) else {
                continue;
            };
            let Ok(mapped_id) = nutrient_id(id, &unit) else {
                continue;
            };
            let Ok(mut nutrient) = NutrientAmount::new(value, unit) else {
                continue;
            };
            nutrient = nutrient.with_kind(NutrientValueKind::Reported);
            if let Some(qualifier) = qualifier(modifier) {
                nutrient = nutrient.with_qualifier(qualifier);
            }
            if let Some((final_id, final_amount)) = convert_or_demote(mapped_id, id, nutrient) {
                values.push((final_id, final_amount));
            }
        }
        if !values.is_empty() {
            output.push(
                Reference {
                    amount,
                    unit: reference_unit,
                    basis,
                    preparation,
                    source: source_info(Some("legacy_nutriments"), None, per),
                    serving_id: serving.map(|serving| serving.id().to_owned()),
                }
                .set(values, false)?,
            );
        }
    }
    Ok(())
}
