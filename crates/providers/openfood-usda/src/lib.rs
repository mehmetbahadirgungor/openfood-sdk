//! USDA FoodData Central provider for the OpenFood SDK.
//!
//! Native clients can use `UsdaProvider::new` with a FoodData Central API key.
//! Browser clients can use [`UsdaProvider::with_proxy`] with an HTTPS endpoint
//! they operate. The endpoint must implement the FoodData Central v1 routes.
//!
//! Barcode lookups search Branded Foods, verify normalized GTINs, and stop
//! after three upstream pages. Search and batch retrieval preserve partial
//! results without issuing automatic detail requests.

#![forbid(unsafe_code)]

mod model;

use std::{
    collections::{HashMap, HashSet},
    fmt,
    num::{NonZeroU32, NonZeroU64},
    time::Duration,
};

use http::{HeaderMap, HeaderName, HeaderValue, Method, StatusCode};
use openfood_provider::{
    FoodProvider, HttpRequest, HttpResponse, ProviderBarcodeResult, ProviderCapabilities,
    ProviderCursor, ProviderLimits, ProviderOptions, ProviderRestrictions, ProviderSearchPage,
    ProviderSearchRequest, RequestQuota, async_trait,
};
use openfood_types::{BatchItem, BatchItemOutcome, ErrorCode, Food, Gtin, SdkError};
use serde::{Deserialize, Serialize};
use serde_json::value::RawValue;
use url::Url;

use model::{ResponseContext, SourceFood};

const ID: &str = "usda";
const OFFICIAL_HOST: &str = "api.nal.usda.gov";
const QUOTA_SCOPE: &str = "fdc";
const MAX_PAGE_SIZE: NonZeroU32 = NonZeroU32::new(200).unwrap();
const MAX_BATCH_SIZE: NonZeroU32 = NonZeroU32::new(20).unwrap();
const BARCODE_PAGE_SIZE: NonZeroU32 = NonZeroU32::new(50).unwrap();
const MAX_BARCODE_PAGES: u32 = 3;
const DATA_TYPES: &[&str] = &["Foundation", "SR Legacy", "Branded", "Survey (FNDDS)"];

/// A FoodData Central provider using the client-supplied shared HTTPS transport.
pub struct UsdaProvider {
    base_url: Url,
    api_key: Option<HeaderValue>,
}

impl fmt::Debug for UsdaProvider {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter
            .debug_struct("UsdaProvider")
            .finish_non_exhaustive()
    }
}

impl UsdaProvider {
    /// Direct access to USDA's official endpoint with a native API key.
    #[cfg(not(target_arch = "wasm32"))]
    pub fn new(api_key: impl Into<Box<str>>) -> Result<Self, SdkError> {
        let api_key = api_key.into();
        if api_key.is_empty()
            || api_key.trim() != api_key.as_ref()
            || api_key.chars().any(char::is_control)
        {
            return Err(SdkError::new(ErrorCode::Authentication));
        }
        let mut header = HeaderValue::from_str(&api_key)
            .map_err(|_| SdkError::new(ErrorCode::Authentication))?;
        header.set_sensitive(true);
        let base_url = Url::parse("https://api.nal.usda.gov/fdc/v1").map_err(invalid_request)?;
        Ok(Self {
            base_url,
            api_key: Some(header),
        })
    }

    /// Use a consumer-operated HTTPS endpoint that implements the FDC v1 routes.
    /// The endpoint must provide any credentials at its own upstream boundary.
    pub fn with_proxy(base_url: &str) -> Result<Self, SdkError> {
        let base_url = Url::parse(base_url).map_err(invalid_request)?;
        if base_url.query().is_some()
            || base_url.host_str().is_some_and(|host| {
                host.trim_end_matches('.')
                    .eq_ignore_ascii_case(OFFICIAL_HOST)
            })
        {
            return Err(SdkError::new(ErrorCode::InvalidRequest));
        }
        HttpRequest::new(Method::GET, base_url.clone())?;
        Ok(Self {
            base_url,
            api_key: None,
        })
    }

