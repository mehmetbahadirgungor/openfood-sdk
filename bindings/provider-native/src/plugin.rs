use std::{
    collections::HashMap,
    num::NonZeroU64,
    panic::{AssertUnwindSafe, catch_unwind},
    sync::{Arc, Mutex, MutexGuard},
};

use openfood_provider::ProviderRef;
use openfood_provider_wire::{
    ProviderManifest,
    driver::{ProviderOperation, ProviderStep},
};
use openfood_types::{ErrorCode, SdkError};

use crate::abi::{Command, Opened, Reply, decode, encode, packet};

/// The loader-owned path of a dynamically linked provider. The package
/// imports its own named symbol so this works with several providers linked.
#[cfg(any(target_os = "linux", target_vendor = "apple"))]
pub fn linked_library_path(
    anchor: extern "C" fn() -> *const std::ffi::c_char,
) -> *const std::ffi::c_char {
    let mut info = libc::Dl_info {
        dli_fname: std::ptr::null(),
        dli_fbase: std::ptr::null_mut(),
        dli_sname: std::ptr::null(),
        dli_saddr: std::ptr::null_mut(),
    };
    // SAFETY: anchor is a linked function and info is valid writable storage.
    if unsafe { libc::dladdr(anchor as *const libc::c_void, &mut info) } == 0 {
        return std::ptr::null();
    }
    info.dli_fname
}

pub struct Plugin {
    id: &'static str,
    open: fn(&[u8]) -> Result<ProviderRef, SdkError>,
    registry: Mutex<Registry>,
}

#[derive(Default)]
struct Registry {
    last_handle: u64,
    providers: HashMap<u64, ProviderRef>,
    operations: HashMap<u64, Arc<Mutex<Option<ProviderOperation>>>>,
}

impl Registry {
    fn handle(&mut self) -> Result<NonZeroU64, SdkError> {
        let next = self
            .last_handle
            .checked_add(1)
            .and_then(NonZeroU64::new)
            .ok_or_else(|| SdkError::new(ErrorCode::ProviderUnavailable))?;
        self.last_handle = next.get();
        Ok(next)
    }
}

impl Plugin {
    pub fn new(id: &'static str, open: fn(&[u8]) -> Result<ProviderRef, SdkError>) -> Self {
        Self {
            id,
            open,
            registry: Mutex::default(),
        }
    }

    /// # Safety
    /// A nonempty input must point to initialized memory for the duration of this call.
    /// The caller must release the returned buffer with the matching exported free function.
    pub unsafe fn invoke(&self, command: u32, handle: u64, input: *const u8, len: usize) -> Reply {
        let advancing = command == Command::Advance as u32;
        let result = catch_unwind(AssertUnwindSafe(|| {
            let command = Command::try_from(command)?;
            // SAFETY: the caller keeps its input allocation live until this call returns.
            self.execute(command, handle, unsafe { packet(input, len) }?)
        }))
        .unwrap_or_else(|_| Err(SdkError::new(ErrorCode::ProviderUnavailable)));
        match result {
            Ok(bytes) => Reply::success(bytes),
            Err(error) => {
                if advancing {
                    // A caller cannot resume after a malformed or failed frame.
                    let _ = catch_unwind(AssertUnwindSafe(|| self.cancel(handle)));
                }
                Reply::failure(error)
            }
        }
    }

    fn state(&self) -> Result<MutexGuard<'_, Registry>, SdkError> {
        self.registry
            .lock()
            .map_err(|_| SdkError::new(ErrorCode::ProviderUnavailable))
    }

    fn cancel(&self, handle: u64) -> Result<(), SdkError> {
        let operation = self.state()?.operations.remove(&handle);
        if let Some(operation) = operation {
            let driver = operation
                .lock()
                .unwrap_or_else(|poisoned| poisoned.into_inner())
                .take();
            drop(driver);
        }
        Ok(())
    }

    fn execute(&self, command: Command, handle: u64, bytes: &[u8]) -> Result<Vec<u8>, SdkError> {
        match command {
            Command::Identify => encode(&self.id),
            Command::Open => {
                if handle != 0 {
                    return Err(invalid_handle());
                }
                let provider = (self.open)(bytes)?;
                let manifest = ProviderManifest::from_provider(provider.as_ref());
                let mut state = self.state()?;
                let handle = state.handle()?;
                let reply = encode(&Opened { handle, manifest })?;
                state.providers.insert(handle.get(), provider);
                Ok(reply)
            }
            Command::Close => {
                let provider = self.state()?.providers.remove(&handle);
                drop(provider);
                Ok(Vec::new())
            }
            Command::Start => {
                let request = decode(bytes)?;
                let mut state = self.state()?;
                let provider = state
                    .providers
                    .get(&handle)
                    .ok_or_else(invalid_handle)?
                    .clone();
                let operation = ProviderOperation::start(provider, request);
                let operation_id = state.handle()?;
                let reply = encode(&operation_id)?;
                state
                    .operations
                    .insert(operation_id.get(), Arc::new(Mutex::new(Some(operation))));
                Ok(reply)
            }
            Command::Advance => {
                let replies = decode(bytes)?;
                let operation = self
                    .state()?
                    .operations
                    .get(&handle)
                    .ok_or_else(invalid_handle)?
                    .clone();
                let step = operation
                    .lock()
                    .map_err(|_| SdkError::new(ErrorCode::ProviderUnavailable))?
                    .as_mut()
                    .ok_or_else(invalid_handle)?
                    .advance(replies);
                if matches!(&step, Ok(frame) if matches!(frame.step, ProviderStep::Complete { .. }))
                {
                    self.cancel(handle)?;
                }
                encode(&step?)
            }
            Command::Cancel => {
                self.cancel(handle)?;
                Ok(Vec::new())
            }
        }
    }
}

