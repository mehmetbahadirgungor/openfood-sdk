use std::num::NonZeroU32;

#[cfg(target_arch = "wasm32")]
use std::rc::Rc as Shared;
#[cfg(not(target_arch = "wasm32"))]
use std::sync::Arc as Shared;

use flutter_rust_bridge::{BaseAsyncRuntime, DartFnFuture};
use futures::channel::oneshot;
use openfood::{
    BatchItem, Food, FoodField, FoodProvider, Gtin, LanguageFallback, ProviderCapabilities,
    ProviderInfo, ProviderRef, ProviderStatus, SdkError, SearchFilters, async_trait,
    provider::{
        FilterCapabilities, LocalizationCapabilities, ProviderBarcodeResult, ProviderCursor,
        ProviderLimits, ProviderOptions, ProviderRestrictions, ProviderSearchPage,
        ProviderSearchRequest,
    },
};
use serde::{Deserialize, Serialize, de::DeserializeOwned};

use crate::{
    api::{
        BridgeCancellation, BridgeProviderInfo, BridgeProviderOperation, BridgeProviderRequest,
        BridgeProviderResponse, BridgeProviderStatus,
    },
    frb_generated::FLUTTER_RUST_BRIDGE_HANDLER,
    wire::{decode, encode, invalid_request, parse_error},
};

const STANDARD_FIELDS: [FoodField; 14] = [
    FoodField::Brands,
    FoodField::Description,
    FoodField::Manufacturer,
    FoodField::FoodType,
    FoodField::Categories,
    FoodField::Tags,
    FoodField::Nutrition,
    FoodField::Servings,
    FoodField::Ingredients,
    FoodField::Allergens,
    FoodField::Additives,
    FoodField::Media,
    FoodField::Packaging,
    FoodField::Localization,
];

#[derive(Default, Serialize, Deserialize)]
#[serde(default)]
struct WireCapabilities {
    text_search: bool,
    barcode_lookup: bool,
    id_lookup: bool,
    batch_lookup: bool,
    pagination: bool,
    upstream_field_selection: bool,
    filters: WireFilters,
    localization: WireLocalization,
    max_page_size: Option<NonZeroU32>,
    max_batch_size: Option<NonZeroU32>,
    restrictions: WireRestrictions,
}

#[derive(Default, Serialize, Deserialize)]
#[serde(default)]
struct WireFilters {
    brand: bool,
    category: bool,
    country: bool,
}

#[derive(Default, Serialize, Deserialize)]
#[serde(default)]
struct WireLocalization {
    language: bool,
    country: bool,
}

#[derive(Default, Serialize, Deserialize)]
#[serde(default)]
struct WireRestrictions {
    allow_caching: bool,
    allow_raw_data: bool,
    allow_extensions: bool,
}

pub(crate) fn provider_capabilities(json: &str) -> Result<ProviderCapabilities, SdkError> {
    let wire: WireCapabilities = decode(json).map_err(invalid_request)?;
    Ok(ProviderCapabilities {
        text_search: wire.text_search,
        barcode_lookup: wire.barcode_lookup,
        id_lookup: wire.id_lookup,
        batch_lookup: wire.batch_lookup,
        pagination: wire.pagination,
        upstream_field_selection: wire.upstream_field_selection,
        filters: FilterCapabilities {
            brand: wire.filters.brand,
            category: wire.filters.category,
            country: wire.filters.country,
        },
        localization: LocalizationCapabilities {
            language: wire.localization.language,
            country: wire.localization.country,
        },
        max_page_size: wire.max_page_size,
        max_batch_size: wire.max_batch_size,
        restrictions: ProviderRestrictions {
            allow_caching: wire.restrictions.allow_caching,
            allow_raw_data: wire.restrictions.allow_raw_data,
            allow_extensions: wire.restrictions.allow_extensions,
        },
    })
}

