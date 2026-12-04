#![cfg(not(target_arch = "wasm32"))]

use std::sync::Arc;

use openfood_off::OpenFoodFacts;
use openfood_provider::ProviderRef;
use openfood_provider_native::export_provider;
use openfood_types::{ErrorCode, SdkError};
use serde::Deserialize;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Config {
    user_agent: String,
    endpoints: Option<Endpoints>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Endpoints {
    product_base: String,
    search_base: String,
}

fn open(config: &[u8]) -> Result<ProviderRef, SdkError> {
    let config: Config =
        serde_json::from_slice(config).map_err(|_| SdkError::new(ErrorCode::InvalidRequest))?;
    let provider = match config.endpoints {
        Some(endpoints) => OpenFoodFacts::with_endpoints(
            &config.user_agent,
            &endpoints.product_base,
            &endpoints.search_base,
        ),
        None => OpenFoodFacts::new(&config.user_agent),
    }?;
    Ok(Arc::new(provider))
}

export_provider!("off", open);
