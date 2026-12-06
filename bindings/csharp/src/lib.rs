//! Native C ABI for the OpenFood .NET SDK.

#![cfg(not(target_arch = "wasm32"))]

mod abi;
mod client;
mod host;

use std::{
    future::Future,
    panic::{AssertUnwindSafe, catch_unwind},
    ptr,
    sync::{Arc, OnceLock},
};

use futures::FutureExt;
use openfood::{CancellationToken, SdkError};
use tokio::runtime::{Builder, Runtime};

pub use abi::{ByteSpan, Reply};
pub use host::HostDescriptor;

use abi::{FAILURE, SUCCESS, error_bytes, invalid, parse, unavailable};
use client::{Client, Outcome, Page};
use host::ManagedCallback;

pub struct ClientHandle(Arc<Client>);
pub struct PageHandle(Arc<Page>);
pub struct OperationHandle(CancellationToken);

type Completed = unsafe extern "C" fn(usize, u32, ByteSpan, *mut PageHandle);

static RUNTIME: OnceLock<Result<Runtime, SdkError>> = OnceLock::new();

fn runtime() -> Result<&'static Runtime, SdkError> {
    RUNTIME
        .get_or_init(|| {
            Builder::new_multi_thread()
                .enable_all()
                .build()
                .map_err(|_| unavailable())
        })
        .as_ref()
        .map_err(|error| *error)
}

fn guarded(operation: impl FnOnce() -> Result<Vec<u8>, SdkError>) -> Reply {
    let result = catch_unwind(AssertUnwindSafe(operation)).unwrap_or_else(|_| Err(unavailable()));
    catch_unwind(AssertUnwindSafe(|| Reply::from_result(result)))
        .unwrap_or_else(|_| Reply::empty_failure())
}

/// # Safety
/// `output` must be a valid writable caller slot. `completed` and `context` stay live until `completed` returns.
unsafe fn spawn<F>(
    output: *mut *mut OperationHandle,
    context: usize,
    completed: Option<Completed>,
    start: impl FnOnce(CancellationToken) -> F,
) -> Result<(), SdkError>
where
    F: Future<Output = Result<Outcome, SdkError>> + Send + 'static,
{
    // SAFETY: `output` is a caller-owned writable slot validated here.
    let output = unsafe { output.as_mut() }.ok_or_else(|| invalid(()))?;
    *output = ptr::null_mut();
    let completed = completed.ok_or_else(|| invalid(()))?;
    let rt = runtime()?;
    let token = CancellationToken::new();
    let future = start(token.clone());
    *output = Box::into_raw(Box::new(OperationHandle(token)));
    rt.spawn(async move {
        let result = AssertUnwindSafe(future)
            .catch_unwind()
            .await
            .unwrap_or_else(|_| Err(unavailable()));
        let (status, bytes, page) = match result {
            Ok(Outcome { bytes, page }) => {
                let pointer = page.map_or(ptr::null_mut(), |page| {
                    Box::into_raw(Box::new(PageHandle(Arc::new(page))))
                });
                (SUCCESS, bytes, pointer)
            }
            Err(error) => (FAILURE, error_bytes(error), ptr::null_mut()),
        };
        // SAFETY: the application promises a live completion context until this callback returns.
        // The bytes are borrowed for this call. The receiver owns a nonnull page handle.
        unsafe { completed(context, status, ByteSpan::from_bytes(&bytes), page) };
    });
    Ok(())
}

/// # Safety
/// The input slice and output slot must stay valid through the call. The ABI
/// consumes a nonempty callback descriptor, including when creation fails.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn openfood_csharp_v1_client_create(
    configuration: ByteSpan,
    ranker: HostDescriptor,
    output: *mut *mut ClientHandle,
) -> Reply {
    guarded(|| {
        let ranker = ManagedCallback::take(ranker)?;
        // SAFETY: output is a caller-owned writable slot and configuration remains readable.
        let output = unsafe { output.as_mut() }.ok_or_else(|| invalid(()))?;
        *output = ptr::null_mut();
        let config = unsafe { configuration.bytes() }?;
        *output = Box::into_raw(Box::new(ClientHandle(Arc::new(Client::new(
            config, ranker,
        )?))));
        Ok(Vec::new())
    })
}