    fn request(&self, method: Method, path: &[&str]) -> Result<HttpRequest, SdkError> {
        let mut url = self.base_url.clone();
        url.path_segments_mut()
            .map_err(invalid_request)?
            .pop_if_empty()
            .extend(path);
        let mut request = HttpRequest::new(method, url)?.with_quota_scope(QUOTA_SCOPE);
        if let Some(key) = &self.api_key {
            request = request.with_headers(HeaderMap::from_iter([(
                HeaderName::from_static("x-api-key"),
                key.clone(),
            )]));
        }
        Ok(request)
    }

    async fn send(
        &self,
        request: HttpRequest,
        options: &ProviderOptions,
    ) -> Result<HttpResponse, SdkError> {
        if options.cancellation.is_cancelled() {
            return Err(SdkError::new(ErrorCode::Cancelled));
        }
        let transport = options
            .transport
            .as_ref()
            .ok_or_else(|| SdkError::new(ErrorCode::UnsupportedOperation))?;
        let response = transport.send(request, &options.cancellation).await?;
        if options.cancellation.is_cancelled() {
            return Err(SdkError::new(ErrorCode::Cancelled));
        }
        Ok(response)
    }

    async fn search_source(
        &self,
        query: &str,
        data_types: &[&str],
        page_size: NonZeroU32,
        page_number: NonZeroU32,
        options: &ProviderOptions,
    ) -> Result<HttpResponse, SdkError> {
        let request = self
            .request(Method::POST, &["foods", "search"])?
            .with_json_body(&SearchBody {
                query,
                data_types,
                page_size,
                page_number,
            })?
            .with_read_retry();
        let response = self.send(request, options).await?;
        successful(&response)?;
        Ok(response)
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct SearchBody<'a> {
    query: &'a str,
    #[serde(rename = "dataType")]
    data_types: &'a [&'a str],
    page_size: NonZeroU32,
    page_number: NonZeroU32,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct SearchEnvelope<'a> {
    #[serde(borrow)]
    foods: Vec<&'a RawValue>,
    total_hits: Option<u64>,
    total_pages: Option<u32>,
    current_page: Option<u32>,
}

impl SearchEnvelope<'_> {
    fn next_page(
        &self,
        page: NonZeroU32,
        page_size: NonZeroU32,
    ) -> Result<Option<NonZeroU32>, SdkError> {
        if self.current_page.is_some_and(|current| {
            current != page.get() && !(current == 0 && self.foods.is_empty())
        }) {
            return Err(SdkError::new(ErrorCode::Parse));
        }
        let pages = self.total_pages.map(u64::from).or_else(|| {
            self.total_hits
                .map(|hits| hits.div_ceil(u64::from(page_size.get())))
        });
        if pages.is_some_and(|pages| u64::from(page.get()) < pages) {
            return page
                .get()
                .checked_add(1)
                .and_then(NonZeroU32::new)
                .map(Some)
                .ok_or_else(|| SdkError::new(ErrorCode::Parse));
        }
        Ok(None)
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct BatchBody<'a> {
    fdc_ids: &'a [NonZeroU64],
}

fn invalid_request(_: impl fmt::Debug) -> SdkError {
    SdkError::new(ErrorCode::InvalidRequest)
}

fn decode<'a, T: Deserialize<'a>>(bytes: &'a [u8]) -> Result<T, SdkError> {
    serde_json::from_slice(bytes).map_err(|_| SdkError::new(ErrorCode::Parse))
}

fn successful(response: &HttpResponse) -> Result<(), SdkError> {
    response.status_error().map_or(Ok(()), Err)
}

fn external_id(text: &str) -> Option<NonZeroU64> {
    if text.starts_with('0') || !text.bytes().all(|byte| byte.is_ascii_digit()) {
        return None;
    }
    text.parse().ok()
}

fn barcode_query(gtin: &Gtin) -> String {
    let normalized = gtin.as_str();
    // USDA search treats space-separated terms as alternatives. Search every equivalent spelling.
    [8, 12, 13, 14]
        .into_iter()
        .filter_map(|length| {
            let (padding, digits) = normalized.split_at(14 - length);
            padding.bytes().all(|byte| byte == b'0').then_some(digits)
        })
        .collect::<Vec<_>>()
        .join(" ")
}

