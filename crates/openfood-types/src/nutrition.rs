use std::{
    borrow::Cow,
    collections::{BTreeMap, BTreeSet, btree_map::Entry},
    fmt,
    str::FromStr,
};

use serde::{Deserialize, Deserializer, Serialize, de};
use thiserror::Error;

use crate::unit::{Unit, UnitError, scale};

/// The stable identifier for a standardized or provider-specific nutrient.
#[derive(Clone, Debug, Eq, Hash, Ord, PartialEq, PartialOrd, Serialize)]
#[serde(transparent)]
pub struct NutrientId(Cow<'static, str>);

impl NutrientId {
    /// Parse a standard identifier or a provider-specific `provider:code`.
    ///
    /// A standard identifier from a newer registry remains available by dynamic lookup.
    pub fn new(id: impl Into<String>) -> Result<Self, NutritionError> {
        let id = id.into();
        let valid = if let Some((provider, code)) = id.split_once(':') {
            valid_source_text(provider) && valid_source_text(code)
        } else {
            id.starts_with(|character: char| character.is_ascii_lowercase())
                && id
                    .bytes()
                    .all(|byte| byte.is_ascii_lowercase() || byte.is_ascii_digit() || byte == b'_')
        };
        if !valid {
            return Err(NutritionError::InvalidNutrientId);
        }
        Ok(Self(Cow::Owned(id)))
    }

    pub fn provider_specific(provider: &str, code: &str) -> Result<Self, NutritionError> {
        if provider.contains(':') {
            return Err(NutritionError::InvalidNutrientId);
        }
        Self::new(format!("{provider}:{code}"))
    }

    pub fn as_str(&self) -> &str {
        &self.0
    }

    pub fn standard(&self) -> Option<StandardNutrient> {
        StandardNutrient::from_id(self.as_str())
    }

    pub fn provider_code(&self) -> Option<(&str, &str)> {
        self.as_str().split_once(':')
    }
}

impl From<StandardNutrient> for NutrientId {
    fn from(nutrient: StandardNutrient) -> Self {
        nutrient.id()
    }
}

impl AsRef<str> for NutrientId {
    fn as_ref(&self) -> &str {
        self.as_str()
    }
}

impl fmt::Display for NutrientId {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

impl FromStr for NutrientId {
    type Err = NutritionError;

    fn from_str(id: &str) -> Result<Self, Self::Err> {
        Self::new(id)
    }
}

impl<'de> Deserialize<'de> for NutrientId {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        Self::new(String::deserialize(deserializer)?).map_err(de::Error::custom)
    }
}

// Each registry entry defines its ID, canonical unit, and typed getter in one place.
macro_rules! standard_nutrients {
    ($($variant:ident, $getter:ident, $id:literal, $unit:ident;)+) => {
        /// The shared nutrient registry. Provider mappings supply equivalence evidence.
        #[derive(Clone, Copy, Debug, Eq, Hash, Ord, PartialEq, PartialOrd)]
        #[non_exhaustive]
        pub enum StandardNutrient {
            $($variant,)+
        }

        impl StandardNutrient {
            pub const ALL: &'static [Self] = &[$(Self::$variant,)+];

            pub const fn id(self) -> NutrientId {
                NutrientId(Cow::Borrowed(self.as_str()))
            }

            pub const fn as_str(self) -> &'static str {
                match self {
                    $(Self::$variant => $id,)+
                }
            }

            pub fn from_id(id: &str) -> Option<Self> {
                match id {
                    $($id => Some(Self::$variant),)+
                    _ => None,
                }
            }

            pub const fn canonical_unit(self) -> Unit {
                match self {
                    $(Self::$variant => Unit::$unit,)+
                }
            }
        }

        impl NutritionSet {
            $(
                pub fn $getter(&self) -> Option<&NutrientAmount> {
                    self.get_standard(StandardNutrient::$variant)
                }
            )+
        }
    };
}

standard_nutrients! {
    EnergyKcal, energy_kcal, "energy_kcal", KILOCALORIE;
    EnergyKj, energy_kj, "energy_kj", KILOJOULE;
    EnergyAtwaterGeneral, energy_atwater_general, "energy_atwater_general", KILOCALORIE;
    EnergyAtwaterSpecific, energy_atwater_specific, "energy_atwater_specific", KILOCALORIE;
    Protein, protein, "protein", GRAM;
    Fat, fat, "fat", GRAM;
    SaturatedFat, saturated_fat, "saturated_fat", GRAM;
    Cholesterol, cholesterol, "cholesterol", MILLIGRAM;
    Carbohydrates, carbohydrates, "carbohydrates", GRAM;
    CarbohydrateByDifference, carbohydrate_by_difference, "carbohydrate_by_difference", GRAM;
    Sugars, sugars, "sugars", GRAM;
    Fiber, fiber, "fiber", GRAM;
    Salt, salt, "salt", GRAM;
    Sodium, sodium, "sodium", MILLIGRAM;
    Alcohol, alcohol, "alcohol", GRAM;
    Calcium, calcium, "calcium", MILLIGRAM;
    Iron, iron, "iron", MILLIGRAM;
    Magnesium, magnesium, "magnesium", MILLIGRAM;
    Phosphorus, phosphorus, "phosphorus", MILLIGRAM;
    Potassium, potassium, "potassium", MILLIGRAM;
    VitaminB12, vitamin_b12, "vitamin_b12", MICROGRAM;
    VitaminC, vitamin_c, "vitamin_c", MILLIGRAM;
}

