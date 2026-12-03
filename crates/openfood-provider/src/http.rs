use std::{fmt, num::NonZeroUsize};

use http::{HeaderMap, HeaderValue, Method, StatusCode, header::CONTENT_TYPE};
use openfood_types::{ErrorCode, SdkError};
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

/// A validated HTTPS request. Header values, body, and URL are absent from its debug formatting.
#[derive(Clone)]
pub struct HttpRequest {
    method: Method,
    url: Url,
    headers: HeaderMap,
    body: Option<Vec<u8>>,
    max_response_bytes: NonZeroUsize,
    quota_scope: Option<&'static str>,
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

    pub fn with_quota_scope(mut self, scope: &'static str) -> Self {
        self.quota_scope = Some(scope);
        self
    }

    /// Marks a read implemented with a non-idempotent HTTP method as safe to retry.
    pub fn with_read_retry(mut self) -> Self {
        self.retry_safe = true;
        self
    }

    pub fn quota_scope(&self) -> Option<&'static str> {
        self.quota_scope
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
}
