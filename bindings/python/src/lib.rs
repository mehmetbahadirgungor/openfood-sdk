//! Internal PyO3 API for the Python OpenFood package.

#![cfg(not(target_arch = "wasm32"))]

mod callback;
mod provider;
mod ranking;
mod runtime;

use std::{
    collections::BTreeMap,
    path::PathBuf,
    sync::{Arc, Mutex},
};

use openfood::{
    BarcodeRequest, BatchRequest, CancellationToken, ClientLifecycle, ErrorCode, Food,
    FoodIdentity, Gtin, IdRequest, InvalidRequestReason, Nutrition, NutritionError, OpenFoodClient,
    ProviderCapabilities, ProviderInfo, ProviderStatus, QueryOptions, ResilienceConfig, SdkError,
    SearchPage, SearchRequest, Timestamp, Unit, UnitError,
};
use openfood_client_wire::{client_config, diagnostics::local_diagnostics, provider_config};
use pyo3::{
    PyTraverseError, PyVisit, create_exception, exceptions::PyException, prelude::*,
    types::PyString,
};
use serde::Serialize;
use serde_json::{Value, json};

use provider::PythonProvider;
use ranking::PythonRanker;
use runtime::future_into_py;

create_exception!(_native, NativeError, PyException);

#[pyclass(name = "CancellationToken", frozen, module = "openfood._native")]
struct NativeCancellation(CancellationToken);

#[pymethods]
impl NativeCancellation {
    #[new]
    fn new() -> Self {
        Self(CancellationToken::new())
    }

    fn cancel(&self) {
        self.0.cancel();
    }

    #[getter]
    fn is_cancelled(&self) -> bool {
        self.0.is_cancelled()
    }

    fn when_cancelled<'py>(&self, py: Python<'py>) -> PyResult<Bound<'py, PyAny>> {
        let token = self.0.clone();
        future_into_py(py, async move {
            token.cancelled().await;
            Ok(())
        })
    }
}

fn operation_token(cancellation: Option<&NativeCancellation>) -> CancellationToken {
    cancellation.map_or_else(CancellationToken::new, |token| token.0.child_token())
}

#[pyclass(name = "SearchPage", frozen, module = "openfood._native")]
struct NativeSearchPage(Page);

enum Page {
    Terminal(String),
    Continuation {
        page: Arc<SearchPage>,
        owner: Py<NativeClient>,
    },
}

impl NativeSearchPage {
    fn from_page(page: SearchPage, owner: Py<NativeClient>) -> PyResult<Self> {
        // A completed asyncio future may retain its result. Only a live cursor
        // needs that result to keep the client and its Python callbacks alive.
        if page.result().has_next_page() {
            Ok(Self(Page::Continuation {
                page: Arc::new(page),
                owner,
            }))
        } else {
            Ok(Self(Page::Terminal(encode(page.result())?)))
        }
    }
}

#[pymethods]
impl NativeSearchPage {
    fn __traverse__(&self, visit: PyVisit<'_>) -> Result<(), PyTraverseError> {
        // The Rust page retains a client and its Python callbacks. Trace the
        // owning Python client so a cycle through a continuation is collectible.
        if let Page::Continuation { owner, .. } = &self.0 {
            visit.call(owner)?;
        }
        Ok(())
    }

    #[getter]
    fn result_json<'py>(&self, py: Python<'py>) -> PyResult<Bound<'py, PyString>> {
        match &self.0 {
            Page::Terminal(json) => Ok(PyString::new(py, json)),
            Page::Continuation { page, .. } => Ok(PyString::new(py, &encode(page.result())?)),
        }
    }

    #[pyo3(signature = (cancellation=None))]
    fn next_page<'py>(
        &self,
        py: Python<'py>,
        cancellation: Option<&NativeCancellation>,
    ) -> PyResult<Bound<'py, PyAny>> {
        let Page::Continuation { page, owner } = &self.0 else {
            return future_into_py(py, async { Ok(None::<Self>) });
        };
        let page = page.clone();
        let owner = owner.clone_ref(py);
        let token = operation_token(cancellation);
        future_into_py(py, async move {
            let _cancel_on_drop = token.clone().drop_guard();
            local_diagnostics(page.next_page(&token))
                .await
                .map_err(py_error)?
                .map(|page| Self::from_page(page, owner))
                .transpose()
        })
    }
}

