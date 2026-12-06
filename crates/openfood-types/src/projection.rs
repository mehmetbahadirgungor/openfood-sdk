use std::collections::BTreeSet;

use serde::{Deserialize, Serialize};

use crate::{Food, NutrientId};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DataProfile {
    #[default]
    Basic,
    Nutrition,
    Product,
    Full,
    Custom,
}

/// Selectable standard fields. Identity, name and provenance are always returned.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FoodField {
    Brands,
    Description,
    Manufacturer,
    FoodType,
    Categories,
    Tags,
    Nutrition,
    Servings,
    Ingredients,
    Allergens,
    Additives,
    Media,
    Packaging,
    Localization,
}

impl FoodField {
    pub const ALL: &'static [Self] = &[
        Self::Brands,
        Self::Description,
        Self::Manufacturer,
        Self::FoodType,
        Self::Categories,
        Self::Tags,
        Self::Nutrition,
        Self::Servings,
        Self::Ingredients,
        Self::Allergens,
        Self::Additives,
        Self::Media,
        Self::Packaging,
        Self::Localization,
    ];
}

/// Resolved projection that can be shared by the SDK and providers with upstream field selection.
#[derive(Clone, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct FoodProjection {
    profile: DataProfile,
    fields: Option<BTreeSet<FoodField>>,
    nutrients: Option<BTreeSet<NutrientId>>,
    include_extensions: bool,
    include_raw_data: bool,
}

impl FoodProjection {
    /// Explicit fields replace the profile's optional fields. A nutrient selector also selects
    /// nutrition. With no nutrient selector, all values in a selected nutrition set are retained.
    pub fn new(
        profile: DataProfile,
        fields: Option<BTreeSet<FoodField>>,
        nutrients: Option<BTreeSet<NutrientId>>,
        include_extensions: bool,
        include_raw_data: bool,
    ) -> Self {
        Self {
            profile,
            fields,
            nutrients,
            include_extensions,
            include_raw_data,
        }
    }

    pub fn includes(&self, field: FoodField) -> bool {
        if field == FoodField::Nutrition && self.nutrients.is_some() {
            return true;
        }
        if let Some(fields) = &self.fields {
            return fields.contains(&field);
        }
        match self.profile {
            DataProfile::Basic => field == FoodField::Brands,
            DataProfile::Nutrition => matches!(
                field,
                FoodField::Brands | FoodField::Nutrition | FoodField::Servings
            ),
            DataProfile::Product => matches!(
                field,
                FoodField::Brands
                    | FoodField::Ingredients
                    | FoodField::Allergens
                    | FoodField::Media
            ),
            DataProfile::Full => true,
            DataProfile::Custom => false,
        }
    }

    pub fn nutrients(&self) -> Option<&BTreeSet<NutrientId>> {
        self.nutrients.as_ref()
    }

    pub fn includes_extensions(&self) -> bool {
        self.include_extensions
    }

    pub fn includes_raw_data(&self) -> bool {
        self.include_raw_data
    }

    /// Return a copy of this projection that also retains `field` for intermediate processing.
    pub fn with_field(&self, field: FoodField) -> Self {
        if self.includes(field) {
            return self.clone();
        }
        let mut fields: BTreeSet<FoodField> = FoodField::ALL
            .iter()
            .copied()
            .filter(|candidate| self.includes(*candidate))
            .collect();
        fields.insert(field);
        Self::new(
            self.profile,
            Some(fields),
            self.nutrients.clone(),
            self.include_extensions,
            self.include_raw_data,
        )
    }

    /// Discard unselected values in place, without copying selected data or changing provenance.
    pub fn apply(&self, food: &mut Food) {
        let details = food.details_mut();
        macro_rules! omit_unselected {
            ($($field:ident => $option:ident),+ $(,)?) => {
                $(if !self.includes(FoodField::$option) {
                    details.$field = None;
                })+
            };
        }
        omit_unselected! {
            brands => Brands,
            description => Description,
            manufacturer => Manufacturer,
            food_type => FoodType,
            categories => Categories,
            tags => Tags,
            nutrition => Nutrition,
            servings => Servings,
            ingredients => Ingredients,
            allergens => Allergens,
            additives => Additives,
            media => Media,
            packaging => Packaging,
            localization => Localization,
        }
        if let (Some(nutrient_ids), Some(nutrition)) = (&self.nutrients, &mut details.nutrition) {
            nutrition.retain_nutrients(nutrient_ids);
        }
        if !self.include_extensions {
            details.extensions = None;
        }
        if !self.include_raw_data {
            details.raw_data = None;
        }
    }
}