#[derive(Clone, Debug, Error, PartialEq, Eq)]
pub enum NutritionError {
    #[error("expected a standard nutrient identifier or a nonblank provider namespace and code")]
    InvalidNutrientId,
    #[error("a nutrient value must be finite and nonnegative")]
    InvalidNutrientValue,
    #[error("a nutrition reference amount must be finite and nonnegative")]
    InvalidReferenceAmount,
    #[error("a requested nutrition quantity must be finite and positive")]
    InvalidCalculationAmount,
    #[error("a serving ID must be nonblank and free of control characters")]
    InvalidServingId,
    #[error("duplicate nutrient in the same nutrition set: {0}")]
    DuplicateNutrient(NutrientId),
    #[error("no compatible nutrition reference with a known positive amount")]
    NoCompatibleReference,
    #[error(transparent)]
    Unit(#[from] UnitError),
}

#[derive(Clone, Copy, Debug, Default, Deserialize, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum NutritionBasis {
    StandardAmount,
    Serving,
    Custom,
    #[default]
    #[serde(other)]
    Unknown,
}

#[derive(Clone, Debug, Default, Deserialize, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum PreparationState {
    AsSold,
    Prepared,
    Other(String),
    #[default]
    Unknown,
}

/// Information supplied by a provider about a set or individual nutrient.
#[derive(Clone, Debug, Default, Deserialize, Eq, PartialEq, Serialize)]
pub struct NutritionSource {
    #[serde(skip_serializing_if = "Option::is_none")]
    name: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    index: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    reference: Option<String>,
}

impl NutritionSource {
    pub fn new(name: impl Into<String>) -> Self {
        Self {
            name: Some(name.into()),
            ..Self::default()
        }
    }

    pub fn with_index(mut self, index: u64) -> Self {
        self.index = Some(index);
        self
    }

    pub fn with_reference(mut self, reference: impl Into<String>) -> Self {
        self.reference = Some(reference.into());
        self
    }

    pub fn name(&self) -> Option<&str> {
        self.name.as_deref()
    }

    pub fn index(&self) -> Option<u64> {
        self.index
    }

    pub fn reference(&self) -> Option<&str> {
        self.reference.as_deref()
    }
}

#[derive(Clone, Debug, Deserialize, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum NutrientQualifier {
    LessThan,
    LessThanOrEqual,
    GreaterThan,
    GreaterThanOrEqual,
    Approximate,
    Other(String),
}

#[derive(Clone, Copy, Debug, Default, Deserialize, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum NutrientValueKind {
    Reported,
    SourceComputed,
    Estimated,
    SdkCalculated,
    #[default]
    #[serde(other)]
    Unknown,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct NutrientAmount {
    #[serde(deserialize_with = "deserialize_nutrient_value")]
    value: f64,
    unit: Unit,
    #[serde(default)]
    kind: NutrientValueKind,
    #[serde(skip_serializing_if = "Option::is_none")]
    original_kind: Option<NutrientValueKind>,
    #[serde(skip_serializing_if = "Option::is_none")]
    source: Option<NutritionSource>,
    #[serde(skip_serializing_if = "Option::is_none")]
    qualifier: Option<NutrientQualifier>,
}

impl NutrientAmount {
    pub fn new(value: f64, unit: Unit) -> Result<Self, NutritionError> {
        Ok(Self {
            value: validate_nutrient_value(value)?,
            unit,
            kind: NutrientValueKind::Unknown,
            original_kind: None,
            source: None,
            qualifier: None,
        })
    }

    pub fn with_kind(mut self, kind: NutrientValueKind) -> Self {
        self.kind = kind;
        self.original_kind = None;
        self
    }

    pub fn with_source(mut self, source: NutritionSource) -> Self {
        self.source = Some(source);
        self
    }

    pub fn with_qualifier(mut self, qualifier: NutrientQualifier) -> Self {
        self.qualifier = Some(qualifier);
        self
    }

    pub fn value(&self) -> f64 {
        self.value
    }

    pub fn unit(&self) -> &Unit {
        &self.unit
    }

    pub fn kind(&self) -> NutrientValueKind {
        self.kind
    }

    /// The upstream value kind before quantity scaling, when known.
    pub fn original_kind(&self) -> Option<NutrientValueKind> {
        self.original_kind
    }

