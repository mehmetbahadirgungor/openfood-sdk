use napi::{
    Result, Status,
    bindgen_prelude::{FnArgs, Function, Promise},
    threadsafe_function::ThreadsafeFunction,
};
use openfood::{CancellationToken, ErrorCode, SdkError};

use super::NativeCancellation;

type Args = FnArgs<(String, NativeCancellation)>;
pub(super) type JsCallback<'env> = Function<'env, Args, Promise<String>>;
pub(super) type Callback = ThreadsafeFunction<Args, Promise<String>, Args, Status, false, true>;

pub(super) fn new(function: JsCallback<'_>) -> Result<Callback> {
    // An open registry should not keep a Node process or Worker alive.
    function
        .build_threadsafe_function::<Args>()
        .callee_handled::<false>()
        .weak::<true>()
        .build()
}

pub(super) async fn invoke(
    callback: &Callback,
    request: String,
    cancellation: &CancellationToken,
) -> std::result::Result<String, SdkError> {
    let token = cancellation.child_token();
    let _cancel_on_drop = token.clone().drop_guard();
    if token.is_cancelled() {
        return Err(SdkError::new(ErrorCode::Cancelled));
    }
    let response = callback
        .call_async_catch((request, NativeCancellation(token)).into())
        .await
        .map_err(parse_error)?;
    response.await.map_err(parse_error)
}

pub(super) fn parse_error(_: impl Sized) -> SdkError {
    SdkError::new(ErrorCode::Parse)
}