pub(crate) fn provider_info(info: ProviderInfo) -> Result<BridgeProviderInfo, SdkError> {
    let capabilities = info.capabilities;
    let capabilities_json = encode(&WireCapabilities {
        text_search: capabilities.text_search,
        barcode_lookup: capabilities.barcode_lookup,
        id_lookup: capabilities.id_lookup,
        batch_lookup: capabilities.batch_lookup,
        pagination: capabilities.pagination,
        upstream_field_selection: capabilities.upstream_field_selection,
        filters: WireFilters {
            brand: capabilities.filters.brand,
            category: capabilities.filters.category,
            country: capabilities.filters.country,
        },
        localization: WireLocalization {
            language: capabilities.localization.language,
            country: capabilities.localization.country,
        },
        max_page_size: capabilities.max_page_size,
        max_batch_size: capabilities.max_batch_size,
        restrictions: WireRestrictions {
            allow_caching: capabilities.restrictions.allow_caching,
            allow_raw_data: capabilities.restrictions.allow_raw_data,
            allow_extensions: capabilities.restrictions.allow_extensions,
        },
    })?;
    Ok(BridgeProviderInfo {
        id: info.id,
        enabled: info.enabled,
        priority: info.priority,
        capabilities_json,
        status: match info.status {
            ProviderStatus::Unknown => BridgeProviderStatus::Unknown,
            ProviderStatus::Available => BridgeProviderStatus::Available,
            ProviderStatus::Unavailable => BridgeProviderStatus::Unavailable,
            ProviderStatus::RateLimited => BridgeProviderStatus::RateLimited,
        },
    })
}

#[derive(Serialize)]
struct WireProviderOptions<'a> {
    fields: Vec<FoodField>,
    nutrients: Option<Vec<&'a str>>,
    include_extensions: bool,
    include_raw_data: bool,
    language: Option<&'a str>,
    country: Option<&'a str>,
    language_fallback: LanguageFallback,
    fallback_languages: &'a [String],
}

impl<'a> From<&'a ProviderOptions> for WireProviderOptions<'a> {
    fn from(options: &'a ProviderOptions) -> Self {
        let projection = &options.projection;
        Self {
            fields: STANDARD_FIELDS
                .into_iter()
                .filter(|&field| projection.includes(field))
                .collect(),
            nutrients: projection
                .nutrients()
                .map(|nutrients| nutrients.iter().map(|id| id.as_str()).collect()),
            include_extensions: projection.includes_extensions(),
            include_raw_data: projection.includes_raw_data(),
            language: options.language.as_deref(),
            country: options.country.as_deref(),
            language_fallback: options.language_fallback,
            fallback_languages: &options.fallback_languages,
        }
    }
}

#[derive(Deserialize)]
struct WireSearchPage {
    foods: Vec<Food>,
    total_count: Option<u64>,
    next_cursor: Option<String>,
    partial_error: Option<SdkError>,
}

#[derive(Deserialize)]
struct WireBarcodeResult {
    foods: Vec<Food>,
    partial_error: Option<SdkError>,
}

impl BridgeProviderRequest {
    fn for_operation(
        operation: BridgeProviderOperation,
        options: &ProviderOptions,
    ) -> Result<Self, SdkError> {
        Ok(Self {
            operation,
            query: None,
            page_size: None,
            cursor: None,
            barcode: None,
            external_ids: Vec::new(),
            filters_json: None,
            options_json: encode(&WireProviderOptions::from(options))?,
        })
    }
}

type DartCallback = dyn Fn(BridgeProviderRequest, BridgeCancellation) -> DartFnFuture<BridgeProviderResponse>
    + Send
    + Sync;

pub(crate) struct DartProvider {
    id: String,
    capabilities: ProviderCapabilities,
    limits: ProviderLimits,
    callback: Box<DartCallback>,
}

impl DartProvider {
    pub(crate) fn into_provider(
        id: String,
        capabilities: ProviderCapabilities,
        limits: ProviderLimits,
        callback: impl Fn(
            BridgeProviderRequest,
            BridgeCancellation,
        ) -> DartFnFuture<BridgeProviderResponse>
        + Send
        + Sync
        + 'static,
    ) -> ProviderRef {
        Shared::new(Self {
            id,
            capabilities,
            limits,
            callback: Box::new(callback),
        })
    }

