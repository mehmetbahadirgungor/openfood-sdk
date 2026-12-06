#[path = "web/wasm_callback.rs"]
mod wasm_callback;
#[path = "web/wasm_provider.rs"]
mod wasm_provider;

use std::rc::Rc;

use js_sys::{Error, Function};
use wasm_bindgen::prelude::*;

type Result<T> = std::result::Result<T, JsValue>;
use crate::model_wire::{self, PartialResult, provider_info};
use openfood::{
    BarcodeRequest, BatchRequest, CancellationToken, ClientLifecycle, Gtin, IdRequest,
    OpenFoodClient, ProviderCapabilities, QueryOptions, ResilienceConfig, SdkError,
    SearchPage as CoreSearchPage, SearchRequest,
};
use openfood_client_wire::{client_config, diagnostics::local_diagnostics, provider_config};
use openfood_provider_wire::javascript::{decode, encode};
use serde::Serialize;

use wasm_callback::WebCallback;

#[wasm_bindgen]
pub struct Cancellation(CancellationToken);

#[wasm_bindgen]
impl Cancellation {
    #[wasm_bindgen(constructor)]
    pub fn new() -> Self {
        Self(CancellationToken::new())
    }

    #[wasm_bindgen]
    pub fn cancel(&self) {
        self.0.cancel();
    }

    #[wasm_bindgen(getter)]
    pub fn cancelled(&self) -> bool {
        self.0.is_cancelled()
    }

    #[wasm_bindgen(js_name = whenCancelled)]
    pub async fn when_cancelled(&self) -> Result<()> {
        self.0.cancelled().await;
        Ok(())
    }
}

fn operation_token(cancellation: &Cancellation) -> CancellationToken {
    cancellation.0.child_token()
}

#[wasm_bindgen]
pub struct SearchPage(CoreSearchPage);

#[wasm_bindgen]
impl SearchPage {
    #[wasm_bindgen(getter, js_name = resultJson)]
    pub fn result_json(&self) -> Result<String> {
        let result = self.0.result();
        output(&PartialResult::new(result, result.is_partial()))
    }

    #[wasm_bindgen(js_name = nextPage)]
    pub async fn next_page(&self, cancellation: &Cancellation) -> Result<Option<SearchPage>> {
        let token = operation_token(cancellation);
        let _cancel_on_drop = token.clone().drop_guard();
        local_diagnostics(self.0.next_page(&token))
            .await
            .map(|page| page.map(SearchPage))
            .map_err(error)
    }
}

#[wasm_bindgen]
pub struct Client {
    client: OpenFoodClient,
    resilience: ResilienceConfig,
}

#[wasm_bindgen]
impl Client {
    #[wasm_bindgen(constructor)]
    pub fn new(configuration: Option<String>, ranker: Option<Function>) -> Result<Self> {
        let config = client_config(configuration.as_deref()).map_err(error)?;
        let resilience = config.resilience;
        match ranker {
            Some(ranker) => OpenFoodClient::new_with_async_ranker(
                config,
                Rc::new(crate::ranking::HostRanker(WebCallback(ranker))),
            ),
            None => OpenFoodClient::new(config),
        }
        .map(|client| Self { client, resilience })
        .map_err(error)
    }

    #[wasm_bindgen(getter)]
    pub fn lifecycle(&self) -> String {
        match self.client.lifecycle() {
            ClientLifecycle::Created => "created",
            ClientLifecycle::Active => "active",
            ClientLifecycle::Closing => "closing",
            ClientLifecycle::Closed => "closed",
        }
        .to_owned()
    }

    #[wasm_bindgen]
    pub async fn close(&self) -> Result<()> {
        self.client.close().await;
        Ok(())
    }

    #[wasm_bindgen(js_name = registerWeb)]
    pub fn register_web(
        &self,
        id: String,
        identify: Function,
        open: Function,
        configuration: String,
        policy: Option<String>,
    ) -> Result<()> {
        model_wire::validate_registration(&self.client, &id).map_err(error)?;
        let (config, limits) =
            provider_config(policy.as_deref(), self.resilience).map_err(error)?;
        if limits.max_cache_ttl.is_some() || limits.quota.is_some() {
            return Err(invalid_input(()));
        }
        let provider = wasm_provider::load(&id, &identify, &open, &configuration).map_err(error)?;
        self.client
            .register_provider_with_config(provider, config)
            .map_err(error)
    }

    #[wasm_bindgen(js_name = registerHost)]
    pub fn register_host(
        &self,
        id: String,
        capabilities: String,
        function: Function,
        policy: Option<String>,
    ) -> Result<()> {
        model_wire::validate_registration(&self.client, &id).map_err(error)?;
        let capabilities: ProviderCapabilities = decode(&capabilities).map_err(invalid_input)?;
        let (config, limits) =
            provider_config(policy.as_deref(), self.resilience).map_err(error)?;
        let callback = WebCallback(function);
        self.client
            .register_provider_with_config(
                Rc::new(crate::provider::HostProvider {
                    id,
                    capabilities,
                    limits,
                    callback,
                }),
                config,
            )
            .map_err(error)
    }

