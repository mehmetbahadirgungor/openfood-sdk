use std::{collections::HashMap, sync::Mutex, time::Duration};

use pyo3::{PyTraverseError, PyVisit, create_exception, exceptions::PyException, prelude::*};
use pyo3_async_runtimes::tokio::{future_into_py, into_future};

create_exception!(openfood_poc_python, ProviderError, PyException);
create_exception!(openfood_poc_python, SearchTimeout, PyException);

#[pyclass(weakref)]
#[derive(Default)]
struct Client {
    providers: Mutex<HashMap<String, Py<PyAny>>>,
}

#[pymethods]
impl Client {
    #[new]
    fn new() -> Self {
        Self::default()
    }

    fn __traverse__(&self, visit: PyVisit<'_>) -> Result<(), PyTraverseError> {
        for provider in self.providers.lock().unwrap().values() {
            visit.call(provider)?;
        }
        Ok(())
    }

    fn __clear__(&self) {
        let providers = std::mem::take(&mut *self.providers.lock().unwrap());
        drop(providers);
    }

    fn register(&self, id: String, provider: Py<PyAny>) -> bool {
        use std::collections::hash_map::Entry;
        let mut providers = self.providers.lock().unwrap();
        if let Entry::Vacant(entry) = providers.entry(id) {
            entry.insert(provider);
            return true;
        }
        false
    }

    fn remove(&self, id: &str) -> bool {
        let removed = self.providers.lock().unwrap().remove(id);
        removed.is_some()
    }

    fn search<'py>(
        &self,
        py: Python<'py>,
        id: &str,
        query: String,
        timeout_ms: u64,
    ) -> PyResult<Bound<'py, PyAny>> {
        let provider = self
            .providers
            .lock()
            .unwrap()
            .get(id)
            .map(|p| p.clone_ref(py));
        let task = provider
            .map(|provider| -> PyResult<_> {
                let loop_ = py.import("asyncio")?.call_method0("get_running_loop")?;
                let coroutine = provider.call1(py, (query,)).map_err(provider_error)?;
                let task = loop_.call_method1("create_task", (coroutine,))?;
                let future = into_future(task.clone()).map_err(provider_error)?;
                Ok((
                    CancelTask {
                        loop_: loop_.unbind(),
                        task: task.unbind(),
                    },
                    future,
                ))
            })
            .transpose()?;
        future_into_py(py, async move {
            let (_cancel, future) =
                task.ok_or_else(|| ProviderError::new_err("unknown provider"))?;
            let result = tokio::time::timeout(Duration::from_millis(timeout_ms), future)
                .await
                .map_err(|_| SearchTimeout::new_err("provider timed out"))?
                .map_err(provider_error)?;
            Python::attach(|py| result.extract::<String>(py)).map_err(provider_error)
        })
    }
}

struct CancelTask {
    loop_: Py<PyAny>,
    task: Py<PyAny>,
}

impl Drop for CancelTask {
    fn drop(&mut self) {
        Python::attach(|py| {
            if let Ok(cancel) = self.task.bind(py).getattr("cancel") {
                let _ = self
                    .loop_
                    .call_method1(py, "call_soon_threadsafe", (cancel,));
            }
        });
    }
}

fn provider_error(error: PyErr) -> PyErr {
    ProviderError::new_err(error.to_string())
}

#[pymodule]
fn openfood_poc_python(module: &Bound<'_, PyModule>) -> PyResult<()> {
    module.add_class::<Client>()?;
    module.add("ProviderError", module.py().get_type::<ProviderError>())?;
    module.add("SearchTimeout", module.py().get_type::<SearchTimeout>())?;
    Ok(())
}
