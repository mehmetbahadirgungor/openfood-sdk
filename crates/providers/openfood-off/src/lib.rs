//! Open Food Facts retrieval through the OpenFood SDK provider contract.

#![forbid(unsafe_code)]

mod model;
mod nutrition;

use std::{collections::BTreeMap, num::NonZeroU32, time::Duration};

use http::{HeaderMap, HeaderValue, Method, StatusCode, header};
use openfood_provider::{
    FilterCapabilities, FoodProvider, HttpRequest, HttpResponse, LocalizationCapabilities,
    ProviderBarcodeResult, ProviderCapabilities, ProviderCursor, ProviderLimits, ProviderOptions,
    ProviderRestrictions, ProviderSearchPage, ProviderSearchRequest, RequestQuota, async_trait,
};
use openfood_types::{
    ErrorCode, Food, FoodField, FoodProjection, Gtin, RawData, SdkError, Timestamp,
};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use url::Url;

const ID: &str = "off";
const PRODUCT: &str = "product";
const SEARCH: &str = "search";
const MAX_PAGE_SIZE: NonZeroU32 = NonZeroU32::new(20).unwrap();
const MAX_ENRICHMENT: usize = 4;
const PRODUCT_ORIGIN: &str = "https://world.openfoodfacts.org";
const SEARCH_ORIGIN: &str = "https://search.openfoodfacts.org";

/// Open Food Facts Product Opener and Search-a-licious provider.
#[derive(Clone)]
pub struct OpenFoodFacts {
    product_base: Url,
    search_base: Url,
    user_agent: HeaderValue,
}

impl OpenFoodFacts {
    /// Identify the application with `application/version (contact or URL)`.
    /// Browser hosts use the browser-managed User-Agent.
    pub fn new(user_agent: &str) -> Result<Self, SdkError> {
        Self::with_endpoints(user_agent, PRODUCT_ORIGIN, SEARCH_ORIGIN)
    }

    /// Use HTTPS bases that implement the same Product Opener and Search-a-licious APIs.
    pub fn with_endpoints(
        user_agent: &str,
        product_base: &str,
        search_base: &str,
    ) -> Result<Self, SdkError> {
        let user_agent = HeaderValue::from_str(user_agent)
            .ok()
            .filter(|value| !value.as_bytes().iter().all(u8::is_ascii_whitespace))
            .ok_or_else(invalid)?;
        Ok(Self {
            product_base: endpoint(product_base)?,
            search_base: endpoint(search_base)?,
            user_agent,
        })
    }

    async fn detail(
        &self,
        code: &str,
        options: &ProviderOptions,
    ) -> Result<Option<Food>, SdkError> {
        if !valid_code(code) {
            return Err(invalid());
        }
        let mut url = append_path(&self.product_base, &["api", "v3.6", "product", code]);
        {
            let mut parameters = url.query_pairs_mut();
            if !(options.projection.includes_raw_data()
                || options.projection.includes_extensions()
                || (options.projection.includes(FoodField::Localization)
                    && options.language.is_none()))
            {
                parameters.append_pair("fields", &model::detail_fields(options));
            }
            if let Some(language) = options.language.as_deref().and_then(locale_code) {
                parameters.append_pair("lc", &language);
            }
            if let Some(country) = options.country.as_deref().and_then(locale_code) {
                parameters.append_pair("cc", &country);
            }
        }
        let request = self.request(Method::GET, url, PRODUCT)?;
        let response = send(request, options).await?;
        if response.status() == StatusCode::NOT_FOUND {
            return Ok(None);
        }
        response.status_error().map_or(Ok(()), Err)?;
        let envelope: DetailEnvelope = response.json()?;
        if envelope.status == Some(Value::from(0))
            || envelope.result.id.as_deref() == Some("product_not_found")
        {
            return Ok(None);
        }
        if envelope.status.as_ref().and_then(Value::as_str) == Some("failure") {
            return Err(parse());
        }
        let product = envelope.product.ok_or_else(parse)?;
        let food = model::normalize(
            &product,
            model::Source::Detail,
            options,
            raw(&response, &options.projection)?,
            retrieved_at()?,
        )?;
        Ok(Some(food))
    }

    fn request(
        &self,
        method: Method,
        url: Url,
        scope: &'static str,
    ) -> Result<HttpRequest, SdkError> {
        let mut headers =
            HeaderMap::from_iter([(header::ACCEPT, HeaderValue::from_static("application/json"))]);
        if !cfg!(target_arch = "wasm32") {
            headers.insert(header::USER_AGENT, self.user_agent.clone());
        }
        Ok(HttpRequest::new(method, url)?
            .with_headers(headers)
            .with_quota_scope(scope))
    }
}

#[cfg_attr(not(target_arch = "wasm32"), async_trait)]
#[cfg_attr(target_arch = "wasm32", async_trait(?Send))]
impl FoodProvider for OpenFoodFacts {
    fn id(&self) -> &str {
        ID
    }

