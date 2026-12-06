use std::{
    collections::HashMap,
    sync::{
        LazyLock, Mutex, MutexGuard, PoisonError,
        atomic::{AtomicU64, Ordering},
    },
};

use openfood::{CancellationToken, ErrorCode, SdkError, async_trait};
use openfood_client_wire::callback::HostPacketCallback;
use tokio::sync::oneshot;

use crate::abi::{ByteSpan, FAILURE, SUCCESS, invalid, unavailable};

type Start = unsafe extern "C" fn(usize, u64, ByteSpan);
type Cancel = unsafe extern "C" fn(usize, u64);
type Release = unsafe extern "C" fn(usize);
type HostResult = Result<String, SdkError>;

static NEXT_ID: AtomicU64 = AtomicU64::new(1);
static PENDING: LazyLock<Mutex<HashMap<u64, oneshot::Sender<HostResult>>>> =
    LazyLock::new(Mutex::default);

fn pending() -> MutexGuard<'static, HashMap<u64, oneshot::Sender<HostResult>>> {
    PENDING.lock().unwrap_or_else(PoisonError::into_inner)
}

#[repr(C)]
pub struct HostDescriptor {
    context: usize,
    start: Option<Start>,
    cancel: Option<Cancel>,
    release: Option<Release>,
}

pub struct ManagedCallback(HostDescriptor);

impl ManagedCallback {
    /// Owns a nonempty descriptor immediately, including on validation failure.
    pub fn take(descriptor: HostDescriptor) -> Result<Option<Self>, SdkError> {
        if descriptor.context == 0
            && descriptor.start.is_none()
            && descriptor.cancel.is_none()
            && descriptor.release.is_none()
        {
            return Ok(None);
        }
        let callback = Self(descriptor);
        if callback.0.context == 0
            || callback.0.start.is_none()
            || callback.0.cancel.is_none()
            || callback.0.release.is_none()
        {
            return Err(invalid(()));
        }
        Ok(Some(callback))
    }
}

impl Drop for ManagedCallback {
    fn drop(&mut self) {
        if self.0.context != 0
            && let Some(release) = self.0.release
        {
            // SAFETY: a supplied descriptor transfers ownership of its context to Rust.
            unsafe { release(self.0.context) };
        }
    }
}

struct PendingCall<'a> {
    id: u64,
    callback: &'a ManagedCallback,
}

impl Drop for PendingCall<'_> {
    fn drop(&mut self) {
        let was_pending = pending().remove(&self.id).is_some();
        if was_pending && let Some(cancel) = self.callback.0.cancel {
            // SAFETY: the Rust callback still owns this context. The registry lock was released above.
            unsafe { cancel(self.callback.0.context, self.id) };
        }
    }
}

#[async_trait]
impl HostPacketCallback for ManagedCallback {
    async fn call(&self, packet: String, cancellation: CancellationToken) -> HostResult {
        let start = self.0.start.ok_or_else(unavailable)?;
        let id = NEXT_ID
            .fetch_update(Ordering::Relaxed, Ordering::Relaxed, |value| {
                value.checked_add(1)
            })
            .map_err(|_| unavailable())?;
        let (reply, result) = oneshot::channel();
        pending().insert(id, reply);
        let _pending = PendingCall { id, callback: self };
        // SAFETY: Rust holds the callback and packet for the duration of the synchronous invocation.
        unsafe { start(self.0.context, id, ByteSpan::from_bytes(packet.as_bytes())) };
        cancellation
            .run_until_cancelled(result)
            .await
            .ok_or_else(|| SdkError::new(ErrorCode::Cancelled))?
            .map_err(|_| unavailable())?
    }
}

pub fn complete(id: u64, status: u32, packet: Result<&[u8], SdkError>) {
    let Some(reply) = pending().remove(&id) else {
        return;
    };
    let malformed = || SdkError::new(ErrorCode::Parse);
    let result = packet
        .map_err(|_| malformed())
        .and_then(|bytes| match status {
            SUCCESS => std::str::from_utf8(bytes)
                .map(str::to_owned)
                .map_err(|_| malformed()),
            FAILURE => Err(serde_json::from_slice(bytes).unwrap_or_else(|_| malformed())),
            _ => Err(malformed()),
        });
    let _ = reply.send(result);
}
