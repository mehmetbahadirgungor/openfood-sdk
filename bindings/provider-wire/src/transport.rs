//! Messages used to execute provider HTTP attempts with the owning SDK transport.

use std::num::{NonZeroU64, NonZeroUsize};

use base64::{Engine, engine::general_purpose::STANDARD};
use http::{HeaderMap, HeaderName, HeaderValue, Method, StatusCode};
use openfood_provider::{DEFAULT_MAX_RESPONSE_BYTES, HttpRequest, HttpResponse};
use openfood_types::{ErrorCode, SdkError};
use serde::{Deserialize, Serialize};
use url::Url;

const MAX_HEADERS: usize = 128;

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct TransportRequest {
    method: String,
    url: String,
    headers: Vec<Header>,
    body: Option<String>,
    max_response_bytes: NonZeroU64,
    quota_scope: Option<String>,
    retry_safe: bool,
}

impl From<&HttpRequest> for TransportRequest {
    fn from(request: &HttpRequest) -> Self {
        Self {
            method: request.method().as_str().to_owned(),
            url: request.url().as_str().to_owned(),
            headers: encode_headers(request.headers()),
            body: request.body().map(|body| STANDARD.encode(body)),
            max_response_bytes: NonZeroU64::new(request.max_response_bytes().get() as u64).unwrap(),
            quota_scope: request.quota_scope().map(ToOwned::to_owned),
            retry_safe: request.is_retry_safe(),
        }
    }
}

impl TryFrom<TransportRequest> for HttpRequest {
    type Error = SdkError;