    fn capabilities(&self) -> ProviderCapabilities {
        ProviderCapabilities {
            text_search: true,
            barcode_lookup: true,
            id_lookup: true,
            pagination: true,
            upstream_field_selection: true,
            filters: FilterCapabilities {
                brand: true,
                category: true,
                country: true,
            },
            localization: LocalizationCapabilities {
                language: true,
                country: true,
            },
            max_page_size: Some(MAX_PAGE_SIZE),
            restrictions: ProviderRestrictions {
                allow_caching: true,
                allow_raw_data: true,
                allow_extensions: true,
            },
            ..ProviderCapabilities::default()
        }
    }

    fn limits(&self) -> ProviderLimits {
        let quota = |attempts| RequestQuota {
            max_attempts: NonZeroU32::new(attempts).unwrap(),
            window: Duration::from_secs(60),
        };
        ProviderLimits {
            endpoint_quotas: BTreeMap::from([
                (PRODUCT.into(), quota(15)),
                (SEARCH.into(), quota(10)),
            ]),
            shared_http: true,
            ..ProviderLimits::default()
        }
    }

    async fn search(
        &self,
        request: &ProviderSearchRequest,
        options: &ProviderOptions,
    ) -> Result<ProviderSearchPage, SdkError> {
        let page = page_number(request)?;
        let needs_detail = model::needs_detail(options);
        let mut size = request.page_size.min(MAX_PAGE_SIZE).get();
        if needs_detail {
            size = size.min(MAX_ENRICHMENT as u32);
        }
        let q = search_query(request)?;
        let fields = (!options.projection.includes_raw_data()
            && !options.projection.includes_extensions())
        .then(|| model::search_fields(options));
        let langs: Vec<_> = options
            .language
            .iter()
            .chain(&options.fallback_languages)
            .filter_map(|language| locale_code(language))
            .collect();
        let request = self
            .request(
                Method::POST,
                append_path(&self.search_base, &["search"]),
                SEARCH,
            )?
            .with_json_body(&SearchBody {
                q,
                page,
                page_size: size,
                fields,
                langs,
            })?
            .with_read_retry();
        let response = send(request, options).await?;
        response.status_error().map_or(Ok(()), Err)?;
        let data: SearchEnvelope = response.json()?;
        if data.page.is_some_and(|actual| actual != page) || data.hits.len() > size as usize {
            return Err(parse());
        }
        let mut result = ProviderSearchPage {
            total_count: (data.is_count_exact && !data.timed_out)
                .then_some(data.count)
                .flatten(),
            next_cursor: page
                .checked_add(1)
                .filter(|_| page < data.page_count)
                .map(|next| ProviderCursor::new(next.to_string())),
            partial_error: data.timed_out.then(|| SdkError::new(ErrorCode::Timeout)),
            ..ProviderSearchPage::default()
        };
        let raw = raw(&response, &options.projection)?;
        let time = retrieved_at()?;
        let mut remaining = MAX_ENRICHMENT;
        for hit in &data.hits {
            if options.cancellation.is_cancelled() {
                return Err(SdkError::new(ErrorCode::Cancelled));
            }
            let mapped = model::normalize(hit, model::Source::Search, options, raw.clone(), time);
            let food = if needs_detail
                && remaining > 0
                && let Some(code) = model::text(&hit["code"])
            {
                remaining -= 1;
                match self.detail(code, options).await {
                    Ok(Some(detail)) if detail.identity().external_id() == code => Ok(detail),
                    Ok(_) => {
                        result.partial_error.get_or_insert_with(parse);
                        mapped
                    }
                    Err(error)
                        if matches!(
                            error.code(),
                            ErrorCode::Cancelled | ErrorCode::ClientClosed
                        ) =>
                    {
                        return Err(error);
                    }
                    Err(error) => {
                        result.partial_error.get_or_insert(error);
                        mapped
                    }
                }
            } else {
                mapped
            };
            match food {
                Ok(food) => result.foods.push(food),
                Err(error) => {
                    result.partial_error.get_or_insert(error);
                }
            }
        }
        if result.foods.is_empty()
            && let Some(error) = result.partial_error
        {
            return Err(error);
        }
        Ok(result)
    }

    async fn get_by_barcode(
        &self,
        gtin: &Gtin,
        options: &ProviderOptions,
    ) -> Result<ProviderBarcodeResult, SdkError> {
        if gtin.as_str().starts_with("0200") {
            return Ok(ProviderBarcodeResult::default());
        }
        let food = self.detail(gtin.as_str(), options).await?;
        if food.as_ref().is_some_and(|food| food.gtin() != Some(gtin)) {
            return Err(parse());
        }
        Ok(ProviderBarcodeResult {
            foods: food.into_iter().collect(),
            partial_error: None,
        })
    }

