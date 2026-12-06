use std::collections::{BTreeMap, BTreeSet};
use std::num::NonZeroU32;

use serde::{Deserialize, Serialize};

use crate::error::{ErrorCode, InvalidRequestReason, SdkError};
use crate::identity::is_valid_text;
use crate::{DataProfile, FoodField, Gtin, NutrientId};

pub const DEFAULT_PAGE_SIZE: NonZeroU32 = NonZeroU32::new(20).unwrap();

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
#[non_exhaustive]
pub enum RankingStrategy {
    #[default]
    Default,
    ProviderPriority,
    Relevance,
    DataCompleteness,
    Custom,
    None,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
#[non_exhaustive]
pub enum LanguageFallback {
    /// Try any prioritized fallback languages, then use the available original language.
    #[default]
    Original,
    /// Disable language fallback.
    None,
}

/// Provider failure categories that can trigger fallback when enabled.
#[derive(Clone, Copy, Debug, Eq, Hash, Ord, PartialEq, PartialOrd, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
#[non_exhaustive]
pub enum FallbackTrigger {
    Network,
    Timeout,
    RateLimit,
    ProviderUnavailable,
    Authentication,
    UnsupportedOperation,
    Parse,
}

impl FallbackTrigger {
    pub const DEFAULT: &'static [Self] = &[
        Self::Network,
        Self::Timeout,
        Self::RateLimit,
        Self::ProviderUnavailable,
    ];

    pub const fn matches(self, code: ErrorCode) -> bool {
        matches!(
            (self, code),
            (Self::Network, ErrorCode::Network)
                | (Self::Timeout, ErrorCode::Timeout)
                | (Self::RateLimit, ErrorCode::RateLimit)
                | (Self::ProviderUnavailable, ErrorCode::ProviderUnavailable)
                | (Self::Authentication, ErrorCode::Authentication)
                | (Self::UnsupportedOperation, ErrorCode::UnsupportedOperation)
                | (Self::Parse, ErrorCode::Parse)
        )
    }
}

/// Configurable alternative-provider fallback when primary providers fail.
#[derive(Clone, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct FallbackConfig {
    pub enabled: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub providers: Option<Vec<String>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub triggers: Option<BTreeSet<FallbackTrigger>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub max_attempts: Option<u32>,
}

impl FallbackConfig {
    pub fn enabled() -> Self {
        Self {
            enabled: true,
            ..Self::default()
        }
    }

    pub fn with_providers(mut self, providers: impl IntoIterator<Item = String>) -> Self {
        self.providers = Some(providers.into_iter().collect());
        self
    }

    pub fn validate(&self) -> Result<(), SdkError> {
        if let Some(providers) = &self.providers {
            let mut seen = BTreeSet::new();
            for provider in providers {
                if !is_valid_text(provider) {
                    return Err(SdkError::invalid_request(
                        InvalidRequestReason::InvalidProviderId,
                    ));
                }
                if !seen.insert(provider) {
                    return Err(SdkError::invalid_request(
                        InvalidRequestReason::DuplicateProvider,
                    ));
                }
            }
        }
        Ok(())
    }

    pub fn matches_error(&self, code: ErrorCode) -> bool {
        if matches!(
            code,
            ErrorCode::Cancelled | ErrorCode::ClientClosed | ErrorCode::InvalidRequest
        ) {
            return false;
        }
        match &self.triggers {
            Some(triggers) => triggers.iter().any(|trigger| trigger.matches(code)),
            None => FallbackTrigger::DEFAULT
                .iter()
                .any(|trigger| trigger.matches(code)),
        }
    }
}

/// Search predicates are applied only where the selected provider supports them.
#[derive(Debug, Clone, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(default)]
pub struct SearchFilters {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub brand: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub category: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub country: Option<String>,
}

/// Request overrides. Omitted settings inherit the applicable configured value.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct QueryOptions {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub providers: Option<Vec<String>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub profile: Option<DataProfile>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub fields: Option<BTreeSet<FoodField>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub nutrients: Option<BTreeSet<NutrientId>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub include_extensions: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub include_raw_data: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub page_size: Option<NonZeroU32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub language: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub language_fallback: Option<LanguageFallback>,
    /// Ordered priorities for language fallback. An empty list clears inherited priorities.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub fallback_languages: Option<Vec<String>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub country: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub filters: Option<SearchFilters>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub ranking: Option<RankingStrategy>,
    /// Larger numbers take priority, subject to provider selection and constraints.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub provider_priorities: Option<BTreeMap<String, i32>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub deduplicate: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub bypass_cache: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub fallback: Option<FallbackConfig>,
}

impl QueryOptions {
    /// Apply the SDK page size default after configured overrides have been resolved.
    pub fn page_size_or_default(&self) -> NonZeroU32 {
        self.page_size.unwrap_or(DEFAULT_PAGE_SIZE)
    }

