use std::{
    collections::{BTreeMap, BTreeSet},
    fmt,
    sync::Arc,
};

use serde::{Deserialize, Serialize};

use crate::{
    FoodIdentity, Gtin, LanguageFallback, ModelError, Nutrition, Timestamp, Unit,
    identity::required_text,
};

/// A single provider's record. Its identity and retrieval timestamp survive projection.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(try_from = "FoodInput")]
pub struct Food {
    identity: FoodIdentity,
    name: String,
    provenance: Provenance,
    #[serde(flatten)]
    details: FoodDetails,
}

impl Food {
    pub fn new(
        identity: FoodIdentity,
        name: impl Into<String>,
        provenance: Provenance,
        details: FoodDetails,
    ) -> Result<Self, ModelError> {
        if let Some(servings) = &details.servings {
            let mut ids = BTreeSet::new();
            if servings.iter().any(|serving| !ids.insert(serving.id())) {
                return Err(ModelError::DuplicateServingId);
            }
        }
        Ok(Self {
            identity,
            name: required_text(name.into(), "name")?,
            provenance,
            details,
        })
    }

    pub fn identity(&self) -> &FoodIdentity {
        &self.identity
    }

    pub fn gtin(&self) -> Option<&Gtin> {
        self.identity.gtin()
    }

    pub fn name(&self) -> &str {
        &self.name
    }

    pub fn brands(&self) -> Option<&[String]> {
        self.details.brands.as_deref()
    }

    pub fn nutrition(&self) -> Option<&Nutrition> {
        self.details.nutrition.as_ref()
    }

    pub fn servings(&self) -> Option<&[Serving]> {
        self.details.servings.as_deref()
    }

    pub fn provenance(&self) -> &Provenance {
        &self.provenance
    }

    pub fn details(&self) -> &FoodDetails {
        &self.details
    }

    /// Select the preferred language or an ordered alternative already supplied by the source.
    /// Returns false when no language can be verified and original-language fallback is disabled.
    pub fn select_language(
        &mut self,
        preferred: &str,
        alternatives: &[String],
        fallback: LanguageFallback,
    ) -> bool {
        let Some(localized) = &mut self.details.localization else {
            return fallback != LanguageFallback::None;
        };
        let candidates = std::iter::once(preferred)
            .chain(alternatives.iter().map(String::as_str))
            .flat_map(|tag| {
                std::iter::successors(Some(tag), |current| {
                    current.rsplit_once('-').map(|(prefix, _)| prefix)
                })
            });
        for language in candidates {
            if localized
                .language
                .as_deref()
                .is_some_and(|actual| actual.eq_ignore_ascii_case(language))
            {
                return true;
            }
            if let Some(selected) = find_variant(&localized.variants, language, |actual, cand| {
                actual.eq_ignore_ascii_case(cand)
            }) {
                apply_variant(
                    &mut self.name,
                    &mut self.details.description,
                    &mut self.details.ingredients,
                    localized,
                    selected,
                    fallback,
                );
                return true;
            }
            if localized
                .language
                .as_deref()
                .is_some_and(|actual| matches_prefix(actual, language))
            {
                return true;
            }
            if let Some(selected) = find_variant(&localized.variants, language, matches_prefix) {
                apply_variant(
                    &mut self.name,
                    &mut self.details.description,
                    &mut self.details.ingredients,
                    localized,
                    selected,
                    fallback,
                );
                return true;
            }
        }
        fallback != LanguageFallback::None
    }

    pub(crate) fn details_mut(&mut self) -> &mut FoodDetails {
        &mut self.details
    }
}

fn find_variant(
    variants: &BTreeMap<String, LocalizedFood>,
    candidate: &str,
    matches: impl Fn(&str, &str) -> bool,
) -> Option<(String, LocalizedFood, String)> {
    variants.iter().find_map(|(actual, value)| {
        let name = value
            .name
            .as_ref()
            .filter(|name| crate::identity::is_valid_text(name))?;
        matches(actual, candidate).then(|| (actual.clone(), value.clone(), name.clone()))
    })
}

fn apply_variant(
    food_name: &mut String,
    food_description: &mut Option<String>,
    food_ingredients: &mut Option<Ingredients>,
    localized: &mut Localization,
    (actual, variant, name): (String, LocalizedFood, String),
    fallback: LanguageFallback,
) {
    if let Some(original) = localized.language.replace(actual) {
        localized
            .variants
            .entry(original)
            .or_insert_with(|| LocalizedFood {
                name: Some(food_name.clone()),
                description: food_description.clone(),
                ingredients_text: food_ingredients
                    .as_ref()
                    .and_then(|value| value.text.clone()),
            });
    }
    *food_name = name;
    if fallback == LanguageFallback::None {
        *food_description = variant.description;
        *food_ingredients = variant.ingredients_text.map(|text| Ingredients {
            text: Some(text),
            items: None,
        });
    } else {
        if let Some(description) = variant.description {
            *food_description = Some(description);
        }
        if let Some(ingredients_text) = variant.ingredients_text {
            *food_ingredients = Some(Ingredients {
                text: Some(ingredients_text),
                items: None,
            });
        }
    }
}