    #[wasm_bindgen(js_name = removeProvider)]
    pub fn remove_provider(&self, id: String) -> Result<()> {
        self.client.remove_provider(&id).map(drop).map_err(error)
    }

    #[wasm_bindgen(js_name = enableProvider)]
    pub fn enable_provider(&self, id: String) -> Result<()> {
        self.client.enable_provider(&id).map_err(error)
    }

    #[wasm_bindgen(js_name = disableProvider)]
    pub fn disable_provider(&self, id: String) -> Result<()> {
        self.client.disable_provider(&id).map_err(error)
    }

    #[wasm_bindgen(js_name = setProviderPriority)]
    pub fn set_provider_priority(&self, id: String, priority: f64) -> Result<()> {
        let priority = model_wire::priority(priority).map_err(error)?;
        self.client
            .set_provider_priority(&id, priority)
            .map_err(error)
    }

    #[wasm_bindgen(js_name = providersJson)]
    pub fn providers_json(&self) -> Result<String> {
        output(
            &self
                .client
                .providers()
                .into_iter()
                .map(provider_info)
                .collect::<Vec<_>>(),
        )
    }

    #[wasm_bindgen(js_name = getProviderJson)]
    pub fn get_provider_json(&self, id: String) -> Result<Option<String>> {
        self.client
            .get_provider(&id)
            .map(|info| output(&provider_info(info)))
            .transpose()
    }

    #[wasm_bindgen(js_name = clearCache)]
    pub fn clear_cache(&self) -> Result<()> {
        self.client.clear_cache().map_err(error)
    }

    #[wasm_bindgen]
    pub async fn search(
        &self,
        query: String,
        query_options: Option<String>,
        cancellation: &Cancellation,
    ) -> Result<SearchPage> {
        let request = SearchRequest {
            query,
            options: options(query_options.as_deref())?,
        };
        let token = operation_token(cancellation);
        let _cancel_on_drop = token.clone().drop_guard();
        local_diagnostics(self.client.search(request, &token))
            .await
            .map(SearchPage)
            .map_err(error)
    }

    #[wasm_bindgen(js_name = getByBarcode)]
    pub async fn get_by_barcode(
        &self,
        barcode: String,
        query_options: Option<String>,
        cancellation: &Cancellation,
    ) -> Result<String> {
        let request = BarcodeRequest {
            gtin: Gtin::parse(&barcode).map_err(invalid_input)?,
            options: options(query_options.as_deref())?,
        };
        let token = operation_token(cancellation);
        let _cancel_on_drop = token.clone().drop_guard();
        let result = local_diagnostics(self.client.get_by_barcode(request, &token))
            .await
            .map_err(error)?;
        output(&PartialResult::new(&result, result.is_partial()))
    }

    #[wasm_bindgen(js_name = getById)]
    pub async fn get_by_id(
        &self,
        provider_id: String,
        external_id: String,
        query_options: Option<String>,
        cancellation: &Cancellation,
    ) -> Result<String> {
        let request = IdRequest {
            provider_id,
            external_id,
            options: options(query_options.as_deref())?,
        };
        let token = operation_token(cancellation);
        let _cancel_on_drop = token.clone().drop_guard();
        let result = local_diagnostics(self.client.get_by_id(request, &token))
            .await
            .map_err(error)?;
        output(&PartialResult::new(&result, result.is_partial()))
    }

    #[wasm_bindgen(js_name = getBatch)]
    pub async fn get_batch(
        &self,
        provider_id: String,
        external_ids: Vec<String>,
        query_options: Option<String>,
        cancellation: &Cancellation,
    ) -> Result<String> {
        let request = BatchRequest {
            provider_id,
            external_ids,
            options: options(query_options.as_deref())?,
        };
        let token = operation_token(cancellation);
        let _cancel_on_drop = token.clone().drop_guard();
        let result = local_diagnostics(self.client.get_batch(request, &token))
            .await
            .map_err(error)?;
        output(&PartialResult::new(&result, result.is_partial()))
    }
}

#[wasm_bindgen(js_name = normalizeFoodJson)]
pub fn normalize_food_json(food: String) -> Result<String> {
    model_wire::normalize(&food).map_err(error)
}

#[wasm_bindgen(js_name = openfoodAbiVersion)]
pub fn openfood_abi_version() -> u16 {
    1
}

#[wasm_bindgen(js_name = convertUnit)]
pub fn convert_unit(amount: f64, source: String, target: String) -> Result<f64> {
    model_wire::convert(amount, source, target).map_err(error)
}

#[wasm_bindgen(js_name = calculateNutrition)]
pub fn calculate_nutrition(nutrition: String, amount: f64, unit: String) -> Result<String> {
    model_wire::calculate(&nutrition, amount, unit).map_err(error)
}

fn error(failure: SdkError) -> JsValue {
    let reason = encode(&failure).unwrap_or_else(|_| String::from(r#"{"code":"parse"}"#));
    Error::new(&reason).into()
}

fn invalid_input(failure: impl Sized) -> JsValue {
    error(model_wire::invalid_input(failure))
}

fn output(value: &impl Serialize) -> Result<String> {
    model_wire::output(value).map_err(error)
}

fn options(text: Option<&str>) -> Result<QueryOptions> {
    model_wire::options(text).map_err(error)
}