#[cfg_attr(not(target_arch = "wasm32"), async_trait)]
#[cfg_attr(target_arch = "wasm32", async_trait(?Send))]
impl FoodProvider for UsdaProvider {
    fn id(&self) -> &str {
        ID
    }

    fn capabilities(&self) -> ProviderCapabilities {
        ProviderCapabilities {
            text_search: true,
            barcode_lookup: true,
            id_lookup: true,
            batch_lookup: true,
            pagination: true,
            max_page_size: Some(MAX_PAGE_SIZE),
            max_batch_size: Some(MAX_BATCH_SIZE),
            restrictions: ProviderRestrictions {
                allow_caching: true,
                allow_raw_data: true,
                allow_extensions: true,
            },
            ..ProviderCapabilities::default()
        }
    }

    fn limits(&self) -> ProviderLimits {
        let demo = self
            .api_key
            .as_ref()
            .is_some_and(|key| key.as_bytes() == b"DEMO_KEY");
        let mut limits = ProviderLimits {
            shared_http: true,
            quota: Some(RequestQuota {
                max_attempts: NonZeroU32::new(if demo { 30 } else { 1_000 }).unwrap(),
                window: Duration::from_secs(3_600),
            }),
            remaining_quota_window: Some(Duration::from_secs(3_600)),
            ..ProviderLimits::default()
        };
        if demo {
            limits.endpoint_quotas.insert(
                QUOTA_SCOPE.into(),
                RequestQuota {
                    max_attempts: NonZeroU32::new(50).unwrap(),
                    window: Duration::from_secs(86_400),
                },
            );
        }
        limits
    }

    async fn search(
        &self,
        request: &ProviderSearchRequest,
        options: &ProviderOptions,
    ) -> Result<ProviderSearchPage, SdkError> {
        if request.query.trim().is_empty() {
            return Err(SdkError::new(ErrorCode::InvalidRequest));
        }
        if !self.capabilities().filters.supports(&request.filters) {
            return Err(SdkError::new(ErrorCode::UnsupportedOperation));
        }
        let page = request
            .cursor
            .as_ref()
            .map_or(Ok(NonZeroU32::MIN), |cursor| {
                cursor.as_str().parse().map_err(invalid_request)
            })?;
        let page_size = request.page_size.min(MAX_PAGE_SIZE);
        let response = self
            .search_source(&request.query, DATA_TYPES, page_size, page, options)
            .await?;
        let envelope: SearchEnvelope = decode(response.body())?;
        let next_cursor = envelope
            .next_page(page, page_size)?
            .map(|page| ProviderCursor::new(page.to_string()));
        let context = ResponseContext::new(response.body(), &options.projection)?;
        let mut foods = Vec::new();
        let mut partial_error = None;
        for record in envelope.foods {
            match decode::<SourceFood>(record.get().as_bytes())
                .and_then(|record| record.normalize(&context))
            {
                Ok(food) => foods.push(food),
                Err(error) => {
                    partial_error.get_or_insert(error);
                }
            }
        }
        if foods.is_empty()
            && let Some(error) = partial_error
        {
            return Err(error);
        }
        Ok(ProviderSearchPage {
            foods,
            total_count: envelope.total_hits,
            next_cursor,
            partial_error,
        })
    }

