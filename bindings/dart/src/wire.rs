use flutter_rust_bridge::{BaseAsyncRuntime, DartFnFuture};
use futures::channel::oneshot;
use openfood::{ErrorCode, ErrorDetails, SdkError};
use serde::{Serialize, de::DeserializeOwned};
use serde_json::Value;

use crate::{
    api::{BridgeError, BridgeErrorCode},
    frb_generated::FLUTTER_RUST_BRIDGE_HANDLER,
};

pub(crate) async fn receive_dart_reply<T: Send + 'static>(
    response: DartFnFuture<T>,
) -> Result<T, SdkError> {
    let (deliver, result) = oneshot::channel();
    let drain = async move {
        // FRB logs a late reply if its receiver is dropped. Drain the reply
        // even when the SDK cancels the operation that originally needed it.
        let _ = deliver.send(response.await);
    };
    let runtime = FLUTTER_RUST_BRIDGE_HANDLER.async_runtime();
    #[cfg(not(target_arch = "wasm32"))]
    drop(runtime.spawn(drain));
    #[cfg(target_arch = "wasm32")]
    runtime.spawn(drain);
    result.await.map_err(parse_error)
}

pub(crate) fn parse_error(_: impl Sized) -> SdkError {
    SdkError::new(ErrorCode::Parse)
}

pub(crate) fn invalid_request(_: impl Sized) -> SdkError {
    SdkError::new(ErrorCode::InvalidRequest)
}

pub(crate) fn decode<T: DeserializeOwned>(json: &str) -> Result<T, SdkError> {
    let mut value = serde_json::from_str(json).map_err(parse_error)?;
    visit_unsigned_fields(&mut value, |field| {
        if let Some(number) = field.as_str().and_then(|value| value.parse::<u64>().ok()) {
            *field = Value::from(number);
        }
    });
    serde_json::from_value(value).map_err(parse_error)
}

pub(crate) fn encode(value: &impl Serialize) -> Result<String, SdkError> {
    let mut value = serde_json::to_value(value).map_err(parse_error)?;
    visit_unsigned_fields(&mut value, |field| {
        if let Some(number) = field.as_u64().filter(|&number| number > (1 << 53) - 1) {
            *field = Value::String(number.to_string());
        }
    });
    serde_json::to_string(&value).map_err(parse_error)
}

// JSON numbers in the browser pass through JavaScript's double representation.
// Carry larger unsigned SDK counters as decimal strings on this private wire.
fn visit_unsigned_fields(value: &mut Value, visit: impl Fn(&mut Value) + Copy) {
    match value {
        Value::Object(fields) => {
            for (name, value) in fields {
                match name.as_str() {
                    "index" | "retry_after_millis" | "total_count" => visit(value),
                    "extensions" | "raw_data" => {}
                    // The keys here are user-defined nutrient identifiers.
                    "nutrients" => {
                        if let Value::Object(amounts) = value {
                            amounts
                                .values_mut()
                                .for_each(|amount| visit_unsigned_fields(amount, visit));
                        }
                    }
                    _ => visit_unsigned_fields(value, visit),
                }
            }
        }
        Value::Array(items) => items
            .iter_mut()
            .for_each(|item| visit_unsigned_fields(item, visit)),
        _ => {}
    }
}

impl From<SdkError> for BridgeError {
    fn from(error: SdkError) -> Self {
        let code = match error.code() {
            ErrorCode::Network => BridgeErrorCode::Network,
            ErrorCode::Timeout => BridgeErrorCode::Timeout,
            ErrorCode::RateLimit => BridgeErrorCode::RateLimit,
            ErrorCode::Authentication => BridgeErrorCode::Authentication,
            ErrorCode::UnsupportedOperation => BridgeErrorCode::UnsupportedOperation,
            ErrorCode::InvalidRequest => BridgeErrorCode::InvalidRequest,
            ErrorCode::Parse => BridgeErrorCode::Parse,
            ErrorCode::Cancelled => BridgeErrorCode::Cancelled,
            ErrorCode::ClientClosed => BridgeErrorCode::ClientClosed,
            _ => BridgeErrorCode::ProviderUnavailable,
        };
        let details = error.details();
        Self {
            code,
            http_status: details.http_status,
            retry_after_millis: details.retry_after_millis,
            invalid_request: details.invalid_request.and_then(|reason| {
                serde_json::to_value(reason)
                    .ok()
                    .and_then(|value| match value {
                        serde_json::Value::String(reason) => Some(reason),
                        _ => None,
                    })
            }),
        }
    }
}

impl From<BridgeError> for SdkError {
    fn from(error: BridgeError) -> Self {
        let code = match error.code {
            BridgeErrorCode::Network => ErrorCode::Network,
            BridgeErrorCode::Timeout => ErrorCode::Timeout,
            BridgeErrorCode::RateLimit => ErrorCode::RateLimit,
            BridgeErrorCode::Authentication => ErrorCode::Authentication,
            BridgeErrorCode::ProviderUnavailable => ErrorCode::ProviderUnavailable,
            BridgeErrorCode::UnsupportedOperation => ErrorCode::UnsupportedOperation,
            BridgeErrorCode::InvalidRequest => ErrorCode::InvalidRequest,
            BridgeErrorCode::Parse => ErrorCode::Parse,
            BridgeErrorCode::Cancelled => ErrorCode::Cancelled,
            BridgeErrorCode::ClientClosed => ErrorCode::ClientClosed,
        };
        Self::with_details(
            code,
            ErrorDetails {
                http_status: error.http_status,
                retry_after_millis: error.retry_after_millis,
                invalid_request: error.invalid_request.and_then(|reason| {
                    serde_json::from_value(serde_json::Value::String(reason)).ok()
                }),
            },
        )
    }
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn wide_sdk_counters_round_trip_without_visiting_provider_extensions() {
        let data = json!({
            "total_count": u64::MAX,
            "nested": [{"index": 1_u64 << 53}, {"retry_after_millis": 42}],
            "nutrients": {"index": {"source": {"index": u64::MAX}}},
            "extensions": {"fixture": {"index": "91", "total_count": u64::MAX}},
            "raw_data": {"index": "91"},
        });
        let encoded = encode(&data).unwrap();
        let wire: Value = serde_json::from_str(&encoded).unwrap();
        assert_eq!(wire["total_count"], u64::MAX.to_string());
        assert_eq!(wire["nested"][0]["index"], (1_u64 << 53).to_string());
        assert_eq!(wire["nested"][1]["retry_after_millis"], 42);
        assert_eq!(
            wire["nutrients"]["index"]["source"]["index"],
            u64::MAX.to_string()
        );
        assert_eq!(wire["extensions"], data["extensions"]);
        assert_eq!(wire["raw_data"], data["raw_data"]);
        assert_eq!(decode::<Value>(&encoded).unwrap(), data);
    }
}
