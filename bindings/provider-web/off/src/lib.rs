//! Open Food Facts WebAssembly guest for the OpenFood provider ABI.

#![cfg(target_arch = "wasm32")]
#![forbid(unsafe_code)]

use openfood_off::OpenFoodFacts;
use openfood_provider_web::WebProvider;
use serde::Deserialize;
use wasm_bindgen::prelude::*;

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

#[wasm_bindgen]
pub fn openfood_provider_id() -> String {
    "off".to_owned()
}

#[wasm_bindgen]
pub fn openfood_provider_open(configuration_json: &str) -> Result<WebProvider, JsValue> {
    WebProvider::open(configuration_json, |config: Config| {
        match config.endpoints {
            Some(endpoints) => OpenFoodFacts::with_endpoints(
                &config.user_agent,
                &endpoints.product_base,
                &endpoints.search_base,
            ),
            None => OpenFoodFacts::new(&config.user_agent),
        }
    })
}