    /// Validate settings independently of provider capabilities and configuration.
    pub fn validate(&self) -> Result<(), SdkError> {
        use InvalidRequestReason::*;

        if let Some(providers) = &self.providers {
            if providers.is_empty() {
                return Err(SdkError::invalid_request(EmptyProviderSelection));
            }
            let mut selected = BTreeSet::new();
            for provider in providers {
                if !is_valid_text(provider) {
                    return Err(SdkError::invalid_request(InvalidProviderId));
                }
                if !selected.insert(provider) {
                    return Err(SdkError::invalid_request(DuplicateProvider));
                }
            }
        }
        if self
            .provider_priorities
            .as_ref()
            .is_some_and(|priorities| priorities.keys().any(|provider| !is_valid_text(provider)))
        {
            return Err(SdkError::invalid_request(InvalidProviderId));
        }
        if self
            .language
            .as_deref()
            .is_some_and(|language| !is_valid_text(language))
        {
            return Err(SdkError::invalid_request(InvalidLanguage));
        }
        if let Some(languages) = &self.fallback_languages {
            let mut preferences = BTreeSet::new();
            for language in languages {
                if !is_valid_text(language) {
                    return Err(SdkError::invalid_request(InvalidLanguage));
                }
                if !preferences.insert(language.to_ascii_lowercase()) {
                    return Err(SdkError::invalid_request(DuplicateFallbackLanguage));
                }
            }
        }
        if self
            .country
            .as_deref()
            .is_some_and(|country| !is_valid_text(country))
        {
            return Err(SdkError::invalid_request(EmptyCountry));
        }
        if let Some(filters) = &self.filters
            && [&filters.brand, &filters.category, &filters.country]
                .into_iter()
                .filter_map(Option::as_deref)
                .any(|value| !is_valid_text(value))
        {
            return Err(SdkError::invalid_request(EmptyFilter));
        }
        if let Some(fallback) = &self.fallback {
            fallback.validate()?;
        }
        Ok(())
    }