    async fn call<T: DeserializeOwned>(
        &self,
        request: BridgeProviderRequest,
        options: &ProviderOptions,
    ) -> Result<T, SdkError> {
        let response = (self.callback)(
            request,
            BridgeCancellation {
                token: options.cancellation.child_token(),
            },
        );
        let (deliver, result) = oneshot::channel();
        let drain = async move {
            // FRB logs the raw reply if its receiver has been dropped. Keep that receiver live
            // until Dart replies, and silently discard it if the SDK operation has ended.
            let _ = deliver.send(response.await);
        };
        let runtime = FLUTTER_RUST_BRIDGE_HANDLER.async_runtime();
        #[cfg(not(target_arch = "wasm32"))]
        drop(runtime.spawn(drain));
        #[cfg(target_arch = "wasm32")]
        runtime.spawn(drain);
        let response = result.await.map_err(parse_error)?;
        match (response.payload_json, response.error) {
            (Some(payload), None) => decode(&payload),
            (None, Some(error)) => Err(error.into()),
            _ => Err(parse_error(())),
        }
    }
}

#[cfg_attr(not(target_arch = "wasm32"), async_trait)]
#[cfg_attr(target_arch = "wasm32", async_trait(?Send))]
impl FoodProvider for DartProvider {
    fn id(&self) -> &str {
        &self.id
    }

    fn capabilities(&self) -> ProviderCapabilities {
        self.capabilities
    }

    fn limits(&self) -> ProviderLimits {
        self.limits.clone()
    }

    async fn search(
        &self,
        request: &ProviderSearchRequest,
        options: &ProviderOptions,
    ) -> Result<ProviderSearchPage, SdkError> {
        let wire = BridgeProviderRequest {
            query: Some(request.query.clone()),
            page_size: Some(request.page_size.get()),
            cursor: request
                .cursor
                .as_ref()
                .map(|cursor| cursor.as_str().to_owned()),
            filters_json: search_filters(&request.filters)?,
            ..BridgeProviderRequest::for_operation(BridgeProviderOperation::Search, options)?
        };
        let result: WireSearchPage = self.call(wire, options).await?;
        Ok(ProviderSearchPage {
            foods: result.foods,
            total_count: result.total_count,
            next_cursor: result.next_cursor.map(ProviderCursor::new),
            partial_error: result.partial_error,
        })
    }

    async fn get_by_barcode(
        &self,
        gtin: &Gtin,
        options: &ProviderOptions,
    ) -> Result<ProviderBarcodeResult, SdkError> {
        let wire = BridgeProviderRequest {
            barcode: Some(gtin.as_str().to_owned()),
            ..BridgeProviderRequest::for_operation(BridgeProviderOperation::Barcode, options)?
        };
        let result: WireBarcodeResult = self.call(wire, options).await?;
        Ok(ProviderBarcodeResult {
            foods: result.foods,
            partial_error: result.partial_error,
        })
    }

    async fn get_by_id(
        &self,
        external_id: &str,
        options: &ProviderOptions,
    ) -> Result<Option<Food>, SdkError> {
        let wire = BridgeProviderRequest {
            external_ids: vec![external_id.to_owned()],
            ..BridgeProviderRequest::for_operation(BridgeProviderOperation::Id, options)?
        };
        self.call(wire, options).await
    }

    async fn get_batch(
        &self,
        external_ids: &[String],
        options: &ProviderOptions,
    ) -> Result<Vec<BatchItem>, SdkError> {
        let wire = BridgeProviderRequest {
            external_ids: external_ids.to_vec(),
            ..BridgeProviderRequest::for_operation(BridgeProviderOperation::Batch, options)?
        };
        self.call(wire, options).await
    }
}

fn search_filters(filters: &SearchFilters) -> Result<Option<String>, SdkError> {
    if filters == &SearchFilters::default() {
        return Ok(None);
    }
    Ok(Some(encode(filters)?))
}