fn matches_prefix(actual: &str, candidate: &str) -> bool {
    actual.len() > candidate.len()
        && actual.as_bytes()[candidate.len()] == b'-'
        && actual[..candidate.len()].eq_ignore_ascii_case(candidate)
}

#[derive(Deserialize)]
struct FoodInput {
    identity: FoodIdentity,
    name: String,
    provenance: Provenance,
    #[serde(flatten)]
    details: FoodDetails,
}

impl TryFrom<FoodInput> for Food {
    type Error = ModelError;

    fn try_from(food: FoodInput) -> Result<Self, ModelError> {
        Self::new(food.identity, food.name, food.provenance, food.details)
    }
}

/// Optional data supplied by the source. Absent groups carry no assertion about their contents.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct FoodDetails {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub brands: Option<Vec<String>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub description: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub manufacturer: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub food_type: Option<FoodType>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub categories: Option<Vec<String>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tags: Option<Vec<String>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub nutrition: Option<Nutrition>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub servings: Option<Vec<Serving>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub ingredients: Option<Ingredients>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub allergens: Option<Allergens>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub additives: Option<Vec<String>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub media: Option<Vec<Image>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub packaging: Option<Vec<Packaging>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub localization: Option<Localization>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub extensions: Option<Extensions>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub raw_data: Option<RawData>,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FoodType {
    Generic,
    Branded,
    Prepared,
    Restaurant,
    Supplement,
    Other,
    #[serde(other)]
    Unknown,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Provenance {
    pub retrieved_at: Timestamp,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub source_url: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub license: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub updated_at: Option<Timestamp>,
}

impl Provenance {
    pub fn new(retrieved_at: Timestamp) -> Self {
        Self {
            retrieved_at,
            source_url: None,
            license: None,
            updated_at: None,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(try_from = "ServingInput")]
pub struct Serving {
    id: String,
    amount: f64,
    unit: Unit,
    #[serde(flatten)]
    details: ServingDetails,
}

impl Serving {
    pub fn new(
        id: impl Into<String>,
        amount: f64,
        unit: Unit,
        details: ServingDetails,
    ) -> Result<Self, ModelError> {
        let id = required_text(id.into(), "serving ID")?;
        for (label, value) in [
            ("serving amount", Some(amount)),
            ("serving weight", details.weight_g),
            ("serving volume", details.volume_ml),
        ] {
            if value.is_some_and(|value| !value.is_finite() || value <= 0.0) {
                return Err(ModelError::InvalidQuantity(label));
            }
        }
        Ok(Self {
            id,
            amount,
            unit,
            details,
        })
    }

    pub fn id(&self) -> &str {
        &self.id
    }

    pub fn amount(&self) -> f64 {
        self.amount
    }

    pub fn unit(&self) -> &Unit {
        &self.unit
    }

    pub fn details(&self) -> &ServingDetails {
        &self.details
    }
}

#[derive(Deserialize)]
struct ServingInput {
    id: String,
    amount: f64,
    unit: Unit,
    #[serde(flatten)]
    details: ServingDetails,
}

impl TryFrom<ServingInput> for Serving {
    type Error = ModelError;

    fn try_from(input: ServingInput) -> Result<Self, ModelError> {
        Self::new(input.id, input.amount, input.unit, input.details)
    }
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct ServingDetails {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub weight_g: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub volume_ml: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub description: Option<String>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Ingredients {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub text: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub items: Option<Vec<String>>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Allergens {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub contains: Option<Vec<String>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub traces: Option<Vec<String>>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Image {
    pub url: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub role: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub language: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub license: Option<String>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Packaging {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub shape: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub material: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub quantity: Option<String>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Localization {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub language: Option<String>,
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub variants: BTreeMap<String, LocalizedFood>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct LocalizedFood {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub name: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub description: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub ingredients_text: Option<String>,
}

/// Extensions are separated by provider namespace and excluded from ordinary debug output.
#[derive(Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(transparent)]
pub struct Extensions(pub BTreeMap<String, BTreeMap<String, serde_json::Value>>);

impl fmt::Debug for Extensions {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str("Extensions(<redacted>)")
    }
}

/// The original UTF-8 response text. JSON export encodes it as a string to preserve its bytes.
#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(transparent)]
pub struct RawData(Arc<str>);

impl RawData {
    pub fn new(text: impl Into<Arc<str>>) -> Self {
        Self(text.into())
    }

    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl fmt::Debug for RawData {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str("RawData(<redacted>)")
    }
}
