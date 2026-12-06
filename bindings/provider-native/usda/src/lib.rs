#![cfg(not(target_arch = "wasm32"))]

use std::sync::Arc;

use openfood_provider::ProviderRef;
use openfood_provider_native::export_provider;
use openfood_types::{ErrorCode, SdkError};
use openfood_usda::UsdaProvider;
use serde::Deserialize;

#[derive(Deserialize)]
#[serde(tag = "access", rename_all = "snake_case", deny_unknown_fields)]
enum Config {
    ApiKey { api_key: String },
    Proxy { base_url: String },
}

fn open(config: &[u8]) -> Result<ProviderRef, SdkError> {
    let config: Config =
        serde_json::from_slice(config).map_err(|_| SdkError::new(ErrorCode::InvalidRequest))?;
    let provider = match config {
        Config::ApiKey { api_key } => UsdaProvider::new(api_key),
        Config::Proxy { base_url } => UsdaProvider::with_proxy(&base_url),
    }?;
    Ok(Arc::new(provider))
}

export_provider!("usda", open);

#[cfg(any(target_os = "linux", target_vendor = "apple"))]
#[unsafe(no_mangle)]
pub extern "C" fn openfood_usda_native_path_v1() -> *const std::ffi::c_char {
    openfood_provider_native::plugin::linked_library_path(openfood_usda_native_path_v1)
}
