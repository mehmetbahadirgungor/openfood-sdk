use std::{borrow::Cow, fmt, num::NonZeroUsize, time::Duration};

use http::{HeaderMap, HeaderValue, Method, StatusCode, header::CONTENT_TYPE};
use openfood_types::{ErrorCode, ErrorDetails, SdkError};
use serde::{Serialize, de::DeserializeOwned};
use url::Url;

use crate::{CancellationToken, ProviderPlatform};

#[cfg(not(target_arch = "wasm32"))]
pub type HttpTransportRef = std::sync::Arc<dyn HttpTransport>;
#[cfg(target_arch = "wasm32")]
pub type HttpTransportRef = std::rc::Rc<dyn HttpTransport>;

/// Executes one HTTPS attempt. Implementations must respect cancellation and response-size
/// limits, and must disable automatic redirects. This keeps headers, URL parameters, and bodies
/// at the destination chosen by the provider and keeps additional attempts visible to policy.
#[cfg_attr(not(target_arch = "wasm32"), async_trait::async_trait)]
#[cfg_attr(target_arch = "wasm32", async_trait::async_trait(?Send))]
pub trait HttpTransport: ProviderPlatform {
    async fn send(
        &self,
        request: HttpRequest,
        cancellation: &CancellationToken,
    ) -> Result<HttpResponse, SdkError>;
}

/// The default response-body cap for one provider HTTP attempt.
pub const DEFAULT_MAX_RESPONSE_BYTES: NonZeroUsize = NonZeroUsize::new(4 * 1024 * 1024).unwrap();

/// Maximum upstream `Retry-After` deferral honored by the SDK (`retry_after_millis: u64` bound).
pub const MAX_RETRY_AFTER: Duration = Duration::from_secs(u64::MAX / 1_000);

/// A validated HTTPS request. Header values, body, and URL are absent from its debug formatting.
#[derive(Clone)]
pub struct HttpRequest {
    method: Method,
    url: Url,
    headers: HeaderMap,
    body: Option<Vec<u8>>,
    max_response_bytes: NonZeroUsize,
    quota_scope: Option<Cow<'static, str>>,
    retry_safe: bool,
}

impl HttpRequest {
    pub fn new(method: Method, url: Url) -> Result<Self, SdkError> {
        if url.scheme() != "https"
            || url.host().is_none()
            || !url.username().is_empty()
            || url.password().is_some()
            || url.fragment().is_some()
        {
            return Err(SdkError::new(ErrorCode::InvalidRequest));
        }
        Ok(Self {
            retry_safe: matches!(method, Method::GET | Method::HEAD),
            method,
            url,
            headers: HeaderMap::new(),
            body: None,
            max_response_bytes: DEFAULT_MAX_RESPONSE_BYTES,
            quota_scope: None,
        })
    }

    pub fn with_headers(mut self, headers: HeaderMap) -> Self {
        self.headers.extend(headers);
        self
    }

    pub fn with_json_body(mut self, data: &impl Serialize) -> Result<Self, SdkError> {
        if self.method == Method::GET || self.method == Method::HEAD {
            return Err(SdkError::new(ErrorCode::InvalidRequest));
        }
        let body =
            serde_json::to_vec(data).map_err(|_| SdkError::new(ErrorCode::InvalidRequest))?;
        self.headers
            .insert(CONTENT_TYPE, HeaderValue::from_static("application/json"));
        self.body = Some(body);
        Ok(self)
    }

    pub fn with_max_response_bytes(mut self, bytes: NonZeroUsize) -> Self {
        self.max_response_bytes = bytes;
        self
    }

    /// Restores the exact body bytes of a validated request.
    pub fn with_body(mut self, body: Vec<u8>) -> Result<Self, SdkError> {
        if self.method == Method::GET || self.method == Method::HEAD {
            return Err(SdkError::new(ErrorCode::InvalidRequest));
        }
        self.body = Some(body);
        Ok(self)
    }

    pub fn with_quota_scope(mut self, scope: impl Into<Cow<'static, str>>) -> Self {
        self.quota_scope = Some(scope.into());
        self
    }

    /// Marks a read implemented with a non-idempotent HTTP method as safe to retry.
    pub fn with_read_retry(mut self) -> Self {
        self.retry_safe = true;
        self
    }

    pub fn quota_scope(&self) -> Option<&str> {
        self.quota_scope.as_deref()
    }

    pub fn is_retry_safe(&self) -> bool {
        self.retry_safe
    }

