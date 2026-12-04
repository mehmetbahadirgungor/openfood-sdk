//! Shared contracts for official and consumer-defined providers.

#![forbid(unsafe_code)]

mod http;

use std::{borrow::Cow, collections::BTreeMap, fmt, num::NonZeroU32, time::Duration};

pub use async_trait::async_trait;
pub use http::*;
use openfood_types::{
    BatchItem, ErrorCode, Food, FoodProjection, Gtin, LanguageFallback, SdkError, SearchFilters,
};
use serde::{Deserialize, Serialize};
pub use tokio_util::sync::CancellationToken;

/// Shared provider ownership on native targets.
#[cfg(not(target_arch = "wasm32"))]
pub type ProviderRef = std::sync::Arc<dyn FoodProvider>;

/// Local provider ownership in browser WebAssembly.
#[cfg(target_arch = "wasm32")]
pub type ProviderRef = std::rc::Rc<dyn FoodProvider>;

#[doc(hidden)]
#[cfg(not(target_arch = "wasm32"))]
pub trait ProviderPlatform: Send + Sync {}

#[cfg(not(target_arch = "wasm32"))]
impl<T: Send + Sync + ?Sized> ProviderPlatform for T {}

#[doc(hidden)]
#[cfg(target_arch = "wasm32")]
pub trait ProviderPlatform {}

#[cfg(target_arch = "wasm32")]
impl<T: ?Sized> ProviderPlatform for T {}

/// Reports how batch lookup is available to a consumer of this provider.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[non_exhaustive]
pub enum BatchSupport {
    Native,
    SdkEmulated,
    Unsupported,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct FilterCapabilities {
    pub brand: bool,
    pub category: bool,
    pub country: bool,
}

impl FilterCapabilities {
    /// Whether all specified search filters are supported.
    pub fn supports(&self, filters: &SearchFilters) -> bool {
        (filters.brand.is_none() || self.brand)
            && (filters.category.is_none() || self.category)
            && (filters.country.is_none() || self.country)
    }
}

/// Preferences a provider can apply to its data retrieval.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct LocalizationCapabilities {
    pub language: bool,
    pub country: bool,
}

/// Permissions granted by the provider's data access and retention terms.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ProviderRestrictions {
    pub allow_caching: bool,
    pub allow_raw_data: bool,
    pub allow_extensions: bool,
}

/// A maximum number of actual attempts in a provider-defined time window.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct RequestQuota {
    pub max_attempts: NonZeroU32,
    pub window: Duration,
}

/// Source limits for the access scope held by one provider registration.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ProviderLimits {
    pub max_cache_ttl: Option<Duration>,
    pub quota: Option<RequestQuota>,
    pub endpoint_quotas: BTreeMap<Cow<'static, str>, RequestQuota>,
    /// Hold off physical attempts when the source reports zero `X-RateLimit-Remaining`.
    pub remaining_quota_window: Option<Duration>,
    /// Calls using the shared transport are counted and retried at the actual HTTP attempt level.
    pub shared_http: bool,
}

/// Supported operations, upstream features, and provider-wide constraints.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ProviderCapabilities {
    pub text_search: bool,
    pub barcode_lookup: bool,
    pub id_lookup: bool,
    /// The provider handles an actual batch itself. The SDK can emulate batches through ID lookup.
    pub batch_lookup: bool,
    pub pagination: bool,
    /// The provider can reduce data retrieved upstream by requesting selected fields.
    pub upstream_field_selection: bool,
    pub filters: FilterCapabilities,
    pub localization: LocalizationCapabilities,
    pub max_page_size: Option<NonZeroU32>,
    pub max_batch_size: Option<NonZeroU32>,
    pub restrictions: ProviderRestrictions,
}

impl ProviderCapabilities {
    pub fn batch_support(&self) -> BatchSupport {
        if self.batch_lookup {
            BatchSupport::Native
        } else if self.id_lookup {
            BatchSupport::SdkEmulated
        } else {
            BatchSupport::Unsupported
        }
    }
}

/// Resolved request settings for this provider.
#[derive(Clone, Default)]
pub struct ProviderOptions {
    pub projection: FoodProjection,
    pub language: Option<String>,
    pub country: Option<String>,
    pub language_fallback: LanguageFallback,
    pub fallback_languages: Vec<String>,
    /// Observe this token when waiting on cancellable I/O or host callbacks.
    pub cancellation: CancellationToken,
    /// Shared HTTP facilities supplied by the client when available.
    pub transport: Option<HttpTransportRef>,
}

/// An opaque continuation token interpreted only by the provider that issued it.
#[derive(Clone, PartialEq, Eq, Hash)]
pub struct ProviderCursor(Box<str>);

impl ProviderCursor {
    pub fn new(value: impl Into<Box<str>>) -> Self {
        Self(value.into())
    }

    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl fmt::Debug for ProviderCursor {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str("ProviderCursor(<redacted>)")
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProviderSearchRequest {
    pub query: String,
    pub page_size: NonZeroU32,
    pub cursor: Option<ProviderCursor>,
    pub filters: SearchFilters,
}

/// One page of normalized records, with optional continuation and provider metadata.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct ProviderSearchPage {
    pub foods: Vec<Food>,
    /// An exact provider total, when available.
    pub total_count: Option<u64>,
    pub next_cursor: Option<ProviderCursor>,
    /// A failure from part of the work when a successful outcome can still be returned.
    pub partial_error: Option<SdkError>,
}

/// Matches found during barcode verification, even if a later request fails.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct ProviderBarcodeResult {
    pub foods: Vec<Food>,
    pub partial_error: Option<SdkError>,
}

/// Asynchronous retrieval of normalized records for one provider.
///
/// Implement with `#[async_trait]` on native targets and `#[async_trait(?Send)]`
/// on WebAssembly. Native providers and their futures support concurrent use.
/// Browser providers can retain local state. Providers report the operations they
/// implement through `capabilities` and preserve their source record identities.
#[cfg_attr(not(target_arch = "wasm32"), async_trait)]
#[cfg_attr(target_arch = "wasm32", async_trait(?Send))]
pub trait FoodProvider: ProviderPlatform {
    /// The stable ID used to register this provider and identify its records.
    fn id(&self) -> &str;

    fn capabilities(&self) -> ProviderCapabilities;

    fn limits(&self) -> ProviderLimits {
        ProviderLimits::default()
    }

    async fn search(
        &self,
        _request: &ProviderSearchRequest,
        _options: &ProviderOptions,
    ) -> Result<ProviderSearchPage, SdkError> {
        Err(SdkError::new(ErrorCode::UnsupportedOperation))
    }

    /// An empty result without an error is a successful barcode lookup with no matches.
    async fn get_by_barcode(
        &self,
        _gtin: &Gtin,
        _options: &ProviderOptions,
    ) -> Result<ProviderBarcodeResult, SdkError> {
        Err(SdkError::new(ErrorCode::UnsupportedOperation))
    }

    /// `None` is a successful ID lookup with no match.
    async fn get_by_id(
        &self,
        _external_id: &str,
        _options: &ProviderOptions,
    ) -> Result<Option<Food>, SdkError> {
        Err(SdkError::new(ErrorCode::UnsupportedOperation))
    }

    /// Return one outcome per requested ID in the original input order, including duplicates.
    async fn get_batch(
        &self,
        _external_ids: &[String],
        _options: &ProviderOptions,
    ) -> Result<Vec<BatchItem>, SdkError> {
        Err(SdkError::new(ErrorCode::UnsupportedOperation))
    }
}
