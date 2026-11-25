use std::{
    collections::HashMap,
    future::Future,
    pin::Pin,
    sync::{Arc, Mutex},
};

use async_trait::async_trait;
use futures::FutureExt;
use openfood_comparison_core::{
    Cancellation as CoreCancellation, Client as CoreClient, Food, FoodProvider, ProviderFailure,
    normalize_gtin, parse_custom_json, process_documents as process_core_documents,
};
use pyo3::{
    PyTraverseError, PyVisit, create_exception,
    exceptions::{PyException, PyRuntimeError},
    prelude::*,
    types::PyDict,
};
use pyo3_async_runtimes::{TaskLocals, into_future_with_locals, tokio::future_into_py};

create_exception!(_native, ProviderError, PyException);

type ProviderFuture = Pin<Box<dyn Future<Output = Result<Vec<Food>, ProviderFailure>> + Send>>;

struct PendingProvider {
    id: String,
}

#[async_trait]
impl FoodProvider for PendingProvider {
    async fn search(
        &self,
        _query: &str,
        _cancellation: CoreCancellation,
        _operation_id: u64,
    ) -> Result<Vec<Food>, ProviderFailure> {
        Err(ProviderFailure::new(
            "provider",
            format!("custom provider {} was not prepared", self.id),
        ))
    }
}

struct PythonProvider {
    id: String,
    callback: Py<PyAny>,
    event_loop: Py<PyAny>,
    task_locals: TaskLocals,
}

struct CancelConcurrentFuture {
    future: Py<PyAny>,
    completed: bool,
}

impl Drop for CancelConcurrentFuture {
    fn drop(&mut self) {
        if !self.completed {
            Python::attach(|py| {
                let _ = self.future.bind(py).call_method0("cancel");
            });
        }
    }
}

fn provider_failure(error: impl ToString) -> ProviderFailure {
    ProviderFailure::new("provider", error.to_string())
}

#[async_trait]
impl FoodProvider for PythonProvider {
    async fn search(
        &self,
        query: &str,
        cancellation: CoreCancellation,
        _operation_id: u64,
    ) -> Result<Vec<Food>, ProviderFailure> {
        let (future, concurrent_future): (ProviderFuture, Py<PyAny>) =
            Python::attach(|py| -> PyResult<_> {
                let coroutine = self.callback.bind(py).call1((query.to_owned(),))?;
                let asyncio = py.import("asyncio")?;
                let concurrent = asyncio.call_method1(
                    "run_coroutine_threadsafe",
                    (coroutine, self.event_loop.bind(py)),
                )?;
                let wrap_kwargs = PyDict::new(py);
                wrap_kwargs.set_item("loop", self.event_loop.bind(py))?;
                let wrapped = asyncio.call_method(
                    "wrap_future",
                    (concurrent.clone(),),
                    Some(&wrap_kwargs),
                )?;
                let python_future = into_future_with_locals(&self.task_locals, wrapped)?;
                let id = self.id.clone();
                let future = async move {
                    let value = python_future.await.map_err(provider_failure)?;
                    let encoded = Python::attach(|py| -> PyResult<String> {
                        py.import("json")?
                            .call_method1("dumps", (value.bind(py),))?
                            .extract()
                    })
                    .map_err(provider_failure)?;
                    parse_custom_json(&encoded, &id)
                }
                .boxed();
                Ok((future, concurrent.unbind()))
            })
            .map_err(provider_failure)?;
        let mut cancellation_guard = CancelConcurrentFuture {
            future: concurrent_future,
            completed: false,
        };
        let value = tokio::select! {
            result = future => result?,
            _ = cancellation.cancelled() => {
                return Err(ProviderFailure::new("cancelled", "custom provider operation was cancelled"));
            },
        };
        cancellation_guard.completed = true;
        Ok(value)
    }
}

#[pyclass(weakref)]
struct Client {
    core: Arc<CoreClient>,
    callbacks: Mutex<HashMap<String, Py<PyAny>>>,
}

#[pymethods]
impl Client {
    #[new]
    #[pyo3(signature=(base_url, timeout_ms=1000, cache_ttl_ms=1000, cache_capacity=128))]
    fn new(
        base_url: String,
        timeout_ms: u64,
        cache_ttl_ms: u64,
        cache_capacity: usize,
    ) -> PyResult<Self> {
        let core = CoreClient::new(&base_url, timeout_ms, cache_ttl_ms, cache_capacity)
            .map_err(|error| PyRuntimeError::new_err(error.message))?;
        Ok(Self {
            core,
            callbacks: Mutex::new(HashMap::new()),
        })
    }