    pub fn method(&self) -> &Method {
        &self.method
    }

    pub fn url(&self) -> &Url {
        &self.url
    }

    pub fn headers(&self) -> &HeaderMap {
        &self.headers
    }

    pub fn body(&self) -> Option<&[u8]> {
        self.body.as_deref()
    }

    pub fn max_response_bytes(&self) -> NonZeroUsize {
        self.max_response_bytes
    }
}

impl fmt::Debug for HttpRequest {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter
            .debug_struct("HttpRequest")
            .field("method", &self.method)
            .field("max_response_bytes", &self.max_response_bytes)
            .finish_non_exhaustive()
    }
}

/// A bounded response. Status and allowed headers are available even for HTTP errors.
pub struct HttpResponse {
    status: StatusCode,
    headers: HeaderMap,
    body: Vec<u8>,
}

impl HttpResponse {
    pub fn new(status: StatusCode, headers: HeaderMap, body: Vec<u8>) -> Self {
        Self {
            status,
            headers,
            body,
        }
    }

    pub fn status(&self) -> StatusCode {
        self.status
    }

    /// Maps a non-success status to sanitized diagnostics. Adapters can handle endpoint-specific
    /// statuses such as a successful not-found lookup before using this method.
    pub fn status_error(&self) -> Option<SdkError> {
        let status = self.status.as_u16();
        let code = match status {
            200..=299 => return None,
            300..=399 | 501 | 505 => ErrorCode::UnsupportedOperation,
            401 | 403 => ErrorCode::Authentication,
            408 | 504 => ErrorCode::Timeout,
            429 => ErrorCode::RateLimit,
            400..=499 => ErrorCode::InvalidRequest,
            500..=599 => ErrorCode::ProviderUnavailable,
            _ => ErrorCode::Parse,
        };
        let retry_after_millis = self
            .retry_after()
            .map(|duration| u64::try_from(duration.as_millis()).unwrap_or(u64::MAX));
        Some(SdkError::with_details(
            code,
            ErrorDetails {
                http_status: Some(status),
                retry_after_millis,
                ..ErrorDetails::default()
            },
        ))
    }

    pub fn retry_after(&self) -> Option<Duration> {
        self.headers
            .get("retry-after")
            .and_then(|value| value.to_str().ok())
            .and_then(parse_retry_after)
    }

    pub fn headers(&self) -> &HeaderMap {
        &self.headers
    }

    pub fn body(&self) -> &[u8] {
        &self.body
    }

    pub fn into_body(self) -> Vec<u8> {
        self.body
    }

    pub fn json<T: DeserializeOwned>(&self) -> Result<T, SdkError> {
        serde_json::from_slice(&self.body).map_err(|_| SdkError::new(ErrorCode::Parse))
    }
}

fn parse_retry_after(value: &str) -> Option<Duration> {
    let value = value.trim();
    if !value.is_empty() && value.bytes().all(|byte| byte.is_ascii_digit()) {
        let duration = value
            .parse::<u64>()
            .map(Duration::from_secs)
            .unwrap_or(MAX_RETRY_AFTER);
        return Some(duration.min(MAX_RETRY_AFTER));
    }
    let target = httpdate::parse_http_date(value)
        .ok()?
        .duration_since(std::time::UNIX_EPOCH)
        .ok()?;
    let now = web_time::SystemTime::now()
        .duration_since(web_time::UNIX_EPOCH)
        .ok()?;
    Some(target.saturating_sub(now).min(MAX_RETRY_AFTER))
}

impl fmt::Debug for HttpResponse {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter
            .debug_struct("HttpResponse")
            .field("status", &self.status)
            .field("body_length", &self.body.len())
            .finish_non_exhaustive()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use http::header::AUTHORIZATION;
    use serde_json::{Value, json};

    #[test]
    fn requires_https_and_rejects_fragments_and_url_credentials() {
        for input in [
            "http://example.test",
            "file:///tmp/test",
            "https://example.test/#fragment",
            "https://someone@example.test",
            "https://:placeholder@example.test",
        ] {
            let error = HttpRequest::new(Method::GET, Url::parse(input).unwrap()).unwrap_err();
            assert_eq!(error.code(), ErrorCode::InvalidRequest);
        }
        for method in [Method::GET, Method::HEAD] {
            let request =
                HttpRequest::new(method, Url::parse("https://example.test").unwrap()).unwrap();
            assert_eq!(request.max_response_bytes(), DEFAULT_MAX_RESPONSE_BYTES);
            assert_eq!(
                request.with_json_body(&()).unwrap_err().code(),
                ErrorCode::InvalidRequest
            );
        }
    }

