use js_sys::{Function, Promise};
use openfood::{CancellationToken, ErrorCode, SdkError, async_trait};
use wasm_bindgen::JsValue;
use wasm_bindgen_futures::JsFuture;

use super::Cancellation;
use crate::bridge_callback::{HostCallback, parse_error};

pub(super) struct WebCallback(pub(super) Function);

#[async_trait(?Send)]
impl HostCallback for WebCallback {
    async fn invoke(
        &self,
        request: String,
        cancellation: &CancellationToken,
    ) -> Result<String, SdkError> {
        let token = cancellation.child_token();
        let _cancel_on_drop = token.clone().drop_guard();
        if token.is_cancelled() {
            return Err(SdkError::new(ErrorCode::Cancelled));
        }
        let response = self.0.call2(
            &JsValue::UNDEFINED,
            &JsValue::from_str(&request),
            &Cancellation(token).into(),
        );
        JsFuture::from(Promise::resolve(&response.map_err(parse_error)?))
            .await
            .map_err(parse_error)?
            .as_string()
            .ok_or_else(|| parse_error(()))
    }
}