fn invalid_handle() -> SdkError {
    SdkError::new(ErrorCode::InvalidRequest)
}

/// Define the version-one entry points in an independently built provider library.
#[macro_export]
macro_rules! export_provider {
    ($id:literal, $open:path) => {
        #[unsafe(no_mangle)]
        /// # Safety
        /// A nonempty input must be valid for the call. Free the returned reply in this library.
        pub unsafe extern "C" fn openfood_provider_v1_call(
            command: u32,
            handle: u64,
            data: *const u8,
            len: usize,
        ) -> $crate::abi::Reply {
            static PLUGIN: ::std::sync::LazyLock<$crate::plugin::Plugin> =
                ::std::sync::LazyLock::new(|| $crate::plugin::Plugin::new($id, $open));
            // SAFETY: the exported function requires the same input contract as invoke.
            unsafe { PLUGIN.invoke(command, handle, data, len) }
        }

        #[unsafe(no_mangle)]
        /// # Safety
        /// The reply must come from this library and must be released exactly once.
        pub unsafe extern "C" fn openfood_provider_v1_free(reply: $crate::abi::Reply) {
            // SAFETY: the exported function requires exactly the library-owned allocation.
            unsafe { reply.free() }
        }
    };
}

#[cfg(test)]
mod tests {
    use openfood_provider::{FoodProvider, ProviderCapabilities};
    use openfood_provider_wire::operation::{CallOptions, ProviderCall, ProviderCallPacket};

    use crate::abi::{FAILURE, MAX_PACKET_BYTES, SUCCESS};

    use super::*;

    struct Fixture;

    impl FoodProvider for Fixture {
        fn id(&self) -> &str {
            "fixture"
        }

        fn capabilities(&self) -> ProviderCapabilities {
            ProviderCapabilities::default()
        }
    }

    fn invoke(plugin: &Plugin, command: Command, handle: u64, data: &[u8]) -> (u32, Vec<u8>) {
        // SAFETY: the test keeps this slice live and releases the reply below.
        let reply = unsafe { plugin.invoke(command as u32, handle, data.as_ptr(), data.len()) };
        let status = reply.status;
        // SAFETY: the reply comes from the same live test library and is freed once.
        let bytes = unsafe { reply.bytes().unwrap().to_vec() };
        unsafe { reply.free() };
        (status, bytes)
    }

    #[test]
    fn malformed_frames_retire_operations_and_release_guest_handles() {
        let plugin = Plugin::new("fixture", |_| Ok(Arc::new(Fixture)));
        let (status, opened) = invoke(&plugin, Command::Open, 0, &[]);
        assert_eq!(status, SUCCESS);
        let opened: Opened = decode(&opened).unwrap();
        let request = encode(&ProviderCallPacket::new(
            ProviderCall::Id {
                external_id: "fixture".into(),
            },
            CallOptions::default(),
        ))
        .unwrap();
        let (status, operation) = invoke(&plugin, Command::Start, opened.handle.get(), &request);
        assert_eq!(status, SUCCESS);
        let operation: u64 = decode(&operation).unwrap();
        let (status, error) = invoke(&plugin, Command::Advance, operation, b"not a frame");
        assert_eq!(status, FAILURE);
        assert_eq!(decode::<SdkError>(&error).unwrap().code(), ErrorCode::Parse);
        assert!(plugin.state().unwrap().operations.is_empty());
        assert_eq!(
            invoke(&plugin, Command::Close, opened.handle.get(), &[]).0,
            SUCCESS
        );
        assert!(plugin.state().unwrap().providers.is_empty());
    }

    #[test]
    fn invalid_length_is_rejected_before_reading_the_packet() {
        let plugin = Plugin::new("fixture", |_| {
            panic!("invalid packet must never reach the factory")
        });
        // SAFETY: the ABI rejects overlong lengths and null pointers before reading any bytes.
        let reply = unsafe {
            plugin.invoke(
                Command::Open as u32,
                0,
                std::ptr::null(),
                MAX_PACKET_BYTES + 1,
            )
        };
        assert_eq!(reply.status, FAILURE);
        // SAFETY: the reply came from this library and is still live.
        let bytes = unsafe { reply.bytes().unwrap() };
        assert_eq!(
            decode::<SdkError>(bytes).unwrap().code(),
            ErrorCode::InvalidRequest
        );
        // SAFETY: free exactly once in the library that allocated the reply.
        unsafe { reply.free() };
    }
}
