//! USDA FoodData Central WebAssembly guest for the OpenFood provider ABI.

#![cfg(target_arch = "wasm32")]
#![forbid(unsafe_code)]

use openfood_provider_web::WebProvider;
use openfood_usda::UsdaProvider;
use serde::Deserialize;
use wasm_bindgen::prelude::*;

#[derive(Deserialize)]
#[serde(tag = "access", rename_all = "snake_case", deny_unknown_fields)]
enum Config {
    Proxy { base_url: String },
}

#[wasm_bindgen]
pub fn openfood_provider_id() -> String {
    "usda".to_owned()
}

#[wasm_bindgen]
pub fn openfood_provider_open(configuration_json: &str) -> Result<WebProvider, JsValue> {
    WebProvider::open(configuration_json, |config: Config| match config {
        Config::Proxy { base_url } => UsdaProvider::with_proxy(&base_url),
    })
}