    async fn get_by_barcode(
        &self,
        gtin: &Gtin,
        options: &ProviderOptions,
    ) -> Result<ProviderBarcodeResult, SdkError> {
        let query = barcode_query(gtin);
        let mut page = NonZeroU32::MIN;
        let mut result = ProviderBarcodeResult::default();
        let mut seen = HashSet::new();
        let outcome = async {
            loop {
                let response = self
                    .search_source(&query, &["Branded"], BARCODE_PAGE_SIZE, page, options)
                    .await?;
                let envelope: SearchEnvelope = decode(response.body())?;
                let next = envelope.next_page(page, BARCODE_PAGE_SIZE)?;
                let context = ResponseContext::new(response.body(), &options.projection)?;
                for record in envelope.foods {
                    match decode::<SourceFood>(record.get().as_bytes()) {
                        Ok(record) if record.gtin().as_ref() == Some(gtin) => {
                            let id = record.fdc_id;
                            match record.normalize(&context) {
                                Ok(food) if seen.insert(id) => result.foods.push(food),
                                Err(error) => {
                                    result.partial_error.get_or_insert(error);
                                }
                                _ => {}
                            }
                        }
                        Ok(_) => {}
                        Err(error) => {
                            result.partial_error.get_or_insert(error);
                        }
                    }
                }
                let Some(next) = next else {
                    return Ok(());
                };
                if page.get() >= MAX_BARCODE_PAGES {
                    // Exhaustive lookup beyond the bounded search window is unavailable.
                    return Err(SdkError::new(ErrorCode::UnsupportedOperation));
                }
                page = next;
            }
        }
        .await;
        if let Err(error) = outcome {
            if matches!(error.code(), ErrorCode::Cancelled | ErrorCode::ClientClosed) {
                return Err(error);
            }
            result.partial_error = Some(error);
        }
        if result.foods.is_empty()
            && let Some(error) = result.partial_error
        {
            return Err(error);
        }
        Ok(result)
    }

    async fn get_by_id(
        &self,
        id: &str,
        options: &ProviderOptions,
    ) -> Result<Option<Food>, SdkError> {
        let expected = external_id(id).ok_or_else(|| SdkError::new(ErrorCode::InvalidRequest))?;
        let response = self
            .send(self.request(Method::GET, &["food", id])?, options)
            .await?;
        if response.status() == StatusCode::NOT_FOUND {
            return Ok(None);
        }
        successful(&response)?;
        let record: SourceFood = decode(response.body())?;
        if record.fdc_id != expected {
            return Err(SdkError::new(ErrorCode::Parse));
        }
        let context = ResponseContext::new(response.body(), &options.projection)?;
        record.normalize(&context).map(Some)
    }

    async fn get_batch(
        &self,
        ids: &[String],
        options: &ProviderOptions,
    ) -> Result<Vec<BatchItem>, SdkError> {
        if ids.len() > MAX_BATCH_SIZE.get() as usize {
            return Err(SdkError::new(ErrorCode::InvalidRequest));
        }
        let mut seen = HashSet::new();
        let valid: Vec<_> = ids
            .iter()
            .filter_map(|id| external_id(id))
            .filter(|id| seen.insert(*id))
            .collect();
        let mut outcomes = HashMap::new();
        let mut unattributed_error = false;
        if !valid.is_empty() {
            let request = self
                .request(Method::POST, &["foods"])?
                .with_json_body(&BatchBody { fdc_ids: &valid })?
                .with_read_retry();
            let response = self.send(request, options).await?;
            successful(&response)?;
            let records: Vec<&RawValue> = decode(response.body())?;
            let context = ResponseContext::new(response.body(), &options.projection)?;
            for record in records {
                let bytes = record.get().as_bytes();
                let Ok(id) = decode::<model::SourceIdentity>(bytes) else {
                    unattributed_error = true;
                    continue;
                };
                if !seen.contains(&id.fdc_id) {
                    unattributed_error = true;
                    continue;
                }
                outcomes
                    .entry(id.fdc_id)
                    .and_modify(|item| *item = failed(ErrorCode::Parse))
                    .or_insert_with(|| {
                        decode::<SourceFood>(bytes)
                            .and_then(|item| item.normalize(&context))
                            .map_or_else(
                                |error| BatchItemOutcome::Failed { error },
                                |food| BatchItemOutcome::Found {
                                    food: Box::new(food),
                                },
                            )
                    });
            }
        }
        Ok(ids
            .iter()
            .map(|id| {
                let outcome = external_id(id).map_or_else(
                    || failed(ErrorCode::InvalidRequest),
                    |value| {
                        outcomes.get(&value).cloned().unwrap_or_else(|| {
                            if unattributed_error {
                                failed(ErrorCode::Parse)
                            } else {
                                BatchItemOutcome::NotFound
                            }
                        })
                    },
                );
                BatchItem::new(id, outcome)
            })
            .collect())
    }
}

fn failed(code: ErrorCode) -> BatchItemOutcome {
    BatchItemOutcome::Failed {
        error: SdkError::new(code),
    }
}