    pub fn source(&self) -> Option<&NutritionSource> {
        self.source.as_ref()
    }

    pub fn qualifier(&self) -> Option<&NutrientQualifier> {
        self.qualifier.as_ref()
    }

    /// Express the same nutrient value in another compatible unit.
    pub fn converted_to(&self, unit: Unit) -> Result<Self, UnitError> {
        let value = self.unit.convert(self.value, &unit)?;
        Ok(Self {
            value,
            unit,
            ..self.clone()
        })
    }

    fn scaled(&self, ratio: f64) -> Result<Self, UnitError> {
        let mut result = self.clone();
        result.value = scale(self.value, ratio)?;
        if !matches!(
            self.kind,
            NutrientValueKind::Unknown | NutrientValueKind::SdkCalculated
        ) {
            result.original_kind = Some(self.kind);
        }
        result.kind = NutrientValueKind::SdkCalculated;
        Ok(result)
    }
}

/// Nutrients reported together for a common reference, preparation, and source.
#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct NutritionSet {
    #[serde(
        default,
        deserialize_with = "deserialize_reference_amount",
        skip_serializing_if = "Option::is_none"
    )]
    amount: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    unit: Option<Unit>,
    #[serde(default)]
    basis: NutritionBasis,
    #[serde(default)]
    preparation: PreparationState,
    #[serde(skip_serializing_if = "Option::is_none")]
    source: Option<NutritionSource>,
    #[serde(
        default,
        deserialize_with = "deserialize_serving_id",
        skip_serializing_if = "Option::is_none"
    )]
    serving_id: Option<String>,
    #[serde(default)]
    provider_recommended: bool,
    #[serde(deserialize_with = "deserialize_nutrients")]
    nutrients: BTreeMap<NutrientId, NutrientAmount>,
}

impl NutritionSet {
    pub fn new(
        amount: Option<f64>,
        unit: Option<Unit>,
        basis: NutritionBasis,
        nutrients: impl IntoIterator<Item = (NutrientId, NutrientAmount)>,
    ) -> Result<Self, NutritionError> {
        let amount = amount.map(validate_reference_amount).transpose()?;
        let mut values = BTreeMap::new();
        for (id, nutrient) in nutrients {
            insert_nutrient(&mut values, id, nutrient)?;
        }
        Ok(Self {
            amount,
            unit,
            basis,
            preparation: PreparationState::Unknown,
            source: None,
            serving_id: None,
            provider_recommended: false,
            nutrients: values,
        })
    }

    pub fn with_preparation(mut self, preparation: PreparationState) -> Self {
        self.preparation = preparation;
        self
    }

    pub fn with_source(mut self, source: NutritionSource) -> Self {
        self.source = Some(source);
        self
    }

    pub fn with_serving_id(mut self, id: impl Into<String>) -> Result<Self, NutritionError> {
        self.serving_id = Some(validate_serving_id(id.into())?);
        Ok(self)
    }

    pub fn with_provider_recommendation(mut self, recommended: bool) -> Self {
        self.provider_recommended = recommended;
        self
    }

    pub fn amount(&self) -> Option<f64> {
        self.amount
    }

    pub fn unit(&self) -> Option<&Unit> {
        self.unit.as_ref()
    }

    pub fn basis(&self) -> NutritionBasis {
        self.basis
    }

    pub fn preparation(&self) -> &PreparationState {
        &self.preparation
    }

    pub fn source(&self) -> Option<&NutritionSource> {
        self.source.as_ref()
    }

    pub fn serving_id(&self) -> Option<&str> {
        self.serving_id.as_deref()
    }

    pub fn is_provider_recommended(&self) -> bool {
        self.provider_recommended
    }

    pub fn nutrients(&self) -> &BTreeMap<NutrientId, NutrientAmount> {
        &self.nutrients
    }

    pub fn get(&self, id: impl AsRef<str>) -> Option<&NutrientAmount> {
        self.nutrients.get(id.as_ref())
    }

    pub fn get_standard(&self, nutrient: StandardNutrient) -> Option<&NutrientAmount> {
        self.get(nutrient.as_str())
    }

    /// Scale the values in this set to a new quantity while retaining source metadata.
    pub fn calculate(&self, amount: f64, unit: Unit) -> Result<Self, NutritionError> {
        validate_calculation_amount(amount)?;
        let (reference_amount, reference_unit) = self
            .reference()
            .ok_or(NutritionError::NoCompatibleReference)?;
        let amount_in_reference_unit = unit.convert(amount, reference_unit)?;
        let ratio = amount_in_reference_unit / reference_amount;
        if !ratio.is_finite() || ratio == 0.0 {
            return Err(UnitError::UnrepresentableValue.into());
        }
        let nutrients = self
            .nutrients
            .iter()
            .map(|(id, nutrient)| Ok((id.clone(), nutrient.scaled(ratio)?)))
            .collect::<Result<_, UnitError>>()?;
        Ok(Self {
            amount: Some(amount),
            unit: Some(unit),
            basis: NutritionBasis::Custom,
            preparation: self.preparation.clone(),
            source: self.source.clone(),
            serving_id: None,
            provider_recommended: false,
            nutrients,
        })
    }