#[pyclass(name = "Client", frozen, module = "openfood._native")]
struct NativeClient {
    client: OpenFoodClient,
    callbacks: Arc<Mutex<BTreeMap<String, Arc<PythonProvider>>>>,
    ranker: Option<Arc<PythonRanker>>,
    resilience: ResilienceConfig,
}

#[pymethods]
impl NativeClient {
    #[new]
    #[pyo3(signature = (config_json=None, ranker=None))]
    fn new(config_json: Option<&str>, ranker: Option<Py<PyAny>>) -> PyResult<Self> {
        let config = client_config(config_json).map_err(py_error)?;
        let resilience = config.resilience;
        let ranker = ranker.map(|callback| Arc::new(PythonRanker::new(callback)));
        let client = match &ranker {
            Some(ranker) => OpenFoodClient::new_with_async_ranker(config, ranker.clone()),
            None => OpenFoodClient::new(config),
        }
        .map_err(py_error)?;
        Ok(Self {
            client,
            callbacks: Arc::default(),
            ranker,
            resilience,
        })
    }

    fn __traverse__(&self, visit: PyVisit<'_>) -> Result<(), PyTraverseError> {
        for provider in self
            .callbacks
            .lock()
            .expect("callback registry lock poisoned")
            .values()
        {
            visit.call(&provider.callback)?;
        }
        if let Some(ranker) = &self.ranker {
            ranker.traverse(&visit)?;
        }
        Ok(())
    }

    fn __clear__(&self) {
        let callbacks = std::mem::take(
            &mut *self
                .callbacks
                .lock()
                .expect("callback registry lock poisoned"),
        );
        for id in callbacks.keys() {
            let _ = self.client.remove_provider(id);
        }
        if let Some(ranker) = &self.ranker {
            ranker.clear();
        }
    }