    fn __traverse__(&self, visit: PyVisit<'_>) -> Result<(), PyTraverseError> {
        if let Ok(callbacks) = self.callbacks.lock() {
            for callback in callbacks.values() {
                visit.call(callback)?;
            }
        }
        Ok(())
    }

    fn __clear__(&self) {
        if let Ok(mut callbacks) = self.callbacks.lock() {
            callbacks.clear();
        }
    }

    fn register(&self, id: String, callback: Py<PyAny>) -> PyResult<bool> {
        let registered = self
            .core
            .register(id.clone(), Arc::new(PendingProvider { id: id.clone() }))
            .map_err(|error| PyRuntimeError::new_err(error.message))?;
        if registered {
            self.callbacks
                .lock()
                .map_err(|_| PyRuntimeError::new_err("provider callback lock poisoned"))?
                .insert(id, callback);
        }
        Ok(registered)
    }

    fn remove(&self, id: &str) -> bool {
        let removed = self.core.remove(id).unwrap_or(false);
        if let Ok(mut callbacks) = self.callbacks.lock() {
            callbacks.remove(id);
        }
        removed
    }

    fn clear_cache(&self) -> PyResult<()> {
        self.core
            .clear_cache()
            .map_err(|error| PyRuntimeError::new_err(error.message))
    }

    #[pyo3(signature=(query, provider_ids=None, use_cache=true, timeout_ms=1000))]
    fn search<'py>(
        &self,
        py: Python<'py>,
        query: String,
        provider_ids: Option<Vec<String>>,
        use_cache: bool,
        timeout_ms: u64,
    ) -> PyResult<Bound<'py, PyAny>> {
        let event_loop = py.import("asyncio")?.call_method0("get_running_loop")?;
        let task_locals = TaskLocals::new(event_loop.clone());
        let event_loop = event_loop.unbind();
        let ids = provider_ids
            .clone()
            .unwrap_or_else(|| self.core.provider_ids().unwrap_or_default());
        let callback_snapshot = {
            let callbacks = self
                .callbacks
                .lock()
                .map_err(|_| PyRuntimeError::new_err("provider callback lock poisoned"))?;
            ids.iter()
                .filter_map(|id| {
                    callbacks
                        .get(id)
                        .map(|callback| (id.clone(), callback.clone_ref(py)))
                })
                .collect::<Vec<_>>()
        };
        let mut overrides = HashMap::new();
        for (id, callback) in callback_snapshot {
            overrides.insert(
                id.clone(),
                Arc::new(PythonProvider {
                    id,
                    callback,
                    event_loop: event_loop.clone_ref(py),
                    task_locals: task_locals.clone(),
                }) as Arc<dyn FoodProvider>,
            );
        }
        let core = self.core.clone();
        let cancellation = CoreCancellation::new();
        future_into_py(py, async move {
            let result = core
                .search_cancellable(
                    query,
                    provider_ids,
                    use_cache,
                    timeout_ms,
                    cancellation,
                    overrides,
                )
                .await
                .map_err(|error| {
                    ProviderError::new_err(format!("{}: {}", error.code, error.message))
                })?;
            serde_json::to_string(&result)
                .map_err(|error| PyRuntimeError::new_err(error.to_string()))
        })
    }
}

#[pymodule]
fn _native(module: &Bound<'_, PyModule>) -> PyResult<()> {
    module.add_class::<Client>()?;
    module.add("ProviderError", module.py().get_type::<ProviderError>())?;
    module.add_function(wrap_pyfunction!(normalize_gtin_py, module)?)?;
    module.add_function(wrap_pyfunction!(process_documents_py, module)?)?;
    Ok(())
}

#[pyfunction(name = "normalize_gtin")]
fn normalize_gtin_py(value: &str) -> Option<String> {
    normalize_gtin(value)
}

#[pyfunction(name = "process_documents")]
fn process_documents_py(off_json: &str, usda_json: &str) -> PyResult<String> {
    let groups = process_core_documents(off_json, usda_json)
        .map_err(|error| PyRuntimeError::new_err(error.message))?;
    serde_json::to_string(&groups).map_err(|error| PyRuntimeError::new_err(error.to_string()))
}