    fn try_from(request: TransportRequest) -> Result<Self, Self::Error> {
        let method = Method::from_bytes(request.method.as_bytes()).map_err(invalid_request)?;
        let url = Url::parse(&request.url).map_err(invalid_request)?;
        let max_response_bytes =
            NonZeroUsize::try_from(request.max_response_bytes).map_err(invalid_request)?;
        if max_response_bytes > DEFAULT_MAX_RESPONSE_BYTES {
            return Err(invalid_request(()));
        }
        let mut decoded = HttpRequest::new(method, url)?
            .with_headers(decode_headers(request.headers, ErrorCode::InvalidRequest)?)
            .with_max_response_bytes(max_response_bytes);
        if let Some(scope) = request.quota_scope {
            decoded = decoded.with_quota_scope(scope);
        }
        if let Some(body) = request.body {
            decoded = decoded.with_body(STANDARD.decode(body).map_err(invalid_request)?)?;
        }
        if request.retry_safe {
            decoded = decoded.with_read_retry();
        } else if decoded.is_retry_safe() {
            return Err(invalid_request(()));
        }
        Ok(decoded)
    }
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct TransportResponse {
    status: u16,
    headers: Vec<Header>,
    body: String,
}

impl From<&HttpResponse> for TransportResponse {
    fn from(response: &HttpResponse) -> Self {
        Self {
            status: response.status().as_u16(),
            headers: encode_headers(response.headers()),
            body: STANDARD.encode(response.body()),
        }
    }
}

impl TransportResponse {
    /// Reconstruct a response after checking the caller's original body limit.
    pub fn into_response(self, max_body_bytes: NonZeroUsize) -> Result<HttpResponse, SdkError> {
        let status = StatusCode::from_u16(self.status).map_err(parse_error)?;
        let headers = decode_headers(self.headers, ErrorCode::Parse)?;
        let encoded_limit = max_body_bytes.get().div_ceil(3).saturating_mul(4);
        if self.body.len() > encoded_limit {
            return Err(SdkError::new(ErrorCode::Parse));
        }
        let body = STANDARD.decode(self.body).map_err(parse_error)?;
        if body.len() > max_body_bytes.get() {
            return Err(SdkError::new(ErrorCode::Parse));
        }
        Ok(HttpResponse::new(status, headers, body))
    }
}

#[derive(Deserialize, Serialize)]
struct Header {
    name: String,
    value: String,
    sensitive: bool,
}

fn encode_headers(headers: &HeaderMap) -> Vec<Header> {
    headers
        .iter()
        .map(|(name, value)| Header {
            name: name.as_str().to_owned(),
            value: STANDARD.encode(value.as_bytes()),
            sensitive: value.is_sensitive(),
        })
        .collect()
}

fn decode_headers(headers: Vec<Header>, error: ErrorCode) -> Result<HeaderMap, SdkError> {
    if headers.len() > MAX_HEADERS {
        return Err(SdkError::new(error));
    }
    let mut decoded = HeaderMap::new();
    for header in headers {
        let name =
            HeaderName::from_bytes(header.name.as_bytes()).map_err(|_| SdkError::new(error))?;
        let value = STANDARD
            .decode(header.value)
            .map_err(|_| SdkError::new(error))?;
        let mut value = HeaderValue::from_bytes(&value).map_err(|_| SdkError::new(error))?;
        value.set_sensitive(header.sensitive);
        decoded
            .try_append(name, value)
            .map_err(|_| SdkError::new(error))?;
    }
    Ok(decoded)
}

fn invalid_request(_: impl Sized) -> SdkError {
    SdkError::new(ErrorCode::InvalidRequest)
}

fn parse_error(_: impl Sized) -> SdkError {
    SdkError::new(ErrorCode::Parse)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn preserves_request_bytes_duplicate_headers_and_runtime_quota_scope() {
        let mut headers = HeaderMap::new();
        let mut opaque = HeaderValue::from_bytes(b"opaque\xe1").unwrap();
        opaque.set_sensitive(true);
        headers.append("x-fixture", opaque);
        headers.append("x-fixture", HeaderValue::from_static("second"));
        let actual = HttpRequest::new(
            Method::POST,
            Url::parse("https://provider.example/read?q=1").unwrap(),
        )
        .unwrap()
        .with_headers(headers)
        .with_body(b"{\"json\" : \"spacing\"}".to_vec())
        .unwrap()
        .with_read_retry()
        .with_max_response_bytes(NonZeroUsize::new(1234).unwrap())
        .with_quota_scope("rate-bucket".to_owned());
        let wire = serde_json::to_vec(&TransportRequest::from(&actual)).unwrap();
        let decoded =
            HttpRequest::try_from(serde_json::from_slice::<TransportRequest>(&wire).unwrap())
                .unwrap();
        assert_eq!(decoded.method(), actual.method());
        assert_eq!(decoded.url(), actual.url());
        assert_eq!(decoded.body(), actual.body());
        assert_eq!(decoded.max_response_bytes(), actual.max_response_bytes());
        assert_eq!(decoded.quota_scope(), actual.quota_scope());
        assert!(decoded.is_retry_safe());
        let headers: Vec<_> = decoded.headers().get_all("x-fixture").iter().collect();
        assert_eq!(headers.len(), 2);
        assert_eq!(headers[0].as_bytes(), b"opaque\xe1");
        assert!(headers[0].is_sensitive());
        assert_eq!(headers[1], "second");
    }

    #[test]
    fn rejects_invalid_requests_before_the_core_transport_can_send_them() {
        let request = HttpRequest::new(
            Method::GET,
            Url::parse("https://provider.example/read").unwrap(),
        )
        .unwrap();
        let mut packet = TransportRequest::from(&request);
        packet.url = "http://provider.example/read".into();
        assert_eq!(
            HttpRequest::try_from(packet).unwrap_err().code(),
            ErrorCode::InvalidRequest
        );
        let mut packet = TransportRequest::from(&request);
        packet.body = Some(STANDARD.encode(b"body"));
        assert_eq!(
            HttpRequest::try_from(packet).unwrap_err().code(),
            ErrorCode::InvalidRequest
        );
        let mut packet = TransportRequest::from(&request);
        packet.headers.push(Header {
            name: "x-fixture\r\n".into(),
            value: STANDARD.encode(b"value"),
            sensitive: false,
        });
        assert_eq!(
            HttpRequest::try_from(packet).unwrap_err().code(),
            ErrorCode::InvalidRequest
        );
        let mut packet = TransportRequest::from(&request);
        packet.max_response_bytes =
            NonZeroU64::new(DEFAULT_MAX_RESPONSE_BYTES.get() as u64 + 1).unwrap();
        assert_eq!(
            HttpRequest::try_from(packet).unwrap_err().code(),
            ErrorCode::InvalidRequest
        );
        let mut packet = TransportRequest::from(&request);
        for index in 0..=MAX_HEADERS {
            packet.headers.push(Header {
                name: format!("x-header-{index}"),
                value: STANDARD.encode(b"v"),
                sensitive: false,
            });
        }
        assert_eq!(
            HttpRequest::try_from(packet).unwrap_err().code(),
            ErrorCode::InvalidRequest
        );
    }

    #[test]
    fn preserves_rate_limit_details_and_enforces_the_original_response_bound() {
        let mut headers = HeaderMap::new();
        headers.insert("retry-after", HeaderValue::from_static("5"));
        let response = HttpResponse::new(
            StatusCode::TOO_MANY_REQUESTS,
            headers,
            vec![0x00, 0xff, 0x80],
        );
        let json = serde_json::to_vec(&TransportResponse::from(&response)).unwrap();
        let wire: TransportResponse = serde_json::from_slice(&json).unwrap();
        let decoded = wire.into_response(NonZeroUsize::new(3).unwrap()).unwrap();
        assert_eq!(decoded.body(), response.body());
        let failure = decoded.status_error().unwrap();
        assert_eq!(failure.details().http_status, Some(429));
        assert_eq!(failure.details().retry_after_millis, Some(5_000));
        for limit in [1, 2] {
            let error = TransportResponse::from(&response)
                .into_response(NonZeroUsize::new(limit).unwrap())
                .unwrap_err();
            assert_eq!(error.code(), ErrorCode::Parse);
        }
    }
}