    #[getter]
    fn lifecycle(&self) -> &'static str {
        match self.client.lifecycle() {
            ClientLifecycle::Created => "created",
            ClientLifecycle::Active => "active",
            ClientLifecycle::Closing => "closing",
            ClientLifecycle::Closed => "closed",
        }
    }

    fn close<'py>(&self, py: Python<'py>) -> PyResult<Bound<'py, PyAny>> {
        let client = self.client.clone();
        let callbacks = self.callbacks.clone();
        let ranker = self.ranker.clone();
        future_into_py(py, async move {
            client.close().await;
            let callbacks =
                std::mem::take(&mut *callbacks.lock().expect("callback registry lock poisoned"));
            drop(callbacks);
            if let Some(ranker) = ranker {
                ranker.clear();
            }
            Ok(())
        })
    }

    #[pyo3(signature = (id, path, configuration, policy_json=None))]
    fn register_native(
        &self,
        py: Python<'_>,
        id: &str,
        path: PathBuf,
        configuration: &str,
        policy_json: Option<&str>,
    ) -> PyResult<()> {
        py.detach(|| {
            if matches!(
                self.client.lifecycle(),
                ClientLifecycle::Closing | ClientLifecycle::Closed
            ) {
                return Err(SdkError::new(ErrorCode::ClientClosed));
            }
            FoodIdentity::validate_provider_id(id)
                .map_err(|_| SdkError::invalid_request(InvalidRequestReason::InvalidProviderId))?;
            if self.client.get_provider(id).is_some() {
                return Err(SdkError::invalid_request(
                    InvalidRequestReason::DuplicateProvider,
                ));
            }
            let (config, limits) = provider_config(policy_json, self.resilience)?;
            if limits.max_cache_ttl.is_some() || limits.quota.is_some() {
                return Err(SdkError::new(ErrorCode::InvalidRequest));
            }
            // SAFETY: the Python package selects a trusted library installed with the application.
            let provider = unsafe {
                openfood_provider_native::load_provider(&path, id, configuration.as_bytes())?
            };
            self.client.register_provider_with_config(provider, config)
        })
        .map_err(py_error)
    }

    #[pyo3(signature = (id, capabilities_json, callback, policy_json=None))]
    fn register_provider(
        &self,
        id: String,
        capabilities_json: &str,
        callback: Py<PyAny>,
        policy_json: Option<&str>,
    ) -> PyResult<()> {
        let capabilities: ProviderCapabilities =
            serde_json::from_str(capabilities_json).map_err(invalid_input)?;
        let (config, limits) = provider_config(policy_json, self.resilience).map_err(py_error)?;
        let provider = Arc::new(PythonProvider {
            id: id.clone(),
            capabilities,
            limits,
            callback,
        });
        let mut callbacks = self
            .callbacks
            .lock()
            .expect("callback registry lock poisoned");
        self.client
            .register_provider_with_config(provider.clone(), config)
            .map_err(py_error)?;
        callbacks.insert(id, provider);
        Ok(())
    }

    fn remove_provider(&self, id: &str) -> PyResult<()> {
        let removed = {
            let mut callbacks = self
                .callbacks
                .lock()
                .expect("callback registry lock poisoned");
            let provider = self.client.remove_provider(id).map_err(py_error)?;
            (provider, callbacks.remove(id))
        };
        drop(removed);
        Ok(())
    }

    fn disable_provider(&self, id: &str) -> PyResult<()> {
        self.client.disable_provider(id).map_err(py_error)
    }

    fn enable_provider(&self, id: &str) -> PyResult<()> {
        self.client.enable_provider(id).map_err(py_error)
    }

    fn set_provider_priority(&self, id: &str, priority: i32) -> PyResult<()> {
        self.client
            .set_provider_priority(id, priority)
            .map_err(py_error)
    }

    fn providers_json(&self) -> PyResult<String> {
        encode(
            &self
                .client
                .providers()
                .into_iter()
                .map(provider_info)
                .collect::<Vec<_>>(),
        )
    }

    fn get_provider_json(&self, id: &str) -> PyResult<Option<String>> {
        self.client
            .get_provider(id)
            .map(provider_info)
            .as_ref()
            .map(encode)
            .transpose()
    }

    fn clear_cache(&self) -> PyResult<()> {
        self.client.clear_cache().map_err(py_error)
    }

    #[pyo3(signature = (query, options_json=None, cancellation=None))]
    fn search<'py>(
        slf: PyRef<'py, Self>,
        py: Python<'py>,
        query: String,
        options_json: Option<&str>,
        cancellation: Option<&NativeCancellation>,
    ) -> PyResult<Bound<'py, PyAny>> {
        let client = slf.client.clone();
        let owner = slf.into_pyobject(py)?.unbind();
        let token = operation_token(cancellation);
        let request = SearchRequest {
            query,
            options: options(options_json)?,
        };
        future_into_py(py, async move {
            let _cancel_on_drop = token.clone().drop_guard();
            let page = local_diagnostics(client.search(request, &token))
                .await
                .map_err(py_error)?;
            NativeSearchPage::from_page(page, owner)
        })
    }

    #[pyo3(signature = (barcode, options_json=None, cancellation=None))]
    fn get_by_barcode<'py>(
        &self,
        py: Python<'py>,
        barcode: &str,
        options_json: Option<&str>,
        cancellation: Option<&NativeCancellation>,
    ) -> PyResult<Bound<'py, PyAny>> {
        let client = self.client.clone();
        let token = operation_token(cancellation);
        let request = BarcodeRequest {
            gtin: Gtin::parse(barcode).map_err(invalid_input)?,
            options: options(options_json)?,
        };
        future_into_py(py, async move {
            let _cancel_on_drop = token.clone().drop_guard();
            encode(
                &local_diagnostics(client.get_by_barcode(request, &token))
                    .await
                    .map_err(py_error)?,
            )
        })
    }

    #[pyo3(signature = (provider, external_id, options_json=None, cancellation=None))]
    fn get_by_id<'py>(
        &self,
        py: Python<'py>,
        provider: String,
        external_id: String,
        options_json: Option<&str>,
        cancellation: Option<&NativeCancellation>,
    ) -> PyResult<Bound<'py, PyAny>> {
        let client = self.client.clone();
        let token = operation_token(cancellation);
        let request = IdRequest {
            provider_id: provider,
            external_id,
            options: options(options_json)?,
        };
        future_into_py(py, async move {
            let _cancel_on_drop = token.clone().drop_guard();
            encode(
                &local_diagnostics(client.get_by_id(request, &token))
                    .await
                    .map_err(py_error)?,
            )
        })
    }

    #[pyo3(signature = (provider, external_ids, options_json=None, cancellation=None))]
    fn get_batch<'py>(
        &self,
        py: Python<'py>,
        provider: String,
        external_ids: Vec<String>,
        options_json: Option<&str>,
        cancellation: Option<&NativeCancellation>,
    ) -> PyResult<Bound<'py, PyAny>> {
        let client = self.client.clone();
        let token = operation_token(cancellation);
        let request = BatchRequest {
            provider_id: provider,
            external_ids,
            options: options(options_json)?,
        };
        future_into_py(py, async move {
            let _cancel_on_drop = token.clone().drop_guard();
            encode(
                &local_diagnostics(client.get_batch(request, &token))
                    .await
                    .map_err(py_error)?,
            )
        })
    }
}