    fn validate_for_provider(&self, provider_id: &str) -> Result<(), SdkError> {
        self.validate()?;
        if !is_valid_text(provider_id) {
            return Err(SdkError::invalid_request(
                InvalidRequestReason::InvalidProviderId,
            ));
        }
        if self
            .providers
            .as_deref()
            .is_some_and(|providers| providers.len() != 1 || providers[0] != provider_id)
        {
            return Err(SdkError::invalid_request(
                InvalidRequestReason::ConflictingProviderSelection,
            ));
        }
        Ok(())
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SearchRequest {
    pub query: String,
    #[serde(default)]
    pub options: QueryOptions,
}

impl SearchRequest {
    pub fn validate(&self) -> Result<(), SdkError> {
        if !is_valid_text(&self.query) {
            return Err(SdkError::invalid_request(InvalidRequestReason::EmptyQuery));
        }
        self.options.validate()
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BarcodeRequest {
    pub gtin: Gtin,
    #[serde(default)]
    pub options: QueryOptions,
}

impl BarcodeRequest {
    pub fn validate(&self) -> Result<(), SdkError> {
        self.options.validate()
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct IdRequest {
    pub provider_id: String,
    pub external_id: String,
    #[serde(default)]
    pub options: QueryOptions,
}

impl IdRequest {
    pub fn validate(&self) -> Result<(), SdkError> {
        if !is_valid_text(&self.external_id) {
            return Err(SdkError::invalid_request(
                InvalidRequestReason::InvalidExternalId,
            ));
        }
        self.options.validate_for_provider(&self.provider_id)
    }
}

/// Every input belongs to the same provider. Input order and duplicates are preserved.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BatchRequest {
    pub provider_id: String,
    pub external_ids: Vec<String>,
    #[serde(default)]
    pub options: QueryOptions,
}

impl BatchRequest {
    pub fn validate(&self) -> Result<(), SdkError> {
        if self.external_ids.is_empty() {
            return Err(SdkError::invalid_request(InvalidRequestReason::EmptyBatch));
        }
        if self.external_ids.iter().any(|id| !is_valid_text(id)) {
            return Err(SdkError::invalid_request(
                InvalidRequestReason::InvalidExternalId,
            ));
        }
        self.options.validate_for_provider(&self.provider_id)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn options_distinguish_omitted_and_explicit_values() {
        let defaults = QueryOptions::default();
        assert_eq!(defaults.page_size_or_default().get(), 20);
        assert_eq!(
            serde_json::from_value::<QueryOptions>(json!({})).unwrap(),
            defaults
        );
        assert_eq!(serde_json::to_value(defaults).unwrap(), json!({}));
        assert!(serde_json::from_value::<QueryOptions>(json!({ "page_size": 0 })).is_err());
        let wire = json!({
            "providers": ["usda", "off"],
            "profile": "custom",
            "fields": [],
            "nutrients": [],
            "include_extensions": true,
            "include_raw_data": false,
            "page_size": 30,
            "language": "fr-CA",
            "language_fallback": "original",
            "fallback_languages": ["fr", "en"],
            "country": "CA",
            "filters": { "brand": "Example", "category": "Cereal", "country": "FR" },
            "ranking": "provider_priority",
            "provider_priorities": { "off": 2, "usda": -1 },
            "deduplicate": false,
            "bypass_cache": true,
        });
        let options: QueryOptions = serde_json::from_value(wire.clone()).unwrap();
        options.validate().unwrap();
        assert_eq!(options.page_size_or_default().get(), 30);
        assert_eq!(options.include_raw_data, Some(false));
        assert_eq!(options.ranking, Some(RankingStrategy::ProviderPriority));
        assert_eq!(options.fallback_languages.as_deref().unwrap(), ["fr", "en"]);
        assert_eq!(serde_json::to_value(options).unwrap(), wire);

        let cleared: QueryOptions = serde_json::from_value(json!({
            "fallback_languages": [], "language_fallback": "none",
        }))
        .unwrap();
        cleared.validate().unwrap();
        assert_eq!(cleared.fallback_languages, Some(vec![]));
        assert_eq!(cleared.language_fallback, Some(LanguageFallback::None));
        assert_eq!(LanguageFallback::default(), LanguageFallback::Original);
    }

    #[test]
    fn options_reject_malformed_overrides() {
        use InvalidRequestReason::*;

        let cases = [
            (json!({ "providers": [] }), EmptyProviderSelection),
            (json!({ "providers": [" "] }), InvalidProviderId),
            (json!({ "providers": ["off\0"] }), InvalidProviderId),
            (json!({ "providers": ["off", "off"] }), DuplicateProvider),
            (
                json!({ "provider_priorities": { "": 4 } }),
                InvalidProviderId,
            ),
            (json!({ "language": " " }), InvalidLanguage),
            (
                json!({ "fallback_languages": ["en", " "] }),
                InvalidLanguage,
            ),
            (
                json!({ "fallback_languages": ["en-US", "en-us"] }),
                DuplicateFallbackLanguage,
            ),
            (json!({ "country": "\t" }), EmptyCountry),
            (json!({ "country": "US\n" }), EmptyCountry),
            (json!({ "filters": { "country": "" } }), EmptyFilter),
            (json!({ "filters": { "brand": "x\0y" } }), EmptyFilter),
            (
                json!({ "fallback": { "enabled": true, "providers": [" "] } }),
                InvalidProviderId,
            ),
            (
                json!({ "fallback": { "enabled": true, "providers": ["a", "a"] } }),
                DuplicateProvider,
            ),
        ];

        for (wire, reason) in cases {
            let options: QueryOptions = serde_json::from_value(wire).unwrap();
            assert_eq!(options.validate(), Err(SdkError::invalid_request(reason)));
        }
        let query_ctrl: SearchRequest =
            serde_json::from_value(json!({ "query": "oats\n" })).unwrap();
        assert_eq!(
            query_ctrl.validate(),
            Err(SdkError::invalid_request(EmptyQuery))
        );
    }

    #[test]
    fn request_validation_preserves_scope_and_repeated_batch_inputs() {
        use InvalidRequestReason::*;

        let mut search: SearchRequest =
            serde_json::from_value(json!({ "query": "chicken" })).unwrap();
        search.validate().unwrap();
        search.query.clear();
        assert_eq!(
            search.validate(),
            Err(SdkError::invalid_request(EmptyQuery))
        );

        let barcode: BarcodeRequest =
            serde_json::from_value(json!({ "gtin": "036000291452" })).unwrap();
        barcode.validate().unwrap();
        assert_eq!(
            serde_json::to_value(barcode).unwrap()["gtin"],
            "00036000291452"
        );
        assert!(
            serde_json::from_value::<BarcodeRequest>(json!({ "gtin": "036000291453" })).is_err()
        );

        let mut id: IdRequest = serde_json::from_value(json!({
            "provider_id": "usda", "external_id": "001", "options": { "providers": ["usda"] },
        }))
        .unwrap();
        id.validate().unwrap();
        id.options.providers = Some(vec!["off".into(), "usda".into()]);
        assert_eq!(
            id.validate(),
            Err(SdkError::invalid_request(ConflictingProviderSelection))
        );
        id.external_id.clear();
        assert_eq!(
            id.validate(),
            Err(SdkError::invalid_request(InvalidExternalId))
        );
        assert!(serde_json::from_value::<IdRequest>(json!({ "external_id": "001" })).is_err());

        let mut batch: BatchRequest = serde_json::from_value(json!({
            "provider_id": "usda", "external_ids": ["002", "001", "002"],
        }))
        .unwrap();
        batch.validate().unwrap();
        assert_eq!(batch.external_ids, ["002", "001", "002"]);
        batch.provider_id = "usda\n".into();
        assert_eq!(
            batch.validate(),
            Err(SdkError::invalid_request(InvalidProviderId))
        );
        batch.external_ids.push("01\0".into());
        assert_eq!(
            batch.validate(),
            Err(SdkError::invalid_request(InvalidExternalId))
        );
        batch.external_ids.clear();
        assert_eq!(batch.validate(), Err(SdkError::invalid_request(EmptyBatch)));
    }
}
