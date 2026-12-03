use serde::{Deserialize, Serialize};

use crate::{Food, SdkError};

/// A primary source record and any other source records grouped with it.
///
/// Each record retains its own identity, provenance, and nutrition values.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct FoodGroup {
    primary: Food,
    #[serde(default)]
    alternatives: Vec<Food>,
}

impl FoodGroup {
    pub fn new(primary: Food, alternatives: Vec<Food>) -> Self {
        Self {
            primary,
            alternatives,
        }
    }

    pub fn primary(&self) -> &Food {
        &self.primary
    }

    pub fn alternatives(&self) -> &[Food] {
        &self.alternatives
    }

    pub fn into_parts(self) -> (Food, Vec<Food>) {
        (self.primary, self.alternatives)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "status", rename_all = "snake_case")]
#[non_exhaustive]
pub enum ProviderOutcome {
    /// A successful request can return zero records.
    Success {
        retrieved_count: u32,
        #[serde(skip_serializing_if = "Option::is_none")]
        total_count: Option<u64>,
    },
    /// Some of the work for this provider succeeded before another part failed.
    Partial {
        retrieved_count: u32,
        #[serde(skip_serializing_if = "Option::is_none")]
        total_count: Option<u64>,
        error: SdkError,
    },
    Failed {
        error: SdkError,
    },
}

impl ProviderOutcome {
    pub fn error(&self) -> Option<&SdkError> {
        match self {
            Self::Success { .. } => None,
            Self::Partial { error, .. } | Self::Failed { error } => Some(error),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ProviderResult {
    provider_id: String,
    outcome: ProviderOutcome,
}

impl ProviderResult {
    pub fn new(provider_id: impl Into<String>, outcome: ProviderOutcome) -> Self {
        Self {
            provider_id: provider_id.into(),
            outcome,
        }
    }

    pub fn provider_id(&self) -> &str {
        &self.provider_id
    }

    pub fn outcome(&self) -> &ProviderOutcome {
        &self.outcome
    }
}

fn has_partial_provider_results(results: &[ProviderResult]) -> bool {
    results
        .iter()
        .any(|result| result.outcome.error().is_some())
        && results
            .iter()
            .any(|result| !matches!(result.outcome, ProviderOutcome::Failed { .. }))
}

/// A page of grouped search results. The client owns the continuation state.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SearchResult {
    items: Vec<FoodGroup>,
    total_count: Option<u64>,
    has_next_page: bool,
    provider_results: Vec<ProviderResult>,
}

impl SearchResult {
    /// Supply a total only when the exact aggregate count is known.
    pub fn new(
        items: Vec<FoodGroup>,
        total_count: Option<u64>,
        has_next_page: bool,
        provider_results: Vec<ProviderResult>,
    ) -> Self {
        Self {
            items,
            total_count,
            has_next_page,
            provider_results,
        }
    }

    pub fn items(&self) -> &[FoodGroup] {
        &self.items
    }

    pub fn total_count(&self) -> Option<u64> {
        self.total_count
    }

    pub fn has_next_page(&self) -> bool {
        self.has_next_page
    }

    pub fn provider_results(&self) -> &[ProviderResult] {
        &self.provider_results
    }

    pub fn is_partial(&self) -> bool {
        has_partial_provider_results(&self.provider_results)
    }
}

/// Provider outcomes distinguish a successful, empty lookup from a failure.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct LookupResult {
    items: Vec<FoodGroup>,
    provider_results: Vec<ProviderResult>,
}

impl LookupResult {
    pub fn new(items: Vec<FoodGroup>, provider_results: Vec<ProviderResult>) -> Self {
        Self {
            items,
            provider_results,
        }
    }

    pub fn items(&self) -> &[FoodGroup] {
        &self.items
    }

    pub fn provider_results(&self) -> &[ProviderResult] {
        &self.provider_results
    }

    pub fn is_partial(&self) -> bool {
        has_partial_provider_results(&self.provider_results)
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "status", rename_all = "snake_case")]
#[non_exhaustive]
pub enum BatchItemOutcome {
    Found { food: Box<Food> },
    NotFound,
    Failed { error: SdkError },
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct BatchItem {
    external_id: String,
    outcome: BatchItemOutcome,
}

impl BatchItem {
    pub fn new(external_id: impl Into<String>, outcome: BatchItemOutcome) -> Self {
        Self {
            external_id: external_id.into(),
            outcome,
        }
    }

    pub fn external_id(&self) -> &str {
        &self.external_id
    }

    pub fn outcome(&self) -> &BatchItemOutcome {
        &self.outcome
    }

    pub fn into_parts(self) -> (String, BatchItemOutcome) {
        (self.external_id, self.outcome)
    }
}

/// Outcomes are in input order, including one entry for each repeated input.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct BatchResult {
    provider_id: String,
    items: Vec<BatchItem>,
}

impl BatchResult {
    pub fn new(provider_id: impl Into<String>, items: Vec<BatchItem>) -> Self {
        Self {
            provider_id: provider_id.into(),
            items,
        }
    }

    pub fn provider_id(&self) -> &str {
        &self.provider_id
    }

    pub fn items(&self) -> &[BatchItem] {
        &self.items
    }

