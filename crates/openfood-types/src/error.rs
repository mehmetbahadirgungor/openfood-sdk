use std::fmt;

use serde::{Deserialize, Serialize};

/// Machine-readable failures shared by providers, the core, and language bindings.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
#[non_exhaustive]
pub enum ErrorCode {
    Network,
    Timeout,
    RateLimit,
    Authentication,
    ProviderUnavailable,
    UnsupportedOperation,
    InvalidRequest,
    Parse,
    Cancelled,
    ClientClosed,
}

impl ErrorCode {
    /// Stable identifier for this error, independent of its display text.
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Network => "network",
            Self::Timeout => "timeout",
            Self::RateLimit => "rate_limit",
            Self::Authentication => "authentication",
            Self::ProviderUnavailable => "provider_unavailable",
            Self::UnsupportedOperation => "unsupported_operation",
            Self::InvalidRequest => "invalid_request",
            Self::Parse => "parse",
            Self::Cancelled => "cancelled",
            Self::ClientClosed => "client_closed",
        }
    }
}

/// Request validation details identify the problem without echoing input values.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
#[non_exhaustive]
pub enum InvalidRequestReason {
    EmptyQuery,
    EmptyProviderSelection,
    InvalidProviderId,
    DuplicateProvider,
    ConflictingProviderSelection,
    UnknownProvider,
    DisabledProvider,
    NoEligibleProvider,
    InvalidProviderDefaults,
    MissingCustomRanker,
    InvalidExternalId,
    EmptyBatch,
    InvalidLanguage,
    DuplicateFallbackLanguage,
    EmptyCountry,
    EmptyFilter,
}

impl InvalidRequestReason {
    const fn message(self) -> &'static str {
        match self {
            Self::EmptyQuery => "Search text is required",
            Self::EmptyProviderSelection => {
                "Explicit provider selection requires at least one provider"
            }
            Self::InvalidProviderId => "Provider IDs require text without control characters",
            Self::DuplicateProvider => "Explicit provider selection contains a repeated provider",
            Self::ConflictingProviderSelection => {
                "Provider selection conflicts with the lookup provider"
            }
            Self::UnknownProvider => "The selected provider is not registered",
            Self::DisabledProvider => "The selected provider is disabled",
            Self::NoEligibleProvider => "No registered provider supports this request",
            Self::InvalidProviderDefaults => "The provider defaults contain client-wide settings",
            Self::MissingCustomRanker => "Custom ranking requires a ranking function",
            Self::InvalidExternalId => "External IDs require text without control characters",
            Self::EmptyBatch => "Batch lookup requires at least one external ID",
            Self::InvalidLanguage => "Language preferences require text without control characters",
            Self::DuplicateFallbackLanguage => {
                "Language priorities contain a repeated fallback language"
            }
            Self::EmptyCountry => "Country preference requires a value",
            Self::EmptyFilter => "Search filters require values",
        }
    }
}

/// Diagnostic details that can be exposed to callers without copying source messages or payloads.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct ErrorDetails {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub http_status: Option<u16>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub retry_after_millis: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub invalid_request: Option<InvalidRequestReason>,
}

/// An operation failure with a stable code and structured diagnostic details.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct SdkError {
    code: ErrorCode,
    #[serde(default)]
    details: ErrorDetails,
}

impl SdkError {
    pub fn new(code: ErrorCode) -> Self {
        Self::with_details(code, ErrorDetails::default())
    }

    pub const fn with_details(code: ErrorCode, details: ErrorDetails) -> Self {
        Self { code, details }
    }

    pub fn invalid_request(reason: InvalidRequestReason) -> Self {
        Self::with_details(
            ErrorCode::InvalidRequest,
            ErrorDetails {
                invalid_request: Some(reason),
                ..ErrorDetails::default()
            },
        )
    }

    pub const fn code(&self) -> ErrorCode {
        self.code
    }

    pub const fn details(&self) -> &ErrorDetails {
        &self.details
    }
}

impl fmt::Display for SdkError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        let message = match self.code {
            ErrorCode::Network => "Network communication failed",
            ErrorCode::Timeout => "The request timed out",
            ErrorCode::RateLimit => "The provider rate limit was reached",
            ErrorCode::Authentication => "Provider authentication failed",
            ErrorCode::ProviderUnavailable => "The provider is unavailable",
            ErrorCode::UnsupportedOperation => "The operation is unsupported",
            ErrorCode::InvalidRequest => self
                .details
                .invalid_request
                .map_or("The request is invalid", InvalidRequestReason::message),
            ErrorCode::Parse => "The provider response could not be parsed",
            ErrorCode::Cancelled => "The request was cancelled",
            ErrorCode::ClientClosed => "The client is closed",
        };
        formatter.write_str(message)
    }
}

impl std::error::Error for SdkError {}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn error_codes_have_stable_wire_values_and_display_messages() {
        let cases = [
            (
                ErrorCode::Network,
                "network",
                "Network communication failed",
            ),
            (ErrorCode::Timeout, "timeout", "The request timed out"),
            (
                ErrorCode::RateLimit,
                "rate_limit",
                "The provider rate limit was reached",
            ),
            (
                ErrorCode::Authentication,
                "authentication",
                "Provider authentication failed",
            ),
            (
                ErrorCode::ProviderUnavailable,
                "provider_unavailable",
                "The provider is unavailable",
            ),
            (
                ErrorCode::UnsupportedOperation,
                "unsupported_operation",
                "The operation is unsupported",
            ),
            (
                ErrorCode::InvalidRequest,
                "invalid_request",
                "The request is invalid",
            ),
            (
                ErrorCode::Parse,
                "parse",
                "The provider response could not be parsed",
            ),
            (
                ErrorCode::Cancelled,
                "cancelled",
                "The request was cancelled",
            ),
            (
                ErrorCode::ClientClosed,
                "client_closed",
                "The client is closed",
            ),
        ];

        for (code, wire_value, message) in cases {
            let error: SdkError = serde_json::from_value(json!({ "code": wire_value })).unwrap();
            assert_eq!(error, SdkError::new(code));
            assert_eq!(error.code().as_str(), wire_value);
            assert_eq!(error.details(), &ErrorDetails::default());
            assert_eq!(error.to_string(), message);
            assert_eq!(
                serde_json::to_value(error).unwrap(),
                json!({ "code": wire_value, "details": {} })
            );
        }
    }

    #[test]
    fn error_diagnostics_discard_free_text_from_the_wire() {
        let error: SdkError = serde_json::from_value(json!({
            "code": "rate_limit",
            "message": "ignored arbitrary message",
            "details": {
                "http_status": 429,
                "retry_after_millis": 1500,
                "body": "ignored response body",
            },
        }))
        .unwrap();

        assert_eq!(error.details().http_status, Some(429));
        assert_eq!(error.details().retry_after_millis, Some(1500));
        assert_eq!(
            serde_json::to_value(error).unwrap(),
            json!({
                "code": "rate_limit",
                "details": { "http_status": 429, "retry_after_millis": 1500 },
            })
        );
        assert!(!format!("{error:?} {error}").contains("ignored"));
    }

    #[test]
    fn invalid_request_details_identify_the_cause_without_input_values() {
        let error = SdkError::invalid_request(InvalidRequestReason::InvalidProviderId);
        assert_eq!(
            error.to_string(),
            "Provider IDs require text without control characters"
        );
        assert_eq!(
            serde_json::to_value(error).unwrap(),
            json!({
                "code": "invalid_request",
                "details": { "invalid_request": "invalid_provider_id" },
            })
        );
    }
}
