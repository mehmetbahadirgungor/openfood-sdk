use std::{
    future::Future,
    pin::Pin,
    process,
    sync::{
        Condvar, Mutex,
        atomic::{AtomicU32, Ordering::Relaxed},
    },
};

use openfood::{ErrorCode, SdkError};
use pyo3::prelude::*;
use pyo3_async_runtimes::{TaskLocals, generic};
use tokio::{runtime, task};

use crate::py_error;

struct RuntimeState {
    workers: Option<Workers>,
    operation_handle: Option<runtime::Handle>,
    completion_handle: Option<runtime::Handle>,
    admissions: usize,
    operations: usize,
    closed: bool,
}

struct Workers {
    operations: runtime::Runtime,
    completions: runtime::Runtime,
}

static STATE: Mutex<RuntimeState> = Mutex::new(RuntimeState {
    workers: None,
    operation_handle: None,
    completion_handle: None,
    admissions: 0,
    operations: 0,
    closed: false,
});
static DRAINED: Condvar = Condvar::new();
static OWNER_PROCESS: AtomicU32 = AtomicU32::new(0);

fn owns_runtime() -> bool {
    let pid = process::id();
    match OWNER_PROCESS.compare_exchange(0, pid, Relaxed, Relaxed) {
        Ok(_) => true,
        Err(owner) => owner == pid,
    }
}

// Creating a Python future can call back into the binding. Reserve admission
// until its task is submitted, without holding a mutex while calling Python.
struct Admission;

impl Admission {
    fn acquire() -> PyResult<Self> {
        if !owns_runtime() {
            return Err(py_error(SdkError::new(ErrorCode::ClientClosed)));
        }
        let mut state = STATE.lock().expect("Python runtime lock poisoned");
        if state.closed {
            return Err(py_error(SdkError::new(ErrorCode::ClientClosed)));
        }
        if state.workers.is_none() {
            let operations = runtime::Builder::new_multi_thread().enable_all().build()?;
            let completions = runtime::Builder::new_current_thread().build()?;
            state.operation_handle = Some(operations.handle().clone());
            state.completion_handle = Some(completions.handle().clone());
            state.workers = Some(Workers {
                operations,
                completions,
            });
        }
        state.admissions += 1;
        Ok(Self)
    }
}

impl Drop for Admission {
    fn drop(&mut self) {
        if OWNER_PROCESS.load(Relaxed) != process::id() {
            return;
        }
        let mut state = STATE.lock().expect("Python runtime lock poisoned");
        state.admissions -= 1;
        if state.closed && state.admissions == 0 {
            DRAINED.notify_one();
        }
    }
}

struct Operation;

impl Drop for Operation {
    fn drop(&mut self) {
        let mut state = STATE.lock().expect("Python runtime lock poisoned");
        state.operations -= 1;
        if state.closed && state.operations == 0 {
            DRAINED.notify_one();
        }
    }
}

struct Tracked<F> {
    future: F,
    _operation: Operation,
}

impl<F: Future<Output = ()>> Tracked<F> {
    async fn run(self) {
        // Drop the future and the Python values it owns before the operation
        // guard, even if Tokio cancels this job before its first poll.
        self.future.await;
    }
}

struct PythonRuntime;

tokio::task_local! {
    static TASK_LOCALS: TaskLocals;
}

impl generic::Runtime for PythonRuntime {
    type JoinError = task::JoinError;
    type JoinHandle = task::JoinHandle<()>;

    fn spawn<F: Future<Output = ()> + Send + 'static>(future: F) -> Self::JoinHandle {
        let (handle, operation) = {
            let mut state = STATE.lock().expect("Python runtime lock poisoned");
            let handle = state
                .operation_handle
                .as_ref()
                .expect("operation runtime")
                .clone();
            state.operations += 1;
            (handle, Operation)
        };
        handle.spawn(
            Tracked {
                future,
                _operation: operation,
            }
            .run(),
        )
    }

    fn spawn_blocking<F: FnOnce() + Send + 'static>(function: F) -> Self::JoinHandle {
        let handle = STATE
            .lock()
            .expect("Python runtime lock poisoned")
            .completion_handle
            .as_ref()
            .expect("completion runtime")
            .clone();
        handle.spawn_blocking(function)
    }
}

impl generic::ContextExt for PythonRuntime {
    fn scope<F, R>(locals: TaskLocals, future: F) -> Pin<Box<dyn Future<Output = R> + Send>>
    where
        F: Future<Output = R> + Send + 'static,
    {
        Box::pin(TASK_LOCALS.scope(locals, future))
    }

    fn get_task_locals() -> Option<TaskLocals> {
        TASK_LOCALS.try_with(Clone::clone).ok()
    }
}

pub(crate) fn get_current_locals(py: Python<'_>) -> PyResult<TaskLocals> {
    generic::get_current_locals::<PythonRuntime>(py)
}

pub(crate) fn future_into_py<F, T>(py: Python<'_>, future: F) -> PyResult<Bound<'_, PyAny>>
where
    F: Future<Output = PyResult<T>> + Send + 'static,
    T: for<'py> IntoPyObject<'py> + Send + 'static,
{
    let _admission = Admission::acquire()?;
    generic::future_into_py::<PythonRuntime, _, _>(py, future)
}

#[pyfunction]
fn shutdown(py: Python<'_>) {
    // A forked child inherits the state and exit hook without the workers.
    // It must never lock or join a runtime that belongs to its parent.
    if !owns_runtime() {
        return;
    }
    py.detach(|| {
        let workers = {
            let mut state = STATE.lock().expect("Python runtime lock poisoned");
            if state.closed {
                return;
            }
            state.closed = true;
            DRAINED
                .wait_while(state, |state| state.admissions != 0)
                .expect("Python runtime lock poisoned")
                .workers
                .take()
        };

        // CPython runs atexit before it starts rejecting worker GIL access.
        if let Some(Workers {
            operations,
            completions,
        }) = workers
        {
            // Cancel pending operations without waiting for native-only work
            // such as an OS DNS query. Wait for every Python-capable task we
            // submitted to that runtime before closing the completion pool.
            operations.shutdown_background();
            {
                let mut state = DRAINED
                    .wait_while(
                        STATE.lock().expect("Python runtime lock poisoned"),
                        |state| state.operations != 0,
                    )
                    .expect("Python runtime lock poisoned");
                state.operation_handle = None;
                state.completion_handle = None;
            }
            // Only PyO3 completion jobs use this pool. They may still be
            // inside asyncio's wakeup after delivering the future's result.
            drop(completions);
        }
    });
}

pub(crate) fn register_shutdown(py: Python<'_>) -> PyResult<()> {
    py.import("atexit")?
        .call_method1("register", (wrap_pyfunction!(shutdown, py)?,))?;
    Ok(())
}