    fn reference(&self) -> Option<(f64, &Unit)> {
        let amount = self.amount?;
        let unit = self.unit.as_ref()?;
        (self.basis != NutritionBasis::Unknown && amount > 0.0).then_some((amount, unit))
    }
}

/// The nutrition sets supplied for one food record, in provider order.
#[derive(Clone, Debug, Default, Deserialize, PartialEq, Serialize)]
pub struct Nutrition {
    sets: Vec<NutritionSet>,
}

impl Nutrition {
    pub fn new(sets: Vec<NutritionSet>) -> Self {
        Self { sets }
    }

    pub fn sets(&self) -> &[NutritionSet] {
        &self.sets
    }

    pub fn per_100g(&self) -> Option<&NutritionSet> {
        self.standard_amount(&Unit::GRAM)
    }

    pub fn per_100ml(&self) -> Option<&NutritionSet> {
        self.standard_amount(&Unit::MILLILITER)
    }

    pub fn per_serving(&self) -> Option<&NutritionSet> {
        self.preferred(|set| set.basis == NutritionBasis::Serving)
    }

    pub fn serving(&self, id: &str) -> Option<&NutritionSet> {
        self.preferred(|set| set.basis == NutritionBasis::Serving && set.serving_id() == Some(id))
    }

    /// Scale a compatible provider-recommended set, or the first compatible set
    /// in provider order. Choose a specific set to use an alternative source.
    pub fn calculate(&self, amount: f64, unit: Unit) -> Result<NutritionSet, NutritionError> {
        validate_calculation_amount(amount)?;
        self.preferred(|set| {
            set.reference()
                .is_some_and(|(_, reference_unit)| reference_unit.can_convert_to(&unit))
        })
        .ok_or(NutritionError::NoCompatibleReference)?
        .calculate(amount, unit)
    }

    /// Remove unselected nutrient values while retaining all reference and source data.
    pub fn retain_nutrients(&mut self, ids: &BTreeSet<NutrientId>) {
        for set in &mut self.sets {
            set.nutrients.retain(|id, _| ids.contains(id));
        }
    }

    fn standard_amount(&self, unit: &Unit) -> Option<&NutritionSet> {
        self.preferred(|set| {
            set.basis == NutritionBasis::StandardAmount
                && set.amount == Some(100.0)
                && set.unit.as_ref() == Some(unit)
        })
    }

    fn preferred(&self, matches: impl Fn(&NutritionSet) -> bool) -> Option<&NutritionSet> {
        let mut candidates = self.sets.iter().filter(|set| matches(set));
        let first = candidates.next()?;
        if first.provider_recommended {
            return Some(first);
        }
        candidates
            .find(|set| set.provider_recommended)
            .or(Some(first))
    }
}

impl std::borrow::Borrow<str> for NutrientId {
    fn borrow(&self) -> &str {
        self.as_str()
    }
}

fn valid_source_text(value: &str) -> bool {
    !value.trim().is_empty() && !value.chars().any(char::is_control)
}

fn validate_nutrient_value(value: f64) -> Result<f64, NutritionError> {
    if !value.is_finite() || value < 0.0 {
        return Err(NutritionError::InvalidNutrientValue);
    }
    Ok(if value == 0.0 { 0.0 } else { value })
}

fn validate_reference_amount(amount: f64) -> Result<f64, NutritionError> {
    if !amount.is_finite() || amount < 0.0 {
        return Err(NutritionError::InvalidReferenceAmount);
    }
    Ok(if amount == 0.0 { 0.0 } else { amount })
}

fn validate_calculation_amount(amount: f64) -> Result<(), NutritionError> {
    if !amount.is_finite() || amount <= 0.0 {
        return Err(NutritionError::InvalidCalculationAmount);
    }
    Ok(())
}

fn validate_serving_id(id: String) -> Result<String, NutritionError> {
    if !valid_source_text(&id) {
        return Err(NutritionError::InvalidServingId);
    }
    Ok(id)
}

fn deserialize_nutrient_value<'de, D: Deserializer<'de>>(deserializer: D) -> Result<f64, D::Error> {
    validate_nutrient_value(f64::deserialize(deserializer)?).map_err(de::Error::custom)
}

fn deserialize_reference_amount<'de, D: Deserializer<'de>>(
    deserializer: D,
) -> Result<Option<f64>, D::Error> {
    Option::<f64>::deserialize(deserializer)?
        .map(validate_reference_amount)
        .transpose()
        .map_err(de::Error::custom)
}