    #[test]
    fn preserves_request_data_for_transport_only() {
        let mut headers = HeaderMap::new();
        headers.insert(AUTHORIZATION, HeaderValue::from_static("fixture-header"));
        let request = HttpRequest::new(
            Method::POST,
            Url::parse("https://example.test/?p=fixture-url").unwrap(),
        )
        .unwrap()
        .with_headers(headers)
        .with_json_body(&json!({"fixture-body": true}))
        .unwrap()
        .with_max_response_bytes(NonZeroUsize::new(256).unwrap());
        assert_eq!(request.method(), Method::POST);
        assert_eq!(request.url().query(), Some("p=fixture-url"));
        assert_eq!(request.headers()[AUTHORIZATION], "fixture-header");
        assert_eq!(request.headers()[CONTENT_TYPE], "application/json");
        assert_eq!(request.body().unwrap(), br#"{"fixture-body":true}"#);
        assert_eq!(request.max_response_bytes().get(), 256);
        assert!(!format!("{request:?}").contains("fixture-"));
    }

    #[test]
    fn keeps_response_diagnostics_structured() {
        let mut headers = HeaderMap::new();
        headers.insert(AUTHORIZATION, HeaderValue::from_static("fixture-header"));
        let ok = HttpResponse::new(StatusCode::OK, headers, br#"{"fixture-body":0}"#.to_vec());
        assert_eq!(ok.status(), StatusCode::OK);
        assert_eq!(ok.headers()[AUTHORIZATION], "fixture-header");
        assert_eq!(ok.json::<Value>().unwrap(), json!({"fixture-body": 0}));
        assert!(!format!("{ok:?}").contains("fixture-"));
        assert_eq!(ok.into_body(), br#"{"fixture-body":0}"#);

        let malformed =
            HttpResponse::new(StatusCode::OK, HeaderMap::new(), b"fixture-body".to_vec());
        assert_eq!(malformed.body(), b"fixture-body");
        let error = malformed.json::<Value>().unwrap_err();
        assert_eq!(error.code(), ErrorCode::Parse);
        assert!(!format!("{error:?}").contains("fixture-"));
    }

    #[test]
    fn maps_status_and_retry_after_without_copying_response_data() {
        for (status, code) in [
            (200, None),
            (303, Some(ErrorCode::UnsupportedOperation)),
            (401, Some(ErrorCode::Authentication)),
            (404, Some(ErrorCode::InvalidRequest)),
            (408, Some(ErrorCode::Timeout)),
            (429, Some(ErrorCode::RateLimit)),
            (503, Some(ErrorCode::ProviderUnavailable)),
            (504, Some(ErrorCode::Timeout)),
        ] {
            let mut headers = HeaderMap::new();
            headers.insert("retry-after", HeaderValue::from_static("7"));
            let response = HttpResponse::new(
                StatusCode::from_u16(status).unwrap(),
                headers,
                b"fixture-private-data".to_vec(),
            );
            let result = response.status_error();
            assert_eq!(result.as_ref().map(SdkError::code), code);
            assert_eq!(response.retry_after(), Some(Duration::from_secs(7)));
            if let Some(failure) = result {
                assert_eq!(failure.details().http_status, Some(status));
                assert_eq!(failure.details().retry_after_millis, Some(7_000));
                assert!(!format!("{failure:?}").contains("fixture-private-data"));
            }
        }
        assert_eq!(
            parse_retry_after(" Thu, 01 Jan 1970 00:00:00 GMT "),
            Some(Duration::ZERO)
        );
        assert_eq!(parse_retry_after("7200"), Some(Duration::from_secs(7_200)));
        assert_eq!(
            parse_retry_after("86400"),
            Some(Duration::from_secs(86_400))
        );
        assert_eq!(
            parse_retry_after("99999999999999999999999"),
            Some(MAX_RETRY_AFTER)
        );
        let year_2099 = parse_retry_after("Thu, 31 Dec 2099 23:59:59 GMT").unwrap();
        assert!(year_2099 > Duration::from_secs(86_400 * 365));
        assert!(year_2099 <= MAX_RETRY_AFTER);
        assert_eq!(parse_retry_after("+5"), None);
        assert_eq!(parse_retry_after("invalid"), None);
    }
}