    pub fn is_partial(&self) -> bool {
        let is_failure = |item: &BatchItem| matches!(item.outcome, BatchItemOutcome::Failed { .. });
        self.items.iter().any(is_failure) && self.items.iter().any(|item| !is_failure(item))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{ErrorCode, FoodDetails, FoodIdentity, Provenance};
    use jiff::Timestamp;
    use serde_json::json;

    fn food(provider_id: &str, external_id: &str, name: &str) -> Food {
        Food::new(
            FoodIdentity::new(
                provider_id,
                external_id,
                Some("036000291452".parse().unwrap()),
            )
            .unwrap(),
            name,
            Provenance::new(Timestamp::UNIX_EPOCH),
            FoodDetails::default(),
        )
        .unwrap()
    }

    #[test]
    fn search_keeps_grouped_sources_and_provider_failures() {
        let group = FoodGroup::new(
            food("off", "001", "Oats"),
            vec![food("usda", "002", "Whole oats")],
        );
        let error = SdkError::new(ErrorCode::Timeout);
        let result = SearchResult::new(
            vec![group],
            None,
            true,
            vec![
                ProviderResult::new(
                    "off",
                    ProviderOutcome::Success {
                        retrieved_count: 1,
                        total_count: Some(10),
                    },
                ),
                ProviderResult::new(
                    "usda",
                    ProviderOutcome::Partial {
                        retrieved_count: 1,
                        total_count: None,
                        error,
                    },
                ),
                ProviderResult::new("custom", ProviderOutcome::Failed { error }),
            ],
        );
        let group = &result.items()[0];
        assert_eq!(group.primary().identity().provider_id(), "off");
        assert_eq!(group.alternatives()[0].identity().provider_id(), "usda");
        assert_eq!(group.alternatives()[0].name(), "Whole oats");
        assert_eq!(result.total_count(), None);
        assert!(result.has_next_page());
        assert!(result.is_partial());
        assert_eq!(result.provider_results()[0].provider_id(), "off");
        assert_eq!(result.provider_results()[0].outcome().error(), None);
        assert_eq!(result.provider_results()[1].outcome().error(), Some(&error));
        assert_eq!(result.provider_results()[2].outcome().error(), Some(&error));

        let wire = serde_json::to_value(&result).unwrap();
        assert!(wire["total_count"].is_null());
        assert_eq!(wire["provider_results"][0]["outcome"]["total_count"], 10);
        assert_eq!(wire["provider_results"][1]["outcome"]["status"], "partial");
        assert_eq!(
            serde_json::from_value::<SearchResult>(wire).unwrap(),
            result
        );
    }

    #[test]
    fn lookup_distinguishes_empty_success_from_failure() {
        let success = ProviderResult::new(
            "off",
            ProviderOutcome::Success {
                retrieved_count: 0,
                total_count: Some(0),
            },
        );
        let failure = ProviderResult::new(
            "usda",
            ProviderOutcome::Failed {
                error: SdkError::new(ErrorCode::Network),
            },
        );
        let empty = LookupResult::new(vec![], vec![success.clone()]);
        let failed = LookupResult::new(vec![], vec![failure.clone()]);
        assert!(empty.items().is_empty() && failed.items().is_empty());
        assert_eq!(empty.provider_results(), std::slice::from_ref(&success));
        assert_ne!(empty, failed);
        assert!(!empty.is_partial());
        assert!(!failed.is_partial());
        let mixed = LookupResult::new(vec![], vec![success, failure]);
        assert!(mixed.is_partial());
        assert_eq!(
            serde_json::from_value::<LookupResult>(serde_json::to_value(&mixed).unwrap()).unwrap(),
            mixed
        );
    }

    #[test]
    fn batch_keeps_input_order_duplicates_not_found_and_failures() {
        let found = BatchItem::new(
            "003",
            BatchItemOutcome::Found {
                food: Box::new(food("off", "003", "Oats")),
            },
        );
        let missing = BatchItem::new("002", BatchItemOutcome::NotFound);
        let failed = BatchItem::new(
            "001",
            BatchItemOutcome::Failed {
                error: SdkError::new(ErrorCode::Timeout),
            },
        );
        let result = BatchResult::new(
            "off",
            vec![found.clone(), missing.clone(), failed.clone(), found],
        );
        assert_eq!(result.provider_id(), "off");
        assert_eq!(
            result
                .items()
                .iter()
                .map(BatchItem::external_id)
                .collect::<Vec<_>>(),
            ["003", "002", "001", "003"]
        );
        assert!(
            matches!(result.items()[0].outcome(), BatchItemOutcome::Found { food } if food.identity().external_id() == "003")
        );
        assert_eq!(result.items()[1], missing);
        assert_eq!(result.items()[2], failed);
        assert!(result.is_partial());
        assert!(BatchResult::new("off", vec![missing, failed.clone()]).is_partial());
        assert!(!BatchResult::new("off", vec![failed]).is_partial());

        let wire = serde_json::to_value(&result).unwrap();
        assert_eq!(
            wire["items"][1],
            json!({ "external_id": "002", "outcome": { "status": "not_found" } })
        );
        assert_eq!(serde_json::from_value::<BatchResult>(wire).unwrap(), result);
    }
}
