use openfood::{CancellationToken, ErrorCode, SdkError};
use pyo3::prelude::*;
use pyo3_async_runtimes::into_future_with_locals;

use crate::{NativeCancellation, runtime::get_current_locals};

pub(crate) async fn invoke(
    callback: &Py<PyAny>,
    request: String,
    cancellation: &CancellationToken,
) -> Result<String, SdkError> {
    let token = cancellation.child_token();
    let _cancel_on_drop = token.clone().drop_guard();
    let reply = Python::attach(|py| {
        let locals = get_current_locals(py)?;
        let signal = Py::new(py, NativeCancellation(token))?;
        let coroutine = callback.bind(py).call1((request, signal))?;
        into_future_with_locals(&locals, coroutine)
    })
    .map_err(|_| parse_error())?
    .await
    .map_err(|_| parse_error())?;
    Python::attach(|py| reply.extract(py)).map_err(|_| parse_error())
}

pub(crate) fn parse_error() -> SdkError {
    SdkError::new(ErrorCode::Parse)
}