/// # Safety
/// The client and packet must remain live through the call. The ABI consumes
/// a nonempty callback descriptor, including when registration fails.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn openfood_csharp_v1_command(
    client: *const ClientHandle,
    packet: ByteSpan,
    callback: HostDescriptor,
) -> Reply {
    guarded(|| {
        let callback = ManagedCallback::take(callback)?;
        // SAFETY: both values are borrowed for this call only.
        let client = unsafe { client.as_ref() }.ok_or_else(|| invalid(()))?;
        let command = parse(unsafe { packet.bytes() }?)?;
        client.0.command(command, callback)
    })
}

/// # Safety
/// The packet must be readable for the duration of this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn openfood_csharp_v1_utility(packet: ByteSpan) -> Reply {
    // SAFETY: the caller retains the input allocation until this call returns.
    guarded(|| client::utility(parse(unsafe { packet.bytes() }?)?))
}

/// # Safety
/// The client, packet and output slot must be live during this call. After a
/// successful start the completion callback and its context stay live until
/// the terminal callback returns, even if the caller requests cancellation.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn openfood_csharp_v1_start(
    client: *const ClientHandle,
    packet: ByteSpan,
    context: usize,
    completed: Option<Completed>,
    output: *mut *mut OperationHandle,
) -> Reply {
    guarded(|| {
        // SAFETY: the caller owns borrowed handles during this invocation and writable `output`.
        let client = unsafe { client.as_ref() }
            .ok_or_else(|| invalid(()))?
            .0
            .clone();
        let request = parse(unsafe { packet.bytes() }?)?;
        unsafe {
            spawn(output, context, completed, move |token| async move {
                client.request(request, &token).await
            })
        }?;
        Ok(Vec::new())
    })
}

/// # Safety
/// The page and output slot must be live during this call. After success the
/// completion callback and its context stay live until that callback returns.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn openfood_csharp_v1_next(
    page: *const PageHandle,
    context: usize,
    completed: Option<Completed>,
    output: *mut *mut OperationHandle,
) -> Reply {
    guarded(|| {
        // SAFETY: clone the borrowed page before starting the background operation.
        let page = unsafe { page.as_ref() }
            .ok_or_else(|| invalid(()))?
            .0
            .clone();
        unsafe {
            spawn(output, context, completed, move |token| async move {
                page.next(&token).await
            })
        }?;
        Ok(Vec::new())
    })
}

/// # Safety
/// A nonnull operation must be live throughout this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn openfood_csharp_v1_cancel(operation: *const OperationHandle) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: the caller holds a live operation handle during this call.
        if let Some(operation) = unsafe { operation.as_ref() } {
            operation.0.cancel();
        }
    }));
}

/// # Safety
/// The packet buffer must be readable for the duration of this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn openfood_csharp_v1_callback_complete(
    id: u64,
    status: u32,
    packet: ByteSpan,
) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: completion copies the caller's borrowed buffer before returning.
        host::complete(id, status, unsafe { packet.bytes() });
    }));
}

/// # Safety
/// Return an unmodified reply previously allocated by this library, once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn openfood_csharp_v1_reply_free(reply: Reply) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: the caller transfers back the original native allocation once.
        unsafe { reply.free() };
    }));
}

/// # Safety
/// A nonnull client must be returned exactly once and must not be used again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn openfood_csharp_v1_client_free(client: *mut ClientHandle) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if !client.is_null() {
            // SAFETY: the caller transfers ownership of the original boxed handle.
            drop(unsafe { Box::from_raw(client) });
        }
    }));
}

/// # Safety
/// A nonnull page must be returned exactly once and must not be used again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn openfood_csharp_v1_page_free(page: *mut PageHandle) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if !page.is_null() {
            // SAFETY: the caller transfers ownership of the original boxed handle.
            drop(unsafe { Box::from_raw(page) });
        }
    }));
}

/// # Safety
/// A nonnull operation must be returned exactly once and must not be used again.
/// Freeing requests cancellation. The terminal callback still occurs.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn openfood_csharp_v1_operation_free(operation: *mut OperationHandle) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if !operation.is_null() {
            // SAFETY: the caller transfers ownership of the original boxed handle.
            let operation = unsafe { Box::from_raw(operation) };
            operation.0.cancel();
        }
    }));
}
