//! WebAssembly entry points for independently distributed browser providers.

#![cfg(target_arch = "wasm32")]
#![forbid(unsafe_code)]

use std::rc::Rc;

use openfood_provider::{FoodProvider, ProviderRef};
use openfood_provider_wire::{
    ProviderManifest,
    codec::{self, MAX_PACKET_BYTES},
    driver::{ProviderOperation, ProviderStep},
};
use openfood_types::{ErrorCode, SdkError};
use serde::{Serialize, de::DeserializeOwned};
use wasm_bindgen::prelude::*;

const MAX_CONFIGURATION_BYTES: usize = 64 * 1024;

/// Owns a provider instance in its WebAssembly module.
#[wasm_bindgen]
pub struct WebProvider {
    provider: ProviderRef,
}

impl WebProvider {
    /// Validate guest-specific configuration and construct the provider locally.
    pub fn open<C: DeserializeOwned, P: FoodProvider + 'static>(
        configuration_json: &str,
        create: impl FnOnce(C) -> Result<P, SdkError>,
    ) -> Result<Self, JsValue> {
        decode(
            configuration_json,
            MAX_CONFIGURATION_BYTES,
            ErrorCode::InvalidRequest,
        )
        .and_then(create)
        .map(|provider| Self {
            provider: Rc::new(provider),
        })
        .map_err(js_error)
    }
}

#[wasm_bindgen]
impl WebProvider {
    /// Returns versioned provider metadata to the browser SDK.
    pub fn manifest(&self) -> Result<String, JsValue> {
        encode(&ProviderManifest::from_provider(self.provider.as_ref())).map_err(js_error)
    }

    /// Prepare a provider invocation while retaining its provider instance.
    pub fn start(&self, packet_json: &str) -> Result<WebOperation, JsValue> {
        let packet = decode(packet_json, MAX_PACKET_BYTES, ErrorCode::Parse).map_err(js_error)?;
        Ok(WebOperation {
            operation: Some(ProviderOperation::start(self.provider.clone(), packet)),
        })
    }
}

/// Owns one provider invocation and its pending HTTP exchanges.
#[wasm_bindgen]
pub struct WebOperation {
    operation: Option<ProviderOperation>,
}

#[wasm_bindgen]
impl WebOperation {
    /// Supply the host's HTTP replies and return the next frame. Freeing this
    /// object cancels any pending invocation.
    pub fn advance(&mut self, replies_json: &str) -> Result<String, JsValue> {
        let result = self.advance_inner(replies_json);
        if result.is_err() {
            // A malformed or unencodable frame cannot be resumed by its caller.
            drop(self.operation.take());
        }
        result.map_err(js_error)
    }
}

impl WebOperation {
    fn advance_inner(&mut self, replies_json: &str) -> Result<String, SdkError> {
        let operation = self
            .operation
            .as_mut()
            .ok_or_else(|| SdkError::new(ErrorCode::InvalidRequest))?;
        let replies = decode(replies_json, MAX_PACKET_BYTES, ErrorCode::Parse)?;
        let frame = operation.advance(replies)?;
        if matches!(&frame.step, ProviderStep::Complete { .. }) {
            drop(self.operation.take());
        }
        encode(&frame)
    }
}

fn decode<T: DeserializeOwned>(
    json: &str,
    limit: usize,
    malformed: ErrorCode,
) -> Result<T, SdkError> {
    if json.len() > limit {
        return Err(SdkError::new(ErrorCode::InvalidRequest));
    }
    serde_json::from_str(json).map_err(|_| SdkError::new(malformed))
}

fn encode(value: &impl Serialize) -> Result<String, SdkError> {
    String::from_utf8(codec::encode(value)?).map_err(|_| SdkError::new(ErrorCode::Parse))
}

fn js_error(error: SdkError) -> JsValue {
    match serde_json::to_string(&error) {
        Ok(json) => JsValue::from_str(&json),
        Err(_) => JsValue::from_str(r#"{"code":"parse","details":{}}"#),
    }
}