    async fn get_by_id(
        &self,
        external_id: &str,
        options: &ProviderOptions,
    ) -> Result<Option<Food>, SdkError> {
        let food = self.detail(external_id, options).await?;
        if food
            .as_ref()
            .is_some_and(|food| food.identity().external_id() != external_id)
        {
            return Err(parse());
        }
        Ok(food)
    }
}

#[derive(Serialize)]
struct SearchBody {
    q: String,
    page: u32,
    page_size: u32,
    #[serde(skip_serializing_if = "Option::is_none")]
    fields: Option<Vec<&'static str>>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    langs: Vec<String>,
}

#[derive(Deserialize)]
struct SearchEnvelope {
    hits: Vec<Value>,
    page: Option<u32>,
    page_count: u32,
    count: Option<u64>,
    #[serde(default)]
    is_count_exact: bool,
    #[serde(default)]
    timed_out: bool,
}

#[derive(Deserialize)]
struct DetailEnvelope {
    status: Option<Value>,
    #[serde(default)]
    result: DetailResult,
    product: Option<Value>,
}

#[derive(Default, Deserialize)]
struct DetailResult {
    id: Option<String>,
}

fn page_number(request: &ProviderSearchRequest) -> Result<u32, SdkError> {
    request.cursor.as_ref().map_or(Ok(1), |cursor| {
        cursor
            .as_str()
            .parse::<NonZeroU32>()
            .map(NonZeroU32::get)
            .map_err(|_| invalid())
    })
}

fn search_query(request: &ProviderSearchRequest) -> Result<String, SdkError> {
    if request.query.trim().is_empty() || request.query.chars().any(char::is_control) {
        return Err(invalid());
    }
    let mut query = String::new();
    for (field, filter) in [
        ("brands", request.filters.brand.as_deref()),
        ("categories", request.filters.category.as_deref()),
        ("countries", request.filters.country.as_deref()),
    ] {
        if let Some(filter) = filter {
            if filter.trim().is_empty() || filter.chars().any(char::is_control) {
                return Err(invalid());
            }
            query.push_str(field);
            query.push_str(":\"");
            for character in filter.chars() {
                if matches!(character, '\\' | '"') {
                    query.push('\\');
                }
                query.push(character);
            }
            query.push_str("\" ");
        }
    }
    for segment in request.query.split_inclusive(char::is_whitespace) {
        let trimmed = segment.trim_end_matches(char::is_whitespace);
        let ws = &segment[trimmed.len()..];
        if matches!(trimmed, "AND" | "OR" | "NOT") {
            query.push('"');
            query.push_str(trimmed);
            query.push('"');
        } else {
            for character in trimmed.chars() {
                if "+-!(){}[]^\"~*?:\\/|&<>".contains(character) {
                    query.push('\\');
                }
                query.push(character);
            }
        }
        query.push_str(ws);
    }
    Ok(query)
}

fn locale_code(code: &str) -> Option<String> {
    let primary = code.split('-').next()?;
    (primary.len() == 2 && primary.bytes().all(|byte| byte.is_ascii_alphabetic()))
        .then(|| primary.to_ascii_lowercase())
}

fn valid_code(code: &str) -> bool {
    !code.is_empty()
        && code.len() <= 128
        && code
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_'))
}

fn endpoint(input: &str) -> Result<Url, SdkError> {
    let url = Url::parse(input).map_err(|_| invalid())?;
    if url.query().is_some() {
        return Err(invalid());
    }
    HttpRequest::new(Method::GET, url.clone())?;
    Ok(url)
}

fn append_path(base: &Url, segments: &[&str]) -> Url {
    let mut url = base.clone();
    url.path_segments_mut()
        .expect("HTTPS URLs have paths")
        .pop_if_empty()
        .extend(segments);
    url
}

async fn send(request: HttpRequest, options: &ProviderOptions) -> Result<HttpResponse, SdkError> {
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

fn raw(response: &HttpResponse, projection: &FoodProjection) -> Result<Option<RawData>, SdkError> {
    if projection.includes_raw_data() {
        let body = std::str::from_utf8(response.body()).map_err(|_| parse())?;
        return Ok(Some(RawData::new(body)));
    }
    Ok(None)
}

#[cfg(not(target_arch = "wasm32"))]
fn retrieved_at() -> Result<Timestamp, SdkError> {
    Ok(Timestamp::now())
}

#[cfg(target_arch = "wasm32")]
fn retrieved_at() -> Result<Timestamp, SdkError> {
    Timestamp::from_millisecond(js_sys::Date::now() as i64).map_err(|_| parse())
}

fn invalid() -> SdkError {
    SdkError::new(ErrorCode::InvalidRequest)
}

fn parse() -> SdkError {
    SdkError::new(ErrorCode::Parse)
}