#[pyfunction]
fn normalize_food_json(input: &str) -> PyResult<String> {
    let food: Food = serde_json::from_str(input).map_err(invalid_input)?;
    encode(&food)
}

#[pyfunction]
fn is_timestamp(input: &str) -> bool {
    input.parse::<Timestamp>().is_ok()
}

#[pyfunction]
fn convert_unit(amount: f64, source: String, target: String) -> PyResult<f64> {
    let from = Unit::new(source).map_err(invalid_input)?;
    let to = Unit::new(target).map_err(invalid_input)?;
    from.convert(amount, &to).map_err(|error| match error {
        UnitError::IncompatibleUnits { .. } => {
            py_error(SdkError::new(ErrorCode::UnsupportedOperation))
        }
        _ => invalid_input(error),
    })
}

#[pyfunction]
fn calculate_nutrition(nutrition_json: &str, amount: f64, unit: String) -> PyResult<String> {
    let nutrition: Nutrition = serde_json::from_str(nutrition_json).map_err(invalid_input)?;
    let unit = Unit::new(unit).map_err(invalid_input)?;
    let result = nutrition
        .calculate(amount, unit)
        .map_err(|error| match error {
            NutritionError::NoCompatibleReference => {
                py_error(SdkError::new(ErrorCode::UnsupportedOperation))
            }
            _ => invalid_input(error),
        })?;
    encode(&result)
}

fn options(json: Option<&str>) -> PyResult<QueryOptions> {
    json.map_or_else(
        || Ok(QueryOptions::default()),
        |json| serde_json::from_str(json).map_err(invalid_input),
    )
}

fn encode(value: &impl Serialize) -> PyResult<String> {
    serde_json::to_string(value).map_err(|_| py_error(SdkError::new(ErrorCode::Parse)))
}

fn invalid_input(_: impl Sized) -> PyErr {
    py_error(SdkError::new(ErrorCode::InvalidRequest))
}

fn py_error(error: SdkError) -> PyErr {
    let payload =
        serde_json::to_string(&error).unwrap_or_else(|_| r#"{"code":"parse","details":{}}"#.into());
    NativeError::new_err(payload)
}

fn provider_info(info: ProviderInfo) -> Value {
    let status = match info.status {
        ProviderStatus::Unknown => "unknown",
        ProviderStatus::Available => "available",
        ProviderStatus::Unavailable => "unavailable",
        ProviderStatus::RateLimited => "rate_limited",
    };
    json!({"id": info.id, "enabled": info.enabled, "priority": info.priority,
        "capabilities": info.capabilities, "status": status})
}

#[pymodule]
fn _native(module: &Bound<'_, PyModule>) -> PyResult<()> {
    module.add_class::<NativeClient>()?;
    module.add_class::<NativeSearchPage>()?;
    module.add_class::<NativeCancellation>()?;
    module.add("NativeError", module.py().get_type::<NativeError>())?;
    module.add_function(wrap_pyfunction!(normalize_food_json, module)?)?;
    module.add_function(wrap_pyfunction!(is_timestamp, module)?)?;
    module.add_function(wrap_pyfunction!(convert_unit, module)?)?;
    module.add_function(wrap_pyfunction!(calculate_nutrition, module)?)?;
    runtime::register_shutdown(module.py())?;
    Ok(())
}