fn deserialize_serving_id<'de, D: Deserializer<'de>>(
    deserializer: D,
) -> Result<Option<String>, D::Error> {
    Option::<String>::deserialize(deserializer)?
        .map(validate_serving_id)
        .transpose()
        .map_err(de::Error::custom)
}

fn insert_nutrient(
    nutrients: &mut BTreeMap<NutrientId, NutrientAmount>,
    id: NutrientId,
    nutrient: NutrientAmount,
) -> Result<(), NutritionError> {
    match nutrients.entry(id) {
        Entry::Vacant(entry) => {
            entry.insert(nutrient);
            Ok(())
        }
        Entry::Occupied(entry) => Err(NutritionError::DuplicateNutrient(entry.key().clone())),
    }
}

fn deserialize_nutrients<'de, D: Deserializer<'de>>(
    deserializer: D,
) -> Result<BTreeMap<NutrientId, NutrientAmount>, D::Error> {
    struct Nutrients;

    impl<'de> de::Visitor<'de> for Nutrients {
        type Value = BTreeMap<NutrientId, NutrientAmount>;

        fn expecting(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
            formatter.write_str("a map with unique nutrient identifiers")
        }

        fn visit_map<M: de::MapAccess<'de>>(self, mut map: M) -> Result<Self::Value, M::Error> {
            let mut nutrients = BTreeMap::new();
            let mut missing = BTreeSet::new();
            while let Some((id, nutrient)) =
                map.next_entry::<NutrientId, Option<NutrientAmount>>()?
            {
                match nutrient {
                    Some(value) if !missing.contains(&id) => {
                        insert_nutrient(&mut nutrients, id, value).map_err(de::Error::custom)?;
                    }
                    None if !nutrients.contains_key(&id) && !missing.contains(&id) => {
                        missing.insert(id);
                    }
                    _ => return Err(de::Error::custom(NutritionError::DuplicateNutrient(id))),
                }
            }
            Ok(nutrients)
        }
    }

    deserializer.deserialize_map(Nutrients)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn set(amount: f64, unit: Unit, basis: NutritionBasis, protein: f64) -> NutritionSet {
        NutritionSet::new(
            Some(amount),
            Some(unit),
            basis,
            [(
                StandardNutrient::Protein.id(),
                NutrientAmount::new(protein, Unit::GRAM).unwrap(),
            )],
        )
        .unwrap()
    }

    #[test]
    fn typed_getters_share_the_registry_with_dynamic_lookup() {
        let set = NutritionSet::new(
            Some(100.0),
            Some(Unit::GRAM),
            NutritionBasis::StandardAmount,
            StandardNutrient::ALL
                .iter()
                .copied()
                .enumerate()
                .map(|(index, nutrient)| {
                    (
                        NutrientId::from(nutrient),
                        NutrientAmount::new(index as f64, nutrient.canonical_unit()).unwrap(),
                    )
                }),
        )
        .unwrap();

        let getters = [
            set.energy_kcal(),
            set.energy_kj(),
            set.energy_atwater_general(),
            set.energy_atwater_specific(),
            set.protein(),
            set.fat(),
            set.saturated_fat(),
            set.cholesterol(),
            set.carbohydrates(),
            set.carbohydrate_by_difference(),
            set.sugars(),
            set.fiber(),
            set.salt(),
            set.sodium(),
            set.alcohol(),
            set.calcium(),
            set.iron(),
            set.magnesium(),
            set.phosphorus(),
            set.potassium(),
            set.vitamin_b12(),
            set.vitamin_c(),
        ];
        assert_eq!(StandardNutrient::ALL.len(), getters.len());
        assert_eq!(set.nutrients().len(), getters.len());
        for (&standard, amount) in StandardNutrient::ALL.iter().zip(getters) {
            let id = standard.id();
            assert_eq!(id.standard(), Some(standard));
            assert_eq!(id.to_string(), standard.as_str());
            let dynamic = set.get(&id).unwrap();
            assert!(std::ptr::eq(dynamic, amount.unwrap()));
            assert_eq!(dynamic.unit(), &standard.canonical_unit());
        }
        assert_eq!(set.energy_kcal().unwrap().value(), 0.0);
        assert_ne!(StandardNutrient::Salt.id(), StandardNutrient::Sodium.id());
        assert_ne!(
            StandardNutrient::Carbohydrates.id(),
            StandardNutrient::CarbohydrateByDifference.id()
        );
        assert_ne!(
            StandardNutrient::EnergyAtwaterGeneral.id(),
            StandardNutrient::EnergyAtwaterSpecific.id()
        );
        assert_eq!(set.get("off:future"), None);
    }

    #[test]
    fn preserves_provider_ids_and_future_standard_ids() {
        let off = NutrientId::provider_specific("off", "compound:17").unwrap();
        let usda = NutrientId::provider_specific("usda", "compound:17").unwrap();
        assert_eq!(off.provider_code(), Some(("off", "compound:17")));
        assert_ne!(off, usda);
        assert_eq!(off.standard(), None);
        assert_eq!(off.as_ref(), "off:compound:17");
        assert_eq!(off.as_str().parse::<NutrientId>().unwrap(), off);

        let unknown = NutrientId::new("future_standard_123").unwrap();
        assert_eq!(unknown.standard(), None);
        assert_eq!(unknown.provider_code(), None);
        for invalid in [
            "",
            "_protein",
            "PROTEIN",
            "x-y",
            "off:",
            ":foo",
            "off:\nfoo",
            " :foo",
        ] {
            assert_eq!(
                NutrientId::new(invalid),
                Err(NutritionError::InvalidNutrientId)
            );
        }
        assert_eq!(
            NutrientId::provider_specific("colon:provider", "id"),
            Err(NutritionError::InvalidNutrientId)
        );
    }

    #[test]
    fn selects_a_recommended_set_without_merging_alternatives() {
        let grams = set(100.0, Unit::GRAM, NutritionBasis::StandardAmount, 1.0)
            .with_preparation(PreparationState::Prepared);
        let recommended = set(100.0, Unit::GRAM, NutritionBasis::StandardAmount, 3.0)
            .with_preparation(PreparationState::AsSold)
            .with_source(NutritionSource::new("manufacturer"))
            .with_provider_recommendation(true);
        let milliliters = set(100.0, Unit::MILLILITER, NutritionBasis::StandardAmount, 2.0);
        let serving = set(330.0, Unit::MILLILITER, NutritionBasis::Serving, 5.0)
            .with_serving_id("can")
            .unwrap();
        let bottle = set(500.0, Unit::MILLILITER, NutritionBasis::Serving, 6.0)
            .with_serving_id("bottle")
            .unwrap()
            .with_provider_recommendation(true);
        let nutrition = Nutrition::new(vec![
            grams.clone(),
            milliliters.clone(),
            serving.clone(),
            recommended.clone(),
            bottle.clone(),
        ]);

        assert_eq!(
            nutrition.sets(),
            &[
                grams,
                milliliters.clone(),
                serving.clone(),
                recommended.clone(),
                bottle.clone()
            ]
        );
        assert_eq!(nutrition.per_100g(), Some(&recommended));
        assert!(nutrition.per_100g().unwrap().is_provider_recommended());
        assert_eq!(nutrition.per_100ml(), Some(&milliliters));
        assert_eq!(nutrition.per_serving(), Some(&bottle));
        assert_eq!(nutrition.serving("can"), Some(&serving));
        assert_eq!(nutrition.serving("absent"), None);

        let derived = nutrition.calculate(0.2, Unit::KILOGRAM).unwrap();
        assert_eq!(derived.protein().unwrap().value(), 6.0);
        assert_eq!(derived.source().unwrap().name(), Some("manufacturer"));
        assert_eq!(derived.preparation(), &PreparationState::AsSold);
        assert_eq!(derived.basis(), NutritionBasis::Custom);
        assert_eq!(derived.amount(), Some(0.2));
        assert_eq!(derived.unit(), Some(&Unit::KILOGRAM));
        assert_eq!(derived.serving_id(), None);
        assert!(!derived.is_provider_recommended());

        let alternative = nutrition.sets()[0].calculate(200.0, Unit::GRAM).unwrap();
        assert_eq!(alternative.protein().unwrap().value(), 2.0);
        assert_eq!(alternative.preparation(), &PreparationState::Prepared);
        assert!(Nutrition::default().per_100g().is_none());
    }

    #[test]
    fn retains_value_origin_and_qualifiers_during_conversion_and_calculation() {
        let source = NutritionSource::new("label")
            .with_index(4)
            .with_reference("100 g");
        let vitamin_c = NutrientAmount::new(0.03, Unit::GRAM)
            .unwrap()
            .with_source(source.clone())
            .with_qualifier(NutrientQualifier::LessThan)
            .with_kind(NutrientValueKind::SourceComputed)
            .converted_to(Unit::MILLIGRAM)
            .unwrap();

        assert_eq!(vitamin_c.value(), 30.0);
        assert_eq!(vitamin_c.kind(), NutrientValueKind::SourceComputed);
        assert_eq!(vitamin_c.original_kind(), None);
        assert!(vitamin_c.converted_to(Unit::INTERNATIONAL_UNIT).is_err());
        let original = NutritionSet::new(
            Some(100.0),
            Some(Unit::GRAM),
            NutritionBasis::StandardAmount,
            [
                (StandardNutrient::VitaminC.id(), vitamin_c),
                (
                    StandardNutrient::Protein.id(),
                    NutrientAmount::new(0.0, Unit::GRAM)
                        .unwrap()
                        .with_kind(NutrientValueKind::Estimated),
                ),
                (
                    StandardNutrient::Fat.id(),
                    NutrientAmount::new(5.0, Unit::GRAM).unwrap(),
                ),
            ],
        )
        .unwrap();
        let calculated = original
            .calculate(200.0, Unit::GRAM)
            .unwrap()
            .calculate(300.0, Unit::GRAM)
            .unwrap();
        let amount = calculated.vitamin_c().unwrap();
        assert_eq!(amount.value(), 90.0);
        assert_eq!(amount.unit(), &Unit::MILLIGRAM);
        assert_eq!(amount.kind(), NutrientValueKind::SdkCalculated);
        assert_eq!(
            amount.original_kind(),
            Some(NutrientValueKind::SourceComputed)
        );
        assert_eq!(amount.qualifier(), Some(&NutrientQualifier::LessThan));
        assert_eq!(amount.source(), Some(&source));
        assert_eq!(amount.source().unwrap().index(), Some(4));
        assert_eq!(amount.source().unwrap().reference(), Some("100 g"));
        assert_eq!(calculated.protein().unwrap().value(), 0.0);
        assert_eq!(
            calculated.protein().unwrap().original_kind(),
            Some(NutrientValueKind::Estimated)
        );
        assert_eq!(calculated.fat().unwrap().original_kind(), None);
        assert_eq!(calculated.sugars(), None);
    }

    #[test]
    fn blocks_calculation_with_incomplete_or_incompatible_references() {
        for (amount, unit, basis) in [
            (Some(100.0), None, NutritionBasis::StandardAmount),
            (None, Some(Unit::GRAM), NutritionBasis::Serving),
            (Some(100.0), Some(Unit::GRAM), NutritionBasis::Unknown),
            (Some(0.0), Some(Unit::GRAM), NutritionBasis::StandardAmount),
            (
                Some(100.0),
                Some(Unit::MILLILITER),
                NutritionBasis::StandardAmount,
            ),
        ] {
            let incomplete = NutritionSet::new(amount, unit.clone(), basis, [])
                .unwrap()
                .with_provider_recommendation(true);
            assert_eq!(incomplete.amount(), amount);
            assert_eq!(incomplete.unit(), unit.as_ref());
            let fallback = set(100.0, Unit::GRAM, NutritionBasis::StandardAmount, 1.0);
            let only = Nutrition::new(vec![incomplete.clone()]);
            assert_eq!(
                only.calculate(200.0, Unit::GRAM),
                Err(NutritionError::NoCompatibleReference)
            );
            assert!(incomplete.calculate(200.0, Unit::GRAM).is_err());
            let alternatives = Nutrition::new(vec![incomplete, fallback]);
            assert_eq!(
                alternatives
                    .calculate(200.0, Unit::GRAM)
                    .unwrap()
                    .protein()
                    .unwrap()
                    .value(),
                2.0
            );
        }

        let slice = Unit::new("slice").unwrap();
        let source = set(1.0, slice.clone(), NutritionBasis::Serving, 5.0);
        assert_eq!(
            source
                .calculate(2.0, slice)
                .unwrap()
                .protein()
                .unwrap()
                .value(),
            10.0
        );
        assert!(source.calculate(2.0, Unit::new("scoop").unwrap()).is_err());
    }

    #[test]
    fn rejects_invalid_measurements_and_unrepresentable_calculations() {
        let basis = NutritionBasis::StandardAmount;
        for invalid in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, -0.1] {
            assert_eq!(
                NutrientAmount::new(invalid, Unit::GRAM),
                Err(NutritionError::InvalidNutrientValue)
            );
            assert_eq!(
                NutritionSet::new(Some(invalid), Some(Unit::GRAM), basis, []),
                Err(NutritionError::InvalidReferenceAmount)
            );
        }
        let neg_zero = NutrientAmount::new(-0.0, Unit::GRAM).unwrap();
        assert!(neg_zero.value().is_sign_positive());
        let neg_zero_ref = NutritionSet::new(Some(-0.0), Some(Unit::GRAM), basis, []).unwrap();
        assert!(neg_zero_ref.amount().unwrap().is_sign_positive());
        let standard = set(100.0, Unit::GRAM, basis, f64::MAX);
        for invalid in [0.0, -1.0, f64::NAN] {
            assert_eq!(
                standard.calculate(invalid, Unit::GRAM),
                Err(NutritionError::InvalidCalculationAmount)
            );
            assert_eq!(
                Nutrition::new(vec![standard.clone()]).calculate(invalid, Unit::GRAM),
                Err(NutritionError::InvalidCalculationAmount)
            );
        }
        assert_eq!(
            standard.calculate(200.0, Unit::GRAM),
            Err(UnitError::UnrepresentableValue.into())
        );
        assert_eq!(
            standard.calculate(f64::from_bits(1), Unit::GRAM),
            Err(UnitError::UnrepresentableValue.into())
        );
        assert_eq!(
            set(f64::from_bits(1), Unit::GRAM, basis, 1.0).calculate(1.0, Unit::GRAM),
            Err(UnitError::UnrepresentableValue.into())
        );
        assert_eq!(
            standard.with_serving_id(" "),
            Err(NutritionError::InvalidServingId)
        );
    }

    #[test]
    fn rejects_conflicting_nutrient_values_in_one_set() {
        let id = StandardNutrient::Protein.id();
        assert_eq!(
            NutritionSet::new(
                Some(100.0),
                Some(Unit::GRAM),
                NutritionBasis::StandardAmount,
                [
                    (id.clone(), NutrientAmount::new(3.0, Unit::GRAM).unwrap()),
                    (id.clone(), NutrientAmount::new(4.0, Unit::GRAM).unwrap()),
                ],
            ),
            Err(NutritionError::DuplicateNutrient(id))
        );
        let duplicate =
            r#"{"nutrients":{"protein":{"value":0,"unit":"g"},"protein":{"value":1,"unit":"g"}}}"#;
        assert!(
            serde_json::from_str::<NutritionSet>(duplicate)
                .unwrap_err()
                .to_string()
                .contains("duplicate nutrient")
        );
    }

    #[test]
    fn projects_nutrients_without_discarding_sets() {
        let id = NutrientId::provider_specific("off", "nutrient-42").unwrap();
        let mut nutrition = Nutrition::new(vec![
            set(100.0, Unit::GRAM, NutritionBasis::StandardAmount, 5.0),
            NutritionSet::new(
                None,
                None,
                NutritionBasis::Unknown,
                [(
                    id.clone(),
                    NutrientAmount::new(0.0, Unit::INTERNATIONAL_UNIT).unwrap(),
                )],
            )
            .unwrap(),
        ]);
        nutrition.retain_nutrients(&BTreeSet::from([id.clone()]));
        assert_eq!(nutrition.sets().len(), 2);
        assert!(nutrition.per_100g().unwrap().nutrients().is_empty());
        assert_eq!(nutrition.sets()[1].get(&id).unwrap().value(), 0.0);
    }

    #[test]
    fn json_preserves_uncertainty_sources_and_unknown_codes() {
        let wire = json!({
            "sets": [
                {
                    "unit": "cup (US label)",
                    "basis": "serving",
                    "preparation": {"other": "fortified"},
                    "source": {"name": "packaging"},
                    "serving_id": "cup",
                    "future_field": "ignored",
                    "nutrients": {
                        "protein": {"value": 0.0, "unit": "g", "kind": "reported"},
                        "off:99": {
                            "value": 2.0,
                            "unit": "IU",
                            "kind": "estimated",
                            "source": {"index": 0, "reference": "the source basis"},
                            "qualifier": {"other": "source-specific flag"}
                        }
                    },
                    "provider_recommended": true
                }
            ]
        });
        let nutrition: Nutrition = serde_json::from_value(wire.clone()).unwrap();
        let set = nutrition.serving("cup").unwrap();
        assert_eq!(set.amount(), None);
        assert_eq!(set.unit().unwrap().as_str(), "cup (US label)");
        assert_eq!(set.protein().unwrap().value(), 0.0);
        assert_eq!(set.get("off:99").unwrap().source().unwrap().name(), None);
        let mut serialized = serde_json::to_value(&nutrition).unwrap();
        serialized["sets"][0]["future_field"] = json!("ignored");
        assert_eq!(serialized, wire);
        assert_eq!(
            serde_json::from_value::<Nutrition>(serde_json::to_value(&nutrition).unwrap()).unwrap(),
            nutrition
        );

        let empty: NutritionSet = serde_json::from_value(json!({"nutrients": {}})).unwrap();
        assert_eq!(empty.basis(), NutritionBasis::Unknown);
        assert_eq!(empty.preparation(), &PreparationState::Unknown);
        assert!(!empty.is_provider_recommended());

        let unknown_variants: NutritionSet = serde_json::from_value(json!({
            "basis": "future_basis",
            "nutrients": {
                "protein": {"value": 1.0, "unit": "g", "kind": "future_kind"}
            }
        }))
        .unwrap();
        assert_eq!(unknown_variants.basis(), NutritionBasis::Unknown);
        assert_eq!(
            unknown_variants.protein().unwrap().kind(),
            NutrientValueKind::Unknown
        );

        for invalid in [
            r#"{"amount":-1,"nutrients":{}}"#,
            r#"{"serving_id":"\u0000","nutrients":{}}"#,
            r#"{"unit":"\t","nutrients":{}}"#,
            r#"{"nutrients":{"protein":{"value":-1,"unit":"g"}}}"#,
            r#"{"nutrients":{"protein":{"value":1e999,"unit":"g"}}}"#,
            r#"{"nutrients":{"bad-id":{"value":1,"unit":"g"}}}"#,
            r#"{"nutrients":[]}"#,
        ] {
            assert!(
                serde_json::from_str::<NutritionSet>(invalid).is_err(),
                "{invalid}"
            );
        }
    }
}
